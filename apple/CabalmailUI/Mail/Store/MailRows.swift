import Foundation
import Observation
import CabalmailKit

/// What the row table knows of one message some list or reader holds.
enum MailRowState: Equatable, Sendable {
    /// Held, and no envelope has arrived for it yet.
    case unloaded
    case loaded(Envelope)
    /// The message has left its folder (a removal the server confirmed, a
    /// folder emptied or renumbered), or the ref asked with was made under
    /// a UID numbering the folder has since replaced.
    case gone

    var envelope: Envelope? {
        if case .loaded(let envelope) = self { return envelope }
        return nil
    }
}

/// Something that uses rows of the table: a list's window, a search's
/// results, a reader, a navigator's open message. An identity and nothing
/// more; what it holds is what it last told the table (`MailRows.hold`).
///
/// The table holds it weakly, as `MailEvents` holds its subscribers, so a
/// holder that goes away without `MailRows.release` is released when the
/// table next hears from any holder.
@MainActor
final class MailRowHolder {
    init() {}
}

/// One row. Observable on its own, so a view that reads a message's
/// envelope is invalidated by that message's changes and no other's.
@Observable
@MainActor
private final class MailRow {
    private(set) var state: MailRowState = .unloaded
    @ObservationIgnored var holders = 0

    init() {}

    /// Assigns only a different state: a write that changes nothing
    /// invalidates no view.
    func set(_ new: MailRowState) {
        if state != new { state = new }
    }
}

/// The account's envelopes by `MessageRef`, on the main actor so a list can
/// read them while it draws: one copy of each message's row for every list,
/// search and reader that shows it
/// (`docs/1.x/post-wave-3/sqlite-mail-store.md`, PR 3.1).
///
/// - **Only rows somebody holds.** A holder says which refs it uses
///   (`hold`), each call replacing what it said before. A row lives while
///   any holder names it, and a write for a ref nobody holds does nothing:
///   hold, then write.
/// - **Two feeds.** A fetch writes at once (`take`), for the page a list is
///   about to show. The saved lists' announcements (`EnvelopeCache.changes()`,
///   through `apply`) arrive later and from elsewhere (a list's own save a
///   second after its page, the Spotlight sweep, a confirmed flag write).
///   Both go through one write, which leaves an equal row alone.
/// - **The shields.** That write follows `FolderWindowLoader.shieldFetched`:
///   a row being removed, or confirmed gone, is not written, and a row with
///   a flag write in flight keeps the flags it shows. It also keeps a flag
///   the server took a write to after the fetch was asked
///   (`MessageShields.flagWriteCommitted`), so a late fetch or sweep does
///   not put an old flag back in every list at once. An announcement doesn't
///   say when it was asked and is taken to be as old as a request can be.
/// - **Identity** is folder and UID. A fetch that states a new UIDVALIDITY
///   for a folder ends that folder's rows, and a ref made under another
///   numbering than the folder's reads as gone. The saved lists'
///   `.invalidated` can't mean that here: it is also announced for a hard
///   reload and for Empty Trash, where the rows on screen are still the
///   server's. It puts the folder's announcements on hold until a fetch
///   states the folder's UIDVALIDITY.
///
/// Part of `MailSessionStore` (`rows`). Not observable itself: each row is,
/// and finding one registers nothing.
@MainActor
final class MailRows {
    private struct Held {
        weak var holder: MailRowHolder?
        var refs: Set<MessageRef>
    }

    private let shields: MessageShields
    private let teardownGate: SessionTeardownGate

    private var rows: [MessageRef: MailRow] = [:]
    /// The held refs of each folder, for the writes that name a folder.
    private var refsByFolder: [String: Set<MessageRef>] = [:]
    private var held: [ObjectIdentifier: Held] = [:]
    /// Each folder's UIDVALIDITY as a fetch last stated it, while the folder
    /// has rows.
    private var uidValidities: [String: UInt32] = [:]
    /// Folders whose saved list was dropped while rows of theirs were
    /// loaded: their announcements wait for a fetch to state the folder's
    /// UIDVALIDITY.
    private var doubted: Set<String> = []

    init(shields: MessageShields, teardownGate: SessionTeardownGate) {
        self.shields = shields
        self.teardownGate = teardownGate
    }

