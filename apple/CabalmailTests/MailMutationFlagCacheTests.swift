import XCTest
import CabalmailKit
@testable import CabalmailUI

// `MailMutationService` and the offline envelope cache: a flag change the
// server has confirmed is written to its folder's saved list, whoever made
// it and whether or not a list has the row loaded
// (`docs/1.x/post-wave-3/sqlite-mail-store.md`, PR 2.4). No list is mounted
// in any of these: before this, nothing wrote the change down until a list
// holding the row next paged or refreshed.

private let refused = CabalmailError.server(code: "500", message: "refused")

private func ref(_ uid: UInt32, in folder: String = "INBOX") -> MessageRef {
    MessageRef(folder: folder, uid: uid)
}

@MainActor
final class MailMutationFlagCacheTests: XCTestCase {
    private var fixture: MessageDetailLoadFixture!

    override func setUp() async throws {
        fixture = MessageDetailLoadFixture()
    }

    override func tearDown() async throws {
        fixture.cleanUp()
        fixture = nil
    }

    /// A world whose INBOX has messages 2 and 3 saved, unread and
    /// unflagged, and Archive has message 2.
    private func makeWorld(_ imap: FakeImapClient) async throws -> ServiceWorld {
        let world = try await ServiceWorld(imap, fixture: fixture)
        let inbox = [3, 2].map { TestFixtures.makeEnvelope(uid: UInt32($0)) }
        try await fixture.seedSnapshot(client: world.client, folder: "INBOX", envelopes: inbox)
        try await fixture.seedSnapshot(
            client: world.client, folder: "Archive", envelopes: [TestFixtures.makeEnvelope(uid: 2)]
        )
        return world
    }

    private func savedFlags(_ uid: UInt32, in folder: String = "INBOX", of world: ServiceWorld) async -> Set<Flag>? {
        await world.client.envelopeCache.snapshot(for: folder)?.envelopes[uid]?.flags
    }

    // MARK: - Confirmed

    func testAConfirmedFlagWriteIsSavedInTheFoldersList() async throws {
        let world = try await makeWorld(FakeImapClient())
        let before = await world.client.envelopeCache.snapshot(for: "INBOX")

        _ = await world.mutations.setFlag(
            .seen, added: true, on: [ref(3)], changing: [ref(3)], by: world.composer
        ).value

        let after = await world.client.envelopeCache.snapshot(for: "INBOX")
        XCTAssertEqual(after?.envelopes[3]?.flags, [.seen])
        XCTAssertEqual(after?.envelopes[2], before?.envelopes[2], "the other message is as it was")
        XCTAssertEqual(after?.uidValidity, before?.uidValidity)
        XCTAssertEqual(after?.uidNext, before?.uidNext)
    }

    /// A write across folders is saved in each, and a message with the same
    /// UID in another folder is not touched.
    func testEachFolderOfAWriteIsSaved() async throws {
        let world = try await makeWorld(FakeImapClient())

        _ = await world.mutations.setFlag(
            .flagged, added: true, on: [ref(3), ref(2, in: "Archive")], changing: [ref(3), ref(2, in: "Archive")],
            by: world.composer
        ).value

        let inboxThree = await savedFlags(3, of: world)
        let inboxTwo = await savedFlags(2, of: world)
        let archiveTwo = await savedFlags(2, in: "Archive", of: world)
        XCTAssertEqual(inboxThree, [.flagged])
        XCTAssertEqual(inboxTwo, [])
        XCTAssertEqual(archiveTwo, [.flagged])
    }

    /// The composer's `\Answered` flips nothing a list counts (`changing`
    /// is empty), and is saved all the same.
    func testAWriteThatMovesNoCountIsSavedToo() async throws {
        let world = try await makeWorld(FakeImapClient())

        _ = await world.mutations.setFlag(
            .answered, added: true, on: [ref(3)], changing: [], by: world.composer
        ).value

        let saved = await savedFlags(3, of: world)
        XCTAssertEqual(saved, [.answered])
    }

    func testAConfirmedRemovalOfAFlagIsSaved() async throws {
        let world = try await makeWorld(FakeImapClient())
        _ = await world.mutations.setFlag(
            .flagged, added: true, on: [ref(3)], changing: [ref(3)], by: world.composer
        ).value

        _ = await world.mutations.setFlag(
            .flagged, added: false, on: [ref(3)], changing: [ref(3)], by: world.composer
        ).value

        let saved = await savedFlags(3, of: world)
        XCTAssertEqual(saved, [])
    }

    // MARK: - Refused

