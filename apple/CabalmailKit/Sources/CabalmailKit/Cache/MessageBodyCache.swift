import Foundation

/// Disk-backed LRU for full message bodies fetched via `UID FETCH BODY.PEEK[]`.
///
/// Entries live as raw files keyed by `<uidValidity>/<uid>.eml` inside a
/// per-folder subdirectory. When the total on-disk size exceeds
/// `capacityBytes`, the least recently used files are removed until the
/// total is back within it.
///
/// Which those are comes from `BodyIndex`: each file's size and last use,
/// kept in the account's `mail.sqlite`, so a body saved does not cost a
/// walk of the whole directory. The directory is listed once for each
/// connection the store opens, at the first body saved on it, to bring the
/// index in step with the files. A read still moves the file's own
/// modification date as well: that is the last use a file with no row is
/// given, after `mail.sqlite` was deleted, and what a build from before
/// the index removes by.
///
/// The index is never in the way of a body. One that cannot be reached
/// (the device is still locked, the store is closed) is logged and passed
/// over: the body is still saved and still read, and its row is made at a
/// later listing.
public actor MessageBodyCache {
    public let directory: URL
    public let capacityBytes: UInt64
    private let fileManager: FileManager
    private let index: BodyIndex
    private let now: @Sendable () -> Date
    /// Set by `close()`: nothing is written from then on.
    private var isClosed = false

    /// A cache on `directory` alone, keeping its index in memory.
    public init(directory: URL, capacityBytes: UInt64 = 200 * 1024 * 1024, fileManager: FileManager = .default) throws {
        self.directory = directory
        self.capacityBytes = capacityBytes
        self.fileManager = fileManager
        index = try BodyIndex()
        now = { Date() }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        Self.removeLegacyFolders(in: directory, using: fileManager)
    }

    /// A cache on `directory` whose index is `index`: an account's, in its
    /// `mail.sqlite` (`MailStores`). `now` is the clock, for a test to set.
    init(
        directory: URL,
        capacityBytes: UInt64,
        fileManager: FileManager = .default,
        index: BodyIndex,
        now: @escaping @Sendable () -> Date = { Date() }
    ) throws {
        self.directory = directory
        self.capacityBytes = capacityBytes
        self.fileManager = fileManager
        self.index = index
        self.now = now
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        Self.removeLegacyFolders(in: directory, using: fileManager)
    }

    public func fetch(folder: String, uidValidity: UInt32, uid: UInt32) -> Data? {
        let key = bodyKey(folder: folder, uidValidity: uidValidity, uid: uid)
        let url = url(for: key)
        guard let data = try? Data(contentsOf: url) else {
            // A row for a file that is not there would count against the
            // capacity for nothing.
            try? index.forget(key)
            return nil
        }
        // The read is this body's last use, in the index and on the file.
        let date = now()
        try? fileManager.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        try? index.read(key, size: data.count, at: date)
        return data
    }

    public func store(folder: String, uidValidity: UInt32, uid: UInt32, bytes: Data) throws {
        guard !isClosed else { throw MailStoreError.closed }
        let key = bodyKey(folder: folder, uidValidity: uidValidity, uid: uid)
        let url = url(for: key)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url, options: .atomic)
        do {
            try index.stored(key, size: bytes.count, at: now())
            try evictIfNeeded()
        } catch {
            // The body is saved. Its row, and any removing it calls for,
            // wait for a store that finds the index in reach.
            CabalmailLog.warn("bodies", "the body index could not be used: \(error.localizedDescription)")
        }
    }

    /// Drops every cached body for a folder — called when `UIDVALIDITY`
    /// changes, since the server's UIDs are no longer the ones we indexed
    /// under.
    public func invalidate(folder: String) throws {
        let url = folderURL(folder: folder)
        try? fileManager.removeItem(at: url)
        try? index.forget(component: FolderCacheName.component(for: folder))
    }

    /// Drops a single cached body. Called from `MessageListViewModel.dispose`
    /// after a successful `UID MOVE`, so the Archive / Trash destination
    /// doesn't have to re-fetch the full body if the user opens it there —
    /// we handle that via a separate store at read time — but the source
    /// folder's cache entry is stale by definition once the UID is gone.
    public func remove(folder: String, uidValidity: UInt32, uid: UInt32) {
        let key = bodyKey(folder: folder, uidValidity: uidValidity, uid: uid)
        try? fileManager.removeItem(at: url(for: key))
        try? index.forget(key)
    }

    /// Drops every cached body across all folders. Called on sign-out so the
    /// next account to sign in on this device can't read the previous user's
    /// message bodies from disk. The directory is recreated empty so the
    /// actor stays usable (the cache lives in a shared, non-user-scoped path).
    /// Throws when the bodies could not be removed, after recreating the
    /// directory, so the wipe can report that they are still on disk.
    public func clearAll() throws {
        // A closed cache's directory belongs to whoever closed it.
        guard !isClosed else { return }
        let failure = WipeReport.remove(directory, using: fileManager)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        // Only where `mail.sqlite` is still there: the wipe that calls this
        // has usually just deleted it, rows and all, and must not find it
        // made again.
        try? index.forgetAll()
        if let failure { throw failure }
    }

    /// Ends this cache's writing for good (`EnvelopeCache.close()`). A
    /// store after it would make the account's directory again, after the
    /// sign-out that removed it.
    func close() {
        isClosed = true
    }

    // MARK: - Internals

    private func bodyKey(folder: String, uidValidity: UInt32, uid: UInt32) -> BodyIndex.Key {
        // One directory per folder, and a different one for every distinct
        // folder — see `FolderCacheName` and #1871.
        BodyIndex.Key(component: FolderCacheName.component(for: folder), uidValidity: uidValidity, uid: uid)
    }

    private func url(for key: BodyIndex.Key) -> URL {
        directory
            .appendingPathComponent(key.component)
            .appendingPathComponent(String(key.uidValidity))
            .appendingPathComponent("\(key.uid).eml")
    }

    private func folderURL(folder: String) -> URL {
        // One directory per folder, and a different one for every distinct
        // folder — see `FolderCacheName` and #1871.
        directory.appendingPathComponent(FolderCacheName.component(for: folder))
    }

    /// Drops body directories written under the pre-#1871 names, once, at
    /// open. Same reasoning as `EnvelopeCache`: the old name is ambiguous,
    /// and a body is refetched on demand.
    static func removeLegacyFolders(in directory: URL, using fileManager: FileManager) {
        let names = (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names where !FolderCacheName.isCurrent(base: name) {
            try? fileManager.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    /// Removes the least recently used bodies while the cache is over its
    /// capacity, after bringing the index in step with the directory if
    /// this is the first store on the store's connection.
    private func evictIfNeeded() throws {
        if try index.needsReconciling() {
            try index.reconcile(with: files())
        }
        for key in try index.evict(downTo: capacityBytes) {
            try? fileManager.removeItem(at: url(for: key))
        }
    }

    /// Every body file in the directory, by where it is:
    /// `<folder's directory>/<uidValidity>/<uid>.eml`. Anything else in
    /// there is not a body and is left alone.
    private func files() -> [BodyIndex.File] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        var found: [BodyIndex.File] = []
        for component in children(of: directory) {
            for validity in children(of: component) {
                guard let uidValidity = UInt32(validity.lastPathComponent) else { continue }
                for file in children(of: validity, keys: keys) where file.pathExtension == "eml" {
                    let values = try? file.resourceValues(forKeys: Set(keys))
                    guard values?.isRegularFile == true,
                          let uid = UInt32(file.deletingPathExtension().lastPathComponent),
                          let size = values?.fileSize,
                          let used = values?.contentModificationDate else { continue }
                    let key = BodyIndex.Key(
                        component: component.lastPathComponent, uidValidity: uidValidity, uid: uid
                    )
                    found.append(BodyIndex.File(key: key, size: UInt64(size), used: used))
                }
            }
        }
        return found
    }

    private func children(of url: URL, keys: [URLResourceKey] = []) -> [URL] {
        (try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: keys)) ?? []
    }
}