    // MARK: - Holders

    /// `holder` now uses exactly `refs`. Rows it named before and no longer
    /// does are let go, and dropped when no other holder names them.
    func hold(_ refs: Set<MessageRef>, for holder: MailRowHolder) {
        releaseDeadHolders()
        let id = ObjectIdentifier(holder)
        let previous = held[id]?.refs ?? []
        held[id] = refs.isEmpty ? nil : Held(holder: holder, refs: refs)
        for ref in refs.subtracting(previous) { retain(ref) }
        for ref in previous.subtracting(refs) { letGo(ref) }
    }

    /// `holder` uses no rows any more.
    func release(_ holder: MailRowHolder) {
        hold([], for: holder)
    }

    /// How many rows are held. For tests.
    var heldRowCount: Int { rows.count }

    private func releaseDeadHolders() {
        for (id, record) in held where record.holder == nil {
            held[id] = nil
            for ref in record.refs { letGo(ref) }
        }
    }

    private func retain(_ ref: MessageRef) {
        if let row = rows[ref] {
            row.holders += 1
            return
        }
        let row = MailRow()
        row.holders = 1
        rows[ref] = row
        refsByFolder[ref.folder, default: []].insert(ref)
    }

    private func letGo(_ ref: MessageRef) {
        guard let row = rows[ref] else { return }
        row.holders -= 1
        guard row.holders <= 0 else { return }
        rows[ref] = nil
        refsByFolder[ref.folder]?.remove(ref)
        // A folder with no rows left has nothing a new numbering could
        // mislabel.
        if refsByFolder[ref.folder]?.isEmpty == true {
            refsByFolder[ref.folder] = nil
            uidValidities[ref.folder] = nil
            doubted.remove(ref.folder)
        }
    }

    // MARK: - Reads

    /// What the table knows of `ref`'s message. A view that reads this for
    /// a ref its list holds is invalidated when that row changes; a ref
    /// nobody holds is `.unloaded` and registers nothing.
    func state(of ref: MessageRef) -> MailRowState {
        guard let row = rows[ref] else { return .unloaded }
        let state = row.state
        if ref.conflicts(withUIDValidity: uidValidities[ref.folder]) { return .gone }
        return state
    }

    func envelope(for ref: MessageRef) -> Envelope? {
        state(of: ref).envelope
    }

    /// The folder's UIDVALIDITY as a fetch last stated it, nil when none
    /// has or the folder has no rows.
    func uidValidity(of folder: String) -> UInt32? {
        uidValidities[folder]
    }

    // MARK: - A fetch

    /// A page of `folder`, asked at `askedAt` through `client`. A stated
    /// `uidValidity` that differs from the one known ends the folder's rows
    /// first; nil or 0 says nothing about the numbering.
    func take(
        _ fetched: [Envelope],
        in folder: String,
        uidValidity: UInt32?,
        askedAt: ContinuousClock.Instant,
        fetchedThrough client: CabalmailClient
    ) {
        guard accepts(client) else { return }
        if let stated = uidValidity, stated != 0 {
            if let known = uidValidities[folder], known != stated { endRows(of: folder) }
            if refsByFolder[folder] != nil { uidValidities[folder] = stated }
            doubted.remove(folder)
        }
        write(fetched.map { $0.folder == nil ? $0.inFolder(folder) : $0 }, askedAt: askedAt)
    }

    /// Search results, each in its own folder, asked at `askedAt` through
    /// `client`. The search wire states no UIDVALIDITY.
    func take(
        _ searched: [SearchedEnvelope],
        askedAt: ContinuousClock.Instant,
        fetchedThrough client: CabalmailClient
    ) {
        guard accepts(client) else { return }
        write(searched.map(\.envelope), askedAt: askedAt)
    }

    // MARK: - The saved lists' announcements