    /// Nothing is saved before the server answers, so a refused write has
    /// nothing to take back there.
    func testARefusedFlagWriteLeavesTheSavedListAsItWas() async throws {
        let imap = FakeImapClient()
        await imap.scriptFlagResults([.failure(refused)])
        let world = try await makeWorld(imap)
        let before = await world.client.envelopeCache.snapshot(for: "INBOX")

        let outcome = await world.mutations.setFlag(
            .seen, added: true, on: [ref(3), ref(2)], changing: [ref(3), ref(2)], by: world.composer
        ).value

        XCTAssertEqual(outcome.failed, [ref(3), ref(2)])
        let after = await world.client.envelopeCache.snapshot(for: "INBOX")
        XCTAssertEqual(after?.envelopes, before?.envelopes)
    }

    func testAPartlyRefusedFlagWriteSavesOnlyTheMessagesTheServerChanged() async throws {
        let imap = FakeImapClient()
        await imap.scriptFlagResults([.failure(CabalmailError.bulkPartialFailure(succeeded: [3], failed: [2]))])
        let world = try await makeWorld(imap)

        let outcome = await world.mutations.setFlag(
            .seen, added: true, on: [ref(3), ref(2)], changing: [ref(3), ref(2)], by: world.composer
        ).value

        XCTAssertEqual(outcome.failed, [ref(2)])
        let three = await savedFlags(3, of: world)
        let two = await savedFlags(2, of: world)
        XCTAssertEqual(three, [.seen])
        XCTAssertEqual(two, [])
    }

    // MARK: - After the session ended

    /// A write that answers once its session has ended writes nothing into
    /// its caches, as a removal's answer does not.
    func testAFlagWriteAnsweredAfterSignOutIsNotSaved() async throws {
        let imap = FakeImapClient()
        let world = try await makeWorld(imap)
        await imap.holdNext(.setFlags)
        let write = world.mutations.setFlag(
            .seen, added: true, on: [ref(3)], changing: [ref(3)], by: world.composer
        )
        await imap.awaitHeld(.setFlags)
        world.signOutAndIn()

        await imap.releaseHeld(.setFlags)
        _ = await write.value

        let saved = await savedFlags(3, of: world)
        XCTAssertEqual(saved, [], "the ended session's caches aren't touched")
    }

    // MARK: - Two writes to one flag

    /// Flag, then unflag at once, both out together: whichever order the
    /// answers come in, the saved list ends at the second write's value,
    /// which is what every list shows.
    func testTwoWritesOutTogetherEndAtTheSecondOnesValue() async throws {
        let world = try await makeWorld(FakeImapClient())

        let flag = world.mutations.setFlag(
            .flagged, added: true, on: [ref(3)], changing: [ref(3)], by: world.composer
        )
        let unflag = world.mutations.setFlag(
            .flagged, added: false, on: [ref(3)], changing: [ref(3)], by: world.composer
        )
        _ = await flag.value
        _ = await unflag.value

        let saved = await savedFlags(3, of: world)
        XCTAssertEqual(saved, [])
    }

    /// The first write's answer is held until the second has been taken and
    /// saved: arriving last, it does not put its value back.
    func testAnOlderWriteAnsweringLastDoesNotOverwriteTheNewerOne() async throws {
        let imap = FakeImapClient()
        let world = try await makeWorld(imap)
        await imap.holdNext(.setFlags)
        let flag = world.mutations.setFlag(
            .flagged, added: true, on: [ref(3)], changing: [ref(3)], by: world.composer
        )
        await imap.awaitHeld(.setFlags)
        let unflag = await world.mutations.setFlag(
            .flagged, added: false, on: [ref(3)], changing: [ref(3)], by: world.composer
        ).value
        XCTAssertTrue(unflag.failed.isEmpty)

        await imap.releaseHeld(.setFlags)
        let outcome = await flag.value

        XCTAssertTrue(outcome.failed.isEmpty, "the server took the older write too")
        let saved = await savedFlags(3, of: world)
        XCTAssertEqual(saved, [], "the newer write is where the flag stands")
    }

    /// A refused newer write holds nothing against the older one, whose
    /// value is then the server's.
    func testARefusedNewerWriteLeavesTheOlderOnesValueSaved() async throws {
        let imap = FakeImapClient()
        await imap.scriptFlagResults([.success(()), .failure(refused)])
        let world = try await makeWorld(imap)
        _ = await world.mutations.setFlag(
            .flagged, added: true, on: [ref(3)], changing: [ref(3)], by: world.composer
        ).value

        let unflag = await world.mutations.setFlag(
            .flagged, added: false, on: [ref(3)], changing: [ref(3)], by: world.composer
        ).value

        XCTAssertEqual(unflag.failed, [ref(3)])
        let saved = await savedFlags(3, of: world)
        XCTAssertEqual(saved, [.flagged])
    }
}
