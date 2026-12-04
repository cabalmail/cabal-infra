import XCTest
import CabalmailKit
@testable import CabalmailUI

// `MailRows`' two feeds (`docs/1.x/post-wave-3/sqlite-mail-store.md`,
// PR 3.1): a fetch, which writes at once, and the saved lists'
// announcements (`EnvelopeCache.changes()`), which arrive later and from
// writers the table never asked. Both pass the shields a list's merge
// passes (`FolderWindowLoader.shieldFetched`), and neither may put back a
// flag the server has just taken a write to. Holders, reads and sign-out
// are in `MailRowsTests`.

private func ref(_ uid: UInt32, in folder: String = "INBOX") -> MessageRef {
    MessageRef(folder: folder, uid: uid)
}

private func envelope(_ uid: UInt32, _ flags: Set<Flag> = []) -> Envelope {
    TestFixtures.makeEnvelope(uid: uid, flags: flags)
}

@MainActor
final class MailRowsFeedTests: XCTestCase {
    private var fixture: MessageDetailLoadFixture!
    private var world: RowsWorld!
    private var rows: MailRows { world.rows }
    private var shields: MessageShields { world.shields }
    private var list: MailRowHolder!

    override func setUp() async throws {
        fixture = MessageDetailLoadFixture()
        world = try await RowsWorld(fixture: fixture)
        list = MailRowHolder()
    }

    override func tearDown() async throws {
        list = nil
        world = nil
        fixture.cleanUp()
        fixture = nil
    }

    /// INBOX's messages 1 and 2, held by a list and loaded unread and
    /// unflagged.
    private func loadInbox() {
        rows.hold([ref(1), ref(2)], for: list)
        world.fetch([envelope(1), envelope(2)])
    }

    // MARK: - Announcements

    func testAnAnnouncementFillsAHeldRowAndPlacesItInItsFolder() {
        rows.hold([ref(1, in: "Archive")], for: list)

        world.announce(.upserted(envelopes: [envelope(1, [.seen]), envelope(2)], folder: "Archive"))

        XCTAssertEqual(rows.state(of: ref(1, in: "Archive")), .loaded(envelope(1, [.seen]).inFolder("Archive")))
        XCTAssertEqual(rows.heldRowCount, 1)
    }

    /// A list shows its page at once and saves it a second later: the
    /// announcement of that save finds the rows as it would leave them.
    func testTheAnnouncementOfRowsAFetchWroteLeavesThemAsTheyAre() {
        loadInbox()
        let before = [rows.state(of: ref(1)), rows.state(of: ref(2))]

        world.announce(.upserted(envelopes: [envelope(1), envelope(2)], folder: "INBOX"))

        XCTAssertEqual([rows.state(of: ref(1)), rows.state(of: ref(2))], before)
    }

    func testAnAnnouncedFlagChangeReachesTheRow() {
        loadInbox()

        world.announce(.upserted(envelopes: [envelope(1, [.answered])], folder: "INBOX"))

        XCTAssertEqual(world.flags(ref(1)), [.answered])
        XCTAssertEqual(world.flags(ref(2)), [])
    }

    func testAnAnnouncedRemovalMarksTheHeldRowsGone() {
        loadInbox()
        rows.hold([ref(1), ref(2), ref(1, in: "Archive")], for: list)
        world.fetch([envelope(1)], in: "Archive")

        world.announce(.removed(uids: [1, 5], folder: "INBOX"))

        XCTAssertEqual(rows.state(of: ref(1)), .gone)
        XCTAssertNotNil(rows.envelope(for: ref(2)))
        XCTAssertNotNil(rows.envelope(for: ref(1, in: "Archive")), "same UID, another folder")
    }

    // MARK: - Removals in flight and confirmed

    /// The row stays as it was while its removal is out, on both feeds, so
    /// a removal that fails has its row to put back.
    func testARowBeingRemovedIsNotOverwritten() {
        loadInbox()
        shields.beginRemoval([ref(1)])

        world.fetch([envelope(1, [.seen]), envelope(2, [.seen])])
        world.announce(.upserted(envelopes: [envelope(1, [.flagged])], folder: "INBOX"))

        XCTAssertEqual(world.flags(ref(1)), [], "kept as it was")
        XCTAssertEqual(world.flags(ref(2)), [.seen])

        shields.endRemoval([ref(1)])
        world.fetch([envelope(1, [.seen])])
        XCTAssertEqual(world.flags(ref(1)), [.seen], "the removal failed and the row follows fetches again")
    }

