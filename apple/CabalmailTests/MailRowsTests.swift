import XCTest
import CabalmailKit
@testable import CabalmailUI

// `MailRows`, the account's envelopes by `MessageRef`
// (`docs/1.x/post-wave-3/sqlite-mail-store.md`, PR 3.1): who holds a row,
// what a read answers, the writes the table makes itself, sign-out, and
// which views a change invalidates. The two feeds and their shields are in
// `MailRowsFeedTests`. Nothing in the app uses the table yet, so these and
// that file are what hold its behaviour until PR 3.2.

/// A row table over its own shields and teardown gate, and a client to
/// fetch through.
@MainActor
struct RowsWorld {
    let shields: MessageShields
    let gate: SessionTeardownGate
    let rows: MailRows
    let client: CabalmailClient

    init(fixture: MessageDetailLoadFixture) async throws {
        shields = MessageShields()
        gate = SessionTeardownGate()
        rows = MailRows(shields: shields, teardownGate: gate)
        client = try await fixture.makeClient(imap: FakeImapClient())
    }

    /// A page of `folder` fetched through the world's client.
    func fetch(
        _ envelopes: [Envelope],
        in folder: String = "INBOX",
        uidValidity: UInt32? = 7,
        askedAt: ContinuousClock.Instant = .now
    ) {
        rows.take(envelopes, in: folder, uidValidity: uidValidity, askedAt: askedAt, fetchedThrough: client)
    }

    /// An announcement from the world's client's saved lists.
    func announce(_ event: EnvelopeCache.ChangeEvent) {
        rows.apply(event, from: client)
    }

    func flags(_ ref: MessageRef) -> Set<Flag>? {
        rows.envelope(for: ref)?.flags
    }
}

private func ref(_ uid: UInt32, in folder: String = "INBOX") -> MessageRef {
    MessageRef(folder: folder, uid: uid)
}

private func envelope(_ uid: UInt32, _ flags: Set<Flag> = []) -> Envelope {
    TestFixtures.makeEnvelope(uid: uid, flags: flags)
}

/// Counts an observation's change callbacks, which may come from anywhere.
private final class Changes: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = 0

    func fire() {
        lock.lock()
        fired += 1
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return fired
    }
}

@MainActor
final class MailRowsTests: XCTestCase {
    private var fixture: MessageDetailLoadFixture!
    private var world: RowsWorld!
    private var rows: MailRows { world.rows }

    override func setUp() async throws {
        fixture = MessageDetailLoadFixture()
        world = try await RowsWorld(fixture: fixture)
    }

    override func tearDown() async throws {
        world = nil
        fixture.cleanUp()
        fixture = nil
    }

    // MARK: - Holders

    func testAWriteForARefNobodyHoldsDoesNothing() {
        world.fetch([envelope(1)])
        world.announce(.upserted(envelopes: [envelope(2)], folder: "INBOX"))

        XCTAssertEqual(rows.heldRowCount, 0)
        XCTAssertEqual(rows.state(of: ref(1)), .unloaded)
        XCTAssertNil(rows.envelope(for: ref(2)))
    }

    func testAHeldRefIsUnloadedUntilAFetchWritesIt() {
        let list = MailRowHolder()
        rows.hold([ref(1)], for: list)
        XCTAssertEqual(rows.state(of: ref(1)), .unloaded)
        XCTAssertEqual(rows.heldRowCount, 1)

        world.fetch([envelope(1, [.seen]), envelope(2)])

        XCTAssertEqual(rows.state(of: ref(1)), .loaded(envelope(1, [.seen]).inFolder("INBOX")))
        XCTAssertEqual(rows.envelope(for: ref(1))?.ref, ref(1), "the row names its own message")
        XCTAssertEqual(rows.heldRowCount, 1, "the page's other row is nobody's")
    }

    func testARowLivesWhileAnyHolderNamesIt() {
        let list = MailRowHolder()
        let reader = MailRowHolder()
        rows.hold([ref(1), ref(2)], for: list)
        rows.hold([ref(1)], for: reader)
        world.fetch([envelope(1), envelope(2)])

        rows.release(list)

        XCTAssertNotNil(rows.envelope(for: ref(1)), "the reader still holds it")
        XCTAssertNil(rows.envelope(for: ref(2)))
        XCTAssertEqual(rows.heldRowCount, 1)

        rows.release(reader)
        XCTAssertEqual(rows.heldRowCount, 0)
        rows.release(reader)
        XCTAssertEqual(rows.heldRowCount, 0, "releasing twice changes nothing")
    }

