import XCTest
import CabalmailKitTestSupport
@testable import CabalmailKit

/// `mail.sqlite` as the apps reach it: opened in the account's directory by
/// `MailStores`, one connection for every client of the account, closed
/// with the stores and when the last client lets go
/// (`docs/1.x/post-wave-3/sqlite-mail-store.md`, PR 2.2).
final class MailStoreWiringTests: AccountDirectoryTestCase {
    func testAClientKeepsItsMessageListsInItsAccountsMailStore() async throws {
        let alice = try account("cabalmail.example", "alice")
        let home = AccountDirectory.url(for: alice, in: root)
        let client = try makeClient(alice)
        XCTAssertFalse(exists(MailStore.fileURL(in: home)), "making a client reads nothing")

        try await seedMail(in: client, uid: 1)

        XCTAssertTrue(exists(MailStore.fileURL(in: home)))
        XCTAssertFalse(exists(home.appendingPathComponent("envelopes")), "no JSON file is written any more")
    }

    /// The lists an older build left in the account's directory.
    func testAClientReadsWhatAnOlderBuildSavedAndTheFileGoes() async throws {
        let alice = try account("cabalmail.example", "alice")
        let legacy = AccountDirectory.url(for: alice, in: root).appendingPathComponent("envelopes")
        try await EnvelopeCache(jsonDirectory: legacy).merge(
            envelopes: [TestFixtures.makeEnvelope(uid: 4)], uidValidity: 1, uidNext: 5, into: "INBOX"
        )
        XCTAssertEqual(try names(in: legacy).count, 1, "precondition")

        let client = try makeClient(alice)
        let uids = await savedUIDs(in: client)

        XCTAssertEqual(uids, [4])
        XCTAssertEqual(try names(in: legacy), [])
    }

    func testTwoClientsOfOneAccountWriteThroughOneStore() async throws {
        let alice = try account("cabalmail.example", "alice")
        let first = try makeClient(alice)
        let second = try makeClient(alice)

        try await seedMail(in: first, uid: 1)

        XCTAssertTrue(first.envelopeCache === second.envelopeCache)
        let seen = await savedUIDs(in: second)
        XCTAssertEqual(seen, [1])
    }

    /// Emptying in place is not closing: the file goes, and every client of
    /// the account carries on in a new one.
    func testAClearInPlaceLeavesTheStoreWorkingForEveryClient() async throws {
        let alice = try account("cabalmail.example", "alice")
        let home = AccountDirectory.url(for: alice, in: root)
        let first = try makeClient(alice)
        let second = try makeClient(alice)
        try await seedMail(in: first, uid: 1)

        await first.clearLocalData()

        XCTAssertFalse(exists(MailStore.fileURL(in: home)), "deleted, not only emptied")
        let emptied = await second.envelopeCache.snapshot(for: "INBOX")
        XCTAssertNil(emptied)
        try await seedMail(in: second, uid: 2)
        let fromFirst = await savedUIDs(in: first)
        let fromSecond = await savedUIDs(in: second)
        XCTAssertEqual(fromFirst, [2])
        XCTAssertEqual(fromSecond, [2])
        XCTAssertTrue(exists(MailStore.fileURL(in: home)))
    }

    /// One file, one connection: the last client to go closes it, and a
    /// client made straight after opens a working one over the same rows.
    func testTheLastClientToGoClosesTheFileAndTheNextOpensAWorkingOne() async throws {
        let alice = try account("cabalmail.example", "alice")
        let first = try makeClient(alice)
        try await seedMail(in: first, uid: 1)
        let held = first.envelopeCache

        await first.shutdown()
        let second = try makeClient(alice)

        let saved = await savedUIDs(in: second)
        XCTAssertEqual(saved, [1])
        try await seedMail(in: second, uid: 2)
        let after = await savedUIDs(in: second)
        XCTAssertEqual(after, [1, 2])
        do {
            try await held.merge(
                envelopes: [TestFixtures.makeEnvelope(uid: 3)], uidValidity: 1, uidNext: 4, into: "INBOX"
            )
            XCTFail("a cache whose last client has gone still wrote")
        } catch MailStoreError.closed {}
    }

    /// Closing the stores closes the file, so the directory can go and a
    /// cache still held cannot put it back.
    func testClosingTheStoresClosesTheFileAndNothingComesBack() async throws {
        let directory = root.appendingPathComponent("stores")
        let stores = try MailStores(directory: directory, bodyCacheCapacityBytes: 1_024, searchableIndex: index)
        try await stores.envelopeCache.merge(
            envelopes: [TestFixtures.makeEnvelope(uid: 1)], uidValidity: 1, uidNext: 2, into: "INBOX"
        )

        await stores.close()
        try files.removeItem(at: directory)

        let snapshot = await stores.envelopeCache.snapshot(for: "INBOX")
        XCTAssertNil(snapshot)
        do {
            try await stores.envelopeCache.merge(
                envelopes: [TestFixtures.makeEnvelope(uid: 2)], uidValidity: 1, uidNext: 3, into: "INBOX"
            )
            XCTFail("a closed cache took a merge")
        } catch MailStoreError.closed {}
        XCTAssertFalse(exists(directory))
    }
}