    /// IMAP never reuses a UID in a mailbox, so a fetch or sweep that still
    /// carries a message the server confirmed gone was answered before the
    /// removal landed.
    func testAMessageConfirmedGoneIsNotWrittenBack() {
        loadInbox()
        shields.recordConfirmedRemovals([ref(1)])
        rows.remove([ref(1)])

        world.fetch([envelope(1), envelope(2, [.seen])])
        world.announce(.upserted(envelopes: [envelope(1)], folder: "INBOX"))

        XCTAssertEqual(rows.state(of: ref(1)), .gone)
        XCTAssertEqual(world.flags(ref(2)), [.seen])
    }

    // MARK: - Flag writes in flight

    func testARowWithAFlagWriteInFlightKeepsItsFlagsOnBothFeeds() {
        loadInbox()
        shields.beginFlagWrite([ref(1)], flag: .seen, added: true)
        rows.setFlag(.seen, added: true, on: [ref(1)])

        world.fetch([envelope(1, [.flagged]), envelope(2, [.flagged])])
        XCTAssertEqual(world.flags(ref(1)), [.seen], "every flag it shows, as a list's merge keeps them")
        XCTAssertEqual(world.flags(ref(2)), [.flagged])

        world.announce(.upserted(envelopes: [envelope(1)], folder: "INBOX"))
        XCTAssertEqual(world.flags(ref(1)), [.seen])
    }

    // MARK: - An old flag coming back

    /// PR 2.4's open limit: the fetch was asked before the server took the
    /// write and lands after the write ended. Its row still says unread.
    func testAFetchAskedBeforeACommittedWriteDoesNotPutTheOldFlagBack() {
        loadInbox()
        let askedAt = ContinuousClock.now - .seconds(2)
        shields.beginFlagWrite([ref(1)], flag: .seen, added: true)
        rows.setFlag(.seen, added: true, on: [ref(1)])
        shields.recordCommittedFlagWrites([ref(1)], flag: .seen)
        shields.endFlagWrite([ref(1)], flag: .seen, added: true)

        world.fetch([envelope(1), envelope(2)], askedAt: askedAt)

        XCTAssertEqual(world.flags(ref(1)), [.seen])
    }

    /// The mirror image: unflagged here, and the late fetch still carries
    /// the flag.
    func testAFetchAskedBeforeACommittedRemovalOfAFlagDoesNotPutItBack() {
        rows.hold([ref(1)], for: list)
        world.fetch([envelope(1, [.flagged])])
        let askedAt = ContinuousClock.now - .seconds(2)
        rows.setFlag(.flagged, added: false, on: [ref(1)])
        shields.recordCommittedFlagWrites([ref(1)], flag: .flagged)

        world.fetch([envelope(1, [.flagged])], askedAt: askedAt)

        XCTAssertEqual(world.flags(ref(1)), [])
    }

    /// Only the flag the server took a write to is kept. The same late
    /// fetch's other flags are the newest word on them.
    func testOnlyTheCommittedFlagIsKept() {
        loadInbox()
        let askedAt = ContinuousClock.now - .seconds(2)
        rows.setFlag(.seen, added: true, on: [ref(1)])
        shields.recordCommittedFlagWrites([ref(1)], flag: .seen)

        world.fetch([envelope(1, [.flagged, .answered])], askedAt: askedAt)

        XCTAssertEqual(world.flags(ref(1)), [.seen, .flagged, .answered])
    }

    /// A fetch asked after the server took the write knows of it: what it
    /// says stands, even against the table (another device changed it).
    func testAFetchAskedAfterTheCommitIsTheServersWord() {
        loadInbox()
        rows.setFlag(.seen, added: true, on: [ref(1)])
        shields.recordCommittedFlagWrites([ref(1)], flag: .seen, at: ContinuousClock.now - .seconds(5))

        world.fetch([envelope(1)], askedAt: ContinuousClock.now - .seconds(1))

        XCTAssertEqual(world.flags(ref(1)), [])
    }

    /// A refused write commits nothing, so the fetch stands and the row is
    /// back where the server has it.
    func testAWriteTheServerNeverTookKeepsNothing() {
        loadInbox()
        let askedAt = ContinuousClock.now - .seconds(2)
        shields.beginFlagWrite([ref(1)], flag: .seen, added: true)
        rows.setFlag(.seen, added: true, on: [ref(1)])
        shields.endFlagWrite([ref(1)], flag: .seen, added: true)

        world.fetch([envelope(1)], askedAt: askedAt)

        XCTAssertEqual(world.flags(ref(1)), [])
    }