    func testAHoldersNewSetReplacesItsOld() {
        let list = MailRowHolder()
        rows.hold([ref(1), ref(2)], for: list)
        world.fetch([envelope(1), envelope(2), envelope(3)])

        rows.hold([ref(2), ref(3)], for: list)

        XCTAssertNil(rows.envelope(for: ref(1)), "left the window")
        XCTAssertNotNil(rows.envelope(for: ref(2)), "kept, with the envelope it had")
        XCTAssertEqual(rows.state(of: ref(3)), .unloaded, "new, and written by nothing yet")
        XCTAssertEqual(rows.heldRowCount, 2)
    }

    func testAHolderThatWentAwayIsReleasedAtTheNextHold() {
        let reader = MailRowHolder()
        do {
            let list = MailRowHolder()
            rows.hold([ref(1), ref(2)], for: list)
        }
        XCTAssertEqual(rows.heldRowCount, 2, "nothing has told the table yet")

        rows.hold([ref(2)], for: reader)

        XCTAssertEqual(rows.heldRowCount, 1)
        world.fetch([envelope(1), envelope(2)])
        XCTAssertNil(rows.envelope(for: ref(1)))
        XCTAssertNotNil(rows.envelope(for: ref(2)))
    }

    /// A list's ref knows its folder's UIDVALIDITY and a search's doesn't:
    /// the two name one message and share its row.
    func testRefsThatDifferOnlyInTheirHintsShareARow() {
        let list = MailRowHolder()
        let search = MailRowHolder()
        rows.hold([MessageRef(folder: "INBOX", uid: 1, uidValidity: 7)], for: list)
        rows.hold([MessageRef(folder: "INBOX", uid: 1, messageId: "<one@example.com>")], for: search)

        world.fetch([envelope(1)])

        XCTAssertEqual(rows.heldRowCount, 1)
        XCTAssertNotNil(rows.envelope(for: ref(1)))
        rows.release(list)
        XCTAssertNotNil(rows.envelope(for: ref(1)), "the search still holds it")
    }

    // MARK: - Writes made here

    func testSetFlagFlipsTheLoadedRowsItNames() {
        let list = MailRowHolder()
        rows.hold([ref(1), ref(2), ref(3)], for: list)
        world.fetch([envelope(1), envelope(2, [.seen])])

        rows.setFlag(.flagged, added: true, on: [ref(1), ref(3), ref(4)])
        rows.setFlag(.seen, added: false, on: [ref(2)])

        XCTAssertEqual(world.flags(ref(1)), [.flagged])
        XCTAssertEqual(world.flags(ref(2)), [])
        XCTAssertEqual(rows.state(of: ref(3)), .unloaded, "no envelope to flag, and none invented")
        XCTAssertEqual(rows.heldRowCount, 3, "a ref nobody holds gets no row")
    }

    func testAConfirmedRemovalMarksItsHeldRowGone() {
        let list = MailRowHolder()
        rows.hold([ref(1), ref(2)], for: list)
        world.fetch([envelope(1), envelope(2)])

        rows.remove([ref(1), ref(9)])

        XCTAssertEqual(rows.state(of: ref(1)), .gone)
        XCTAssertNil(rows.envelope(for: ref(1)))
        XCTAssertNotNil(rows.envelope(for: ref(2)))
        XCTAssertEqual(rows.heldRowCount, 2, "still held: its holder decides when to let go")
    }

    /// The shields keep a stale fetch from bringing a removed message back
    /// (`MailRowsFeedTests`). Past their window, a fetch that still carries
    /// the message is the server saying it is there.
    func testAFetchLongAfterARemovalLoadsTheRowAgain() {
        let list = MailRowHolder()
        rows.hold([ref(1)], for: list)
        world.fetch([envelope(1)])
        let longAgo = ContinuousClock.now - MessageShields.confirmedRemovalWindow - .seconds(1)
        world.shields.recordConfirmedRemovals([ref(1)], at: longAgo)
        rows.remove([ref(1)])

        world.fetch([envelope(1)])

        XCTAssertNotNil(rows.envelope(for: ref(1)))
    }

    func testForgettingAFolderEndsItsRowsAndNoOthers() {
        let list = MailRowHolder()
        rows.hold([ref(1, in: "Trash"), ref(2, in: "Trash"), ref(1)], for: list)
        world.fetch([envelope(1), envelope(2)], in: "Trash")
        world.fetch([envelope(1)])

        rows.forgetFolder("Trash")

        XCTAssertEqual(rows.state(of: ref(1, in: "Trash")), .gone)
        XCTAssertEqual(rows.state(of: ref(2, in: "Trash")), .gone)
        XCTAssertNil(rows.uidValidity(of: "Trash"))
        XCTAssertNotNil(rows.envelope(for: ref(1)), "same UID, another folder")
        XCTAssertEqual(rows.uidValidity(of: "INBOX"), 7)
    }