    /// One announcement from `client`'s envelope cache
    /// (`EnvelopeCache.changes()`; `MailRowFollower` is the loop).
    func apply(_ event: EnvelopeCache.ChangeEvent, from client: CabalmailClient) {
        guard accepts(client) else { return }
        switch event {
        case .upserted(let envelopes, let folder):
            guard isVouched(folder) else { return }
            write(envelopes.map { $0.inFolder(folder) }, askedAt: .now - MessageShields.longestRequest)
        case .removed(let uids, let folder):
            guard isVouched(folder) else { return }
            remove(uids.map { MessageRef(folder: folder, uid: $0) })
        case .invalidated(let folder):
            doubt(folder)
        case .cleared:
            for folder in Array(refsByFolder.keys) { doubt(folder) }
        }
    }

    private func doubt(_ folder: String) {
        if hasLoadedRows(folder) { doubted.insert(folder) }
    }

    private func isVouched(_ folder: String) -> Bool {
        guard doubted.contains(folder) else { return true }
        if hasLoadedRows(folder) { return false }
        doubted.remove(folder)
        return true
    }

    private func hasLoadedRows(_ folder: String) -> Bool {
        refsByFolder[folder]?.contains { rows[$0]?.state.envelope != nil } ?? false
    }

    // MARK: - Writes made here

    /// Adds or removes `flag` on the loaded rows among `refs`, as a writer
    /// shows it when its write begins, or takes it back when it fails.
    func setFlag(_ flag: Flag, added: Bool, on refs: some Sequence<MessageRef>) {
        for ref in refs {
            guard let row = rows[ref], let envelope = row.state.envelope else { continue }
            var flags = envelope.flags
            if added { flags.insert(flag) } else { flags.remove(flag) }
            row.set(.loaded(envelope.withFlags(flags)))
        }
    }

    /// The server confirmed `refs` gone from their folders.
    func remove(_ refs: some Sequence<MessageRef>) {
        for ref in refs { rows[ref]?.set(.gone) }
    }

    /// Nothing is left of `folder` as the table knew it (Empty Trash): its
    /// rows are gone and its numbering is unknown again.
    func forgetFolder(_ folder: String) {
        endRows(of: folder)
        uidValidities[folder] = nil
        doubted.remove(folder)
    }

    /// Sign-out's share of `MailSessionStore.forgetAccount()`. Each row is
    /// emptied before it is forgotten, so whatever still observes one lets
    /// go of the last account's envelope.
    func reset() {
        for row in rows.values { row.set(.unloaded) }
        rows = [:]
        refsByFolder = [:]
        held = [:]
        uidValidities = [:]
        doubted = []
    }

    // MARK: - The write

    private func accepts(_ client: CabalmailClient) -> Bool {
        !teardownGate.hasEnded(client)
    }

    private func endRows(of folder: String) {
        for ref in refsByFolder[folder] ?? [] { rows[ref]?.set(.gone) }
    }

    /// Writes each envelope, placed in its folder, to its row if one is
    /// held, as far as the writes in flight and just taken allow.
    private func write(_ envelopes: [Envelope], askedAt: ContinuousClock.Instant) {
        var confirmedGone: [String: Set<MessageRef>] = [:]
        for envelope in envelopes {
            guard let ref = envelope.ref, let row = rows[ref], !shields.isRemoving(ref) else { continue }
            let gone = confirmedGone[ref.folder] ?? shields.confirmedRemovalRefs(folderPath: ref.folder)
            confirmedGone[ref.folder] = gone
            guard !gone.contains(ref) else { continue }
            row.set(.loaded(shielded(envelope, over: row.state.envelope, ref: ref, askedAt: askedAt)))
        }
    }

    /// `fetched` with the flags the row may keep: all of them while a flag
    /// write is in flight, and otherwise each flag the server took a write
    /// to after the fetch was asked.
    private func shielded(
        _ fetched: Envelope,
        over local: Envelope?,
        ref: MessageRef,
        askedAt: ContinuousClock.Instant
    ) -> Envelope {
        guard let local, local.flags != fetched.flags else { return fetched }
        if shields.isWritingFlags(ref) { return fetched.withFlags(local.flags) }
        var flags = fetched.flags
        for flag in fetched.flags.symmetricDifference(local.flags)
        where shields.flagWriteCommitted(on: ref, flag: flag, after: askedAt) {
            if local.flags.contains(flag) { flags.insert(flag) } else { flags.remove(flag) }
        }
        return flags == fetched.flags ? fetched : fetched.withFlags(flags)
    }
}