    /// An announcement doesn't say when its rows were fetched (the
    /// Spotlight sweep's top page, for one). It is taken to be as old as a
    /// request can be, so it can't undo a write the server took inside
    /// that time.
    func testAnAnnouncementSoonAfterACommitDoesNotPutTheOldFlagBack() {
        loadInbox()
        rows.setFlag(.seen, added: true, on: [ref(1)])
        shields.recordCommittedFlagWrites([ref(1)], flag: .seen)

        world.announce(.upserted(envelopes: [envelope(1), envelope(2, [.seen])], folder: "INBOX"))

        XCTAssertEqual(world.flags(ref(1)), [.seen])
        XCTAssertEqual(world.flags(ref(2)), [.seen], "no write was taken to this row: the announcement stands")
    }

    func testAnAnnouncementLongAfterACommitStands() {
        loadInbox()
        rows.setFlag(.seen, added: true, on: [ref(1)])
        let longAgo = ContinuousClock.now - MessageShields.longestRequest - .seconds(1)
        shields.recordCommittedFlagWrites([ref(1)], flag: .seen, at: longAgo)

        world.announce(.upserted(envelopes: [envelope(1)], folder: "INBOX"))

        XCTAssertEqual(world.flags(ref(1)), [])
    }

    // MARK: - UIDVALIDITY

    func testTheTableLearnsAFoldersUIDValidityFromAFetchThatStatesIt() {
        rows.hold([ref(1)], for: list)
        XCTAssertNil(rows.uidValidity(of: "INBOX"))

        world.fetch([envelope(1)], uidValidity: nil)
        XCTAssertNil(rows.uidValidity(of: "INBOX"), "an unknown reading says nothing")
        world.fetch([envelope(1)], uidValidity: 0)
        XCTAssertNil(rows.uidValidity(of: "INBOX"), "0 is how the app writes unknown")

        world.fetch([envelope(1)], uidValidity: 7)
        XCTAssertEqual(rows.uidValidity(of: "INBOX"), 7)
        world.fetch([envelope(1)], uidValidity: nil)
        XCTAssertEqual(rows.uidValidity(of: "INBOX"), 7, "and takes nothing back")
        XCTAssertNotNil(rows.envelope(for: ref(1)))
    }

    /// The folder's UID space started over: its old rows name nothing, and
    /// the page that says so is written under the new numbering.
    func testAFetchStatingANewUIDValidityEndsTheFoldersRows() {
        loadInbox()
        rows.hold([ref(1), ref(2), ref(1, in: "Archive")], for: list)
        world.fetch([envelope(1)], in: "Archive")

        world.fetch([envelope(2, [.flagged])], uidValidity: 8)

        XCTAssertEqual(rows.state(of: ref(1)), .gone)
        XCTAssertEqual(world.flags(ref(2)), [.flagged], "the new numbering's message 2")
        XCTAssertEqual(rows.uidValidity(of: "INBOX"), 8)
        XCTAssertNotNil(rows.envelope(for: ref(1, in: "Archive")), "another folder's numbering is its own")
    }

    /// A ref a list made under the old numbering can't be answered with the
    /// new numbering's message of the same UID.
    func testARefFromAnotherNumberingReadsAsGone() {
        let old = MessageRef(folder: "INBOX", uid: 2, uidValidity: 7)
        rows.hold([old], for: list)
        world.fetch([envelope(2)], uidValidity: 7)
        XCTAssertNotNil(rows.envelope(for: old))

        world.fetch([envelope(2, [.flagged])], uidValidity: 8)

        XCTAssertEqual(rows.state(of: old), .gone)
        XCTAssertNil(rows.envelope(for: old))
        XCTAssertEqual(
            world.flags(MessageRef(folder: "INBOX", uid: 2, uidValidity: 8)), [.flagged],
            "a ref of the new numbering reads the new message"
        )
        XCTAssertEqual(world.flags(ref(2)), [.flagged], "and a ref with no hint can't be told apart")
    }

    // MARK: - Search rows

    /// Search results state no UIDVALIDITY and come from many folders. They
    /// are held and written like any row, and say nothing about a folder's
    /// numbering.
    func testSearchRowsAreHeldAndWrittenWithNoUIDValidity() {
        let search = MailRowHolder()
        loadInbox()
        let found = [
            SearchedEnvelope(envelope: envelope(1, [.seen]), folder: "INBOX"),
            SearchedEnvelope(envelope: envelope(1), folder: "Archive"),
            SearchedEnvelope(envelope: envelope(4), folder: "Lists"),
        ]
        rows.hold(Set(found.map(\.ref).dropLast()), for: search)

        rows.take(found, askedAt: .now, fetchedThrough: world.client)

        XCTAssertEqual(world.flags(ref(1)), [.seen], "the list's row and the search's are one")
        XCTAssertEqual(rows.envelope(for: ref(1, in: "Archive"))?.folder, "Archive")
        XCTAssertEqual(rows.state(of: ref(4, in: "Lists")), .unloaded, "not held")
        XCTAssertEqual(rows.uidValidity(of: "INBOX"), 7)
        XCTAssertNil(rows.uidValidity(of: "Archive"))
    }