    // MARK: - Sign-out

    func testResetForgetsEveryRowAndHolder() {
        let list = MailRowHolder()
        rows.hold([ref(1)], for: list)
        world.fetch([envelope(1)])

        rows.reset()

        XCTAssertEqual(rows.heldRowCount, 0)
        XCTAssertNil(rows.envelope(for: ref(1)))
        XCTAssertNil(rows.uidValidity(of: "INBOX"))
        rows.release(list)
        XCTAssertEqual(rows.heldRowCount, 0, "a holder from before the reset releases nothing")
    }

    /// A view still on screen as the account goes is told its row changed,
    /// so it does not go on drawing the last account's envelope.
    func testResetTellsWhateverStillObservesARow() {
        let list = MailRowHolder()
        rows.hold([ref(1)], for: list)
        world.fetch([envelope(1)])
        let changes = Changes()
        withObservationTracking {
            _ = rows.envelope(for: ref(1))
        } onChange: {
            changes.fire()
        }

        rows.reset()

        XCTAssertEqual(changes.count, 1)
    }

    func testTheMailStoreHasATableAndSignOutResetsIt() {
        let store = AppState().mailStore
        let list = MailRowHolder()
        store.rows.hold([ref(1)], for: list)
        store.rows.take(
            [envelope(1)], in: "INBOX", uidValidity: 7, askedAt: .now, fetchedThrough: world.client
        )
        XCTAssertNotNil(store.rows.envelope(for: ref(1)), "precondition")

        store.forgetAccount()

        XCTAssertEqual(store.rows.heldRowCount, 0)
        XCTAssertNil(store.rows.envelope(for: ref(1)))
    }

    // MARK: - Which views a change invalidates

    /// What a row's view reads is its own row: another row's change is not
    /// its business, however many rows the list shows.
    func testAReadIsNotInvalidatedByAnotherRowsChange() {
        let list = MailRowHolder()
        rows.hold([ref(1), ref(2)], for: list)
        world.fetch([envelope(1), envelope(2)])
        let changes = Changes()
        withObservationTracking {
            _ = rows.envelope(for: ref(1))
        } onChange: {
            changes.fire()
        }

        rows.setFlag(.seen, added: true, on: [ref(2)])
        world.fetch([envelope(2, [.flagged]), envelope(3)])
        rows.remove([ref(2)])
        rows.hold([ref(1), ref(2), ref(3)], for: list)

        XCTAssertEqual(changes.count, 0)
    }

    func testAReadIsInvalidatedByItsOwnRowsChange() {
        let list = MailRowHolder()
        rows.hold([ref(1)], for: list)
        world.fetch([envelope(1)])
        let changes = Changes()
        withObservationTracking {
            _ = rows.envelope(for: ref(1))
        } onChange: {
            changes.fire()
        }

        rows.setFlag(.seen, added: true, on: [ref(1)])

        XCTAssertEqual(changes.count, 1)
    }

    /// A held row with no envelope yet is observed too, so the view that
    /// drew its placeholder draws the row when it lands.
    func testAReadOfAnUnloadedRowIsInvalidatedWhenItLoads() {
        let list = MailRowHolder()
        rows.hold([ref(1)], for: list)
        let changes = Changes()
        withObservationTracking {
            _ = rows.envelope(for: ref(1))
        } onChange: {
            changes.fire()
        }

        world.fetch([envelope(1)])

        XCTAssertEqual(changes.count, 1)
    }

    /// The saved lists announce a page a second after a list showed it. The
    /// same rows again, from either feed or from a write that flips
    /// nothing, redraw no row.
    func testWritingAnEqualRowInvalidatesNothing() {
        let list = MailRowHolder()
        rows.hold([ref(1)], for: list)
        world.fetch([envelope(1, [.seen])])
        let changes = Changes()
        withObservationTracking {
            _ = rows.envelope(for: ref(1))
        } onChange: {
            changes.fire()
        }

        world.fetch([envelope(1, [.seen])])
        world.announce(.upserted(envelopes: [envelope(1, [.seen])], folder: "INBOX"))
        rows.setFlag(.seen, added: true, on: [ref(1)])

        XCTAssertEqual(changes.count, 0)
    }
}
