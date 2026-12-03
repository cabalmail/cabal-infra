import XCTest
import CabalmailKit
@testable import CabalmailUI

// `MailRowFollower`: a client's saved-list announcements
// (`EnvelopeCache.changes()`) reach the row table, until the follower is
// stopped or the client is gone
// (`docs/1.x/post-wave-3/sqlite-mail-store.md`, PR 3.1). What the table
// does with each announcement is in `MailRowsFeedTests`.

private func ref(_ uid: UInt32, in folder: String = "INBOX") -> MessageRef {
    MessageRef(folder: folder, uid: uid)
}

@MainActor
final class MailRowFollowerTests: XCTestCase {
    private var fixture: MessageDetailLoadFixture!
    private var world: RowsWorld!

    override func setUp() async throws {
        fixture = MessageDetailLoadFixture()
        world = try await RowsWorld(fixture: fixture)
    }

    override func tearDown() async throws {
        world = nil
        fixture.cleanUp()
        fixture = nil
    }

    /// Saves message 1 of INBOX, read, as a list's save or a sweep would.
    private func saveMessageOne(through client: CabalmailClient) async throws {
        try await client.envelopeCache.merge(
            envelopes: [TestFixtures.makeEnvelope(uid: 1, flags: [.seen])],
            uidValidity: 7, uidNext: 2, into: "INBOX"
        )
    }

    func testASaveToTheClientsListsReachesAHeldRow() async throws {
        let list = MailRowHolder()
        world.rows.hold([ref(1)], for: list)
        let follower = MailRowFollower()
        XCTAssertFalse(follower.isListening)

        follower.follow(world.client, into: world.rows)
        try await waitUntilOnMainActor { follower.isListening }
        try await saveMessageOne(through: world.client)

        try await waitUntilOnMainActor { world.rows.envelope(for: ref(1)) != nil }
        XCTAssertEqual(world.flags(ref(1)), [.seen])
        XCTAssertEqual(world.rows.envelope(for: ref(1))?.ref, ref(1), "placed in the folder it was announced for")
        follower.stop()
    }

    /// A stopped follower writes nothing more. The second follower, on the
    /// same client into a table of its own, shows the announcement was
    /// made and delivered.
    func testAStoppedFollowerHearsNothingMore() async throws {
        let list = MailRowHolder()
        world.rows.hold([ref(1)], for: list)
        let control = MailRows(shields: world.shields, teardownGate: world.gate)
        control.hold([ref(1)], for: list)
        let stopped = MailRowFollower()
        let listening = MailRowFollower()
        stopped.follow(world.client, into: world.rows)
        listening.follow(world.client, into: control)
        try await waitUntilOnMainActor { stopped.isListening && listening.isListening }

        stopped.stop()
        XCTAssertFalse(stopped.isListening)
        try await saveMessageOne(through: world.client)

        try await waitUntilOnMainActor { control.envelope(for: ref(1)) != nil }
        await MessageDetailLoadFixture.drainMainActor()
        XCTAssertEqual(world.rows.state(of: ref(1)), .unloaded)
        listening.stop()
    }

    /// Sign-out drops the session's client. A follower still running must
    /// not be what keeps it, and its stream ends with the client's cache.
    func testAFollowerDoesNotKeepItsClientAlive() async throws {
        let follower = MailRowFollower()
        weak var client: CabalmailClient?
        do {
            let made = try await fixture.makeClient(imap: FakeImapClient())
            client = made
            follower.follow(made, into: world.rows)
            try await waitUntilOnMainActor { follower.isListening }
        }

        try await waitUntilOnMainActor { client == nil }
        XCTAssertNil(client)
        try await waitUntilOnMainActor { !follower.isListening }
    }
}