    // MARK: - A saved list dropped

    /// The saved list is dropped for a hard reload and for Empty Trash as
    /// well as for a new UIDVALIDITY, so the rows on screen stay; but what
    /// is announced next may be numbered anew, and is not written under the
    /// old UIDs until a fetch says which numbering holds.
    func testAfterASavedListIsDroppedItsAnnouncementsWaitForAFetch() {
        loadInbox()

        world.announce(.invalidated(folder: "INBOX"))
        XCTAssertNotNil(rows.envelope(for: ref(1)), "the rows a list shows are not dropped")

        world.announce(.upserted(envelopes: [envelope(1, [.flagged])], folder: "INBOX"))
        world.announce(.removed(uids: [2], folder: "INBOX"))
        XCTAssertEqual(world.flags(ref(1)), [])
        XCTAssertNotNil(rows.envelope(for: ref(2)))

        world.fetch([envelope(1), envelope(2)], uidValidity: 7)
        world.announce(.upserted(envelopes: [envelope(1, [.flagged])], folder: "INBOX"))
        XCTAssertEqual(world.flags(ref(1)), [.flagged], "the fetch confirmed the numbering")
    }

    /// The case the wait is for: a sweep found the folder renumbered while
    /// a list still shows its old rows.
    func testAnAnnouncedPageOfANewNumberingIsNotWrittenUnderTheOldUIDs() {
        loadInbox()

        world.announce(.invalidated(folder: "INBOX"))
        world.announce(.upserted(envelopes: [envelope(1, [.flagged]), envelope(2, [.flagged])], folder: "INBOX"))
        XCTAssertEqual(world.flags(ref(1)), [])

        world.fetch([envelope(1, [.flagged])], uidValidity: 8)
        XCTAssertEqual(world.flags(ref(1)), [.flagged])
        XCTAssertEqual(rows.state(of: ref(2)), .gone)
    }

    func testADroppedSavedListHoldsNothingBackWhereNoRowIsLoaded() {
        rows.hold([ref(1)], for: list)

        world.announce(.invalidated(folder: "INBOX"))
        world.announce(.upserted(envelopes: [envelope(1)], folder: "INBOX"))

        XCTAssertNotNil(rows.envelope(for: ref(1)), "nothing here could have been mislabelled")
    }

    func testClearingTheSavedListsPutsEveryLoadedFolderOnHold() {
        loadInbox()
        rows.hold([ref(1), ref(2), ref(1, in: "Archive")], for: list)

        world.announce(.cleared)
        world.announce(.upserted(envelopes: [envelope(1, [.seen])], folder: "INBOX"))
        world.announce(.upserted(envelopes: [envelope(1, [.seen])], folder: "Archive"))

        XCTAssertEqual(world.flags(ref(1)), [], "INBOX had rows loaded")
        XCTAssertEqual(world.flags(ref(1, in: "Archive")), [.seen], "Archive had none")
    }

    // MARK: - An ended session

    /// A fetch or an announcement that arrives once its session has started
    /// ending writes nothing, before the reset or after it, when the rows
    /// held are the next account's.
    func testNeitherFeedWritesForASessionThatHasEnded() {
        loadInbox()
        world.gate.markEnded(world.client)

        world.fetch([envelope(1, [.seen])], uidValidity: 8)
        world.announce(.upserted(envelopes: [envelope(2, [.seen])], folder: "INBOX"))
        world.announce(.removed(uids: [2], folder: "INBOX"))
        rows.take(
            [SearchedEnvelope(envelope: envelope(1, [.flagged]), folder: "INBOX")],
            askedAt: .now, fetchedThrough: world.client
        )

        XCTAssertEqual(world.flags(ref(1)), [])
        XCTAssertEqual(world.flags(ref(2)), [])
        XCTAssertEqual(rows.uidValidity(of: "INBOX"), 7)

        rows.reset()
        rows.hold([ref(1)], for: list)
        world.fetch([envelope(1)])
        world.announce(.upserted(envelopes: [envelope(1)], folder: "INBOX"))
        XCTAssertEqual(rows.state(of: ref(1)), .unloaded, "the last account's row is not put back")
    }
}
