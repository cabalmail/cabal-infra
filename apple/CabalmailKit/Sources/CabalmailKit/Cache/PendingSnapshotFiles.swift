import Foundation

/// The JSON snapshot files a build from before `mail.sqlite` left in an
/// account's `envelopes/` directory, waiting to be imported
/// (`docs/1.x/post-wave-3/sqlite-mail-store.md`, PR 2.2).
///
/// A file does not say which folder it is: its name is a lossy slug and a
/// digest of the folder's path (`FolderCacheName`), and nothing inside
/// names the folder. So the files cannot be imported in one pass at open.
/// This keeps the names found there, and `SQLiteEnvelopeStorage` asks about
/// each folder the first time it is used: the name a folder would have is
/// computable, and a file under it is that folder's.
///
/// A file is here because a build that writes JSON ran after the rows were
/// last written, or before there were any, so it is the newer copy and
/// replaces the rows. Until it has been imported its folder is never
/// answered from the rows.
///
/// A directory that is there is listed when this is made. One that is not
/// there counts as nothing to import only once the storage has said its
/// store opened (`storeOpened()`), and is looked for again until then. A process can start while the
/// device is still locked after a restart, and what the file system says
/// then about a protected container is not to be relied on; a store that
/// opened shows the container could be read. That rests on `mail.sqlite`
/// and these files having the same protection class, which they do while
/// the app sets none. A change to either's class must revisit this.
///
/// Owned by one storage and called only from inside its cache's actor.
final class PendingSnapshotFiles {
    /// What a folder's file holds.
    enum Contents {
        /// No file is waiting for the folder.
        case none
        case snapshot(EnvelopeCache.Snapshot)
        /// The file was read and is not a snapshot this build can decode:
        /// what the JSON storage read as no saved list.
        case undecodable
        /// The file is there and could not be read.
        case unreadable(Error)
    }

    private let directory: URL?
    private let fileManager: FileManager
    /// The file names still waiting; nil until the directory has been
    /// listed.
    private var names: Set<String>?
    /// Whether a directory that is not there may be taken as final.
    private var storeHasOpened = false

    /// Whether the directory has been listed, or there is none to list.
    var isListed: Bool { names != nil }

    /// `directory` is where the files are, or nil for a storage that has
    /// nothing to import. Lists it if it is there, after sweeping the
    /// files written under the names from before #1871.
    init(directory: URL?, fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
        if directory == nil { names = [] }
        list()
    }

    /// The storage's store has opened, so the container can be read and a
    /// directory that is not there holds nothing.
    func storeOpened() {
        storeHasOpened = true
    }

    /// Whether a file is waiting for `folder`.
    func isWaiting(for folder: String) -> Bool {
        list()
        return names?.contains(JSONEnvelopeStorage.fileName(for: folder)) ?? false
    }

    /// Reads the folder's file.
    func contents(for folder: String) -> Contents {
        guard isWaiting(for: folder), let url = url(for: folder) else { return .none }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            guard fileManager.fileExists(atPath: url.path) else {
                names?.remove(url.lastPathComponent)
                return .none
            }
            return .unreadable(error)
        }
        guard let snapshot = try? JSONDecoder().decode(EnvelopeCache.Snapshot.self, from: data) else {
            return .undecodable
        }
        return .snapshot(snapshot)
    }

    /// The folder's file has been dealt with: deletes it, and stops waiting
    /// for it either way. A file that cannot be deleted is imported again
    /// at the next launch, over rows that may be newer by then, which the
    /// next refresh puts right; importing it again now, at every use, would
    /// undo every write in between.
    func finish(_ folder: String) {
        guard let url = url(for: folder), names?.remove(url.lastPathComponent) != nil else { return }
        if let failure = WipeReport.remove(url, using: fileManager) {
            CabalmailLog.warn(
                "MailStore", "an imported snapshot file was not deleted and will be imported again: \(failure)"
            )
        }
    }

    /// Deletes the folder's file without importing it. False when it is
    /// still there.
    func discard(_ folder: String) -> Bool {
        guard isWaiting(for: folder), let url = url(for: folder) else { return true }
        guard WipeReport.remove(url, using: fileManager) == nil else { return false }
        names?.remove(url.lastPathComponent)
        return true
    }

    /// Stops waiting for a file that cannot be read, for as long as this
    /// process runs, so its folder is not left without a saved list. Its
    /// rows answer from here on, and the next launch tries the file again.
    func giveUp(on folder: String) {
        guard let url = url(for: folder), names?.remove(url.lastPathComponent) != nil else { return }
        CabalmailLog.warn(
            "MailStore", "a snapshot file cannot be read; its folder is answered without it until the next launch"
        )
    }

    /// Deletes every file still waiting, as a cache emptied in place must:
    /// one left behind would bring its folder's mail back. Answers the
    /// first failure.
    func removeAll() -> Error? {
        list()
        guard let directory, let waiting = names else { return nil }
        var failure: Error?
        for name in waiting {
            if let error = WipeReport.remove(directory.appendingPathComponent(name), using: fileManager) {
                failure = failure ?? error
            } else {
                names?.remove(name)
            }
        }
        return failure
    }

    private func url(for folder: String) -> URL? {
        directory?.appendingPathComponent(JSONEnvelopeStorage.fileName(for: folder))
    }

    /// Lists the directory once, after sweeping the files written under
    /// the names from before #1871, which no folder can claim. One that is
    /// not there holds nothing, once the store has opened; before that, and
    /// when it cannot be listed, it is tried again at the next question.
    private func list() {
        guard names == nil, let directory else { return }
        guard fileManager.fileExists(atPath: directory.path) else {
            if storeHasOpened { names = [] }
            return
        }
        JSONEnvelopeStorage.removeLegacySnapshots(in: directory, using: fileManager)
        guard let found = try? fileManager.contentsOfDirectory(atPath: directory.path) else { return }
        names = Set(found.filter { $0.hasSuffix(JSONEnvelopeStorage.fileSuffix) })
    }
}
