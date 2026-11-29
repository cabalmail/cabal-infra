import XCTest
@testable import CabalmailKit

/// `EnvelopeCache.setFlag(_:added:on:in:)` where it meets `mail.sqlite`
/// itself: the `seen` and `flagged` columns a query reads without decoding
/// an envelope, and a folder whose rows are still in an older build's
/// snapshot file. What the cache answers afterwards is
/// `EnvelopeCacheFlagWriteTests`'.
final class EnvelopeCacheFlagWriteStoreTests: SnapshotImportTestCase {
    private func ref(_ uid: UInt32, in folder: String = "INBOX") -> MessageRef {
        MessageRef(folder: folder, uid: uid)
    }

    /// One row as the file holds it: the two columns, and the flags of the
    /// envelope saved beside them.
    private struct Row: Equatable {
        let seen: Int
        let flagged: Int
        let flags: Set<Flag>
    }

    private func row(_ uid: UInt32, of folder: String = "INBOX", in store: MailStore) throws -> Row? {
        try store.withDatabase { database -> Row? in
            let rows = try database.rows(
                "SELECT seen, flagged, json FROM envelopes WHERE folder = ? AND uid = ?",
                [.text(folder), .integer(Int64(uid))]
            )
            guard let found = rows.first else { return nil }
            let envelope = try JSONDecoder().decode(Envelope.self, from: found.data(2))
            return Row(seen: found.int(0), flagged: found.int(1), flags: envelope.flags)
        }
    }

    // MARK: - The columns

    /// The columns are written with the envelope, in both directions and
    /// for each of the two flags that has one, so a query on `flagged` or
    /// `seen` reads what the saved envelope says.
    func testTheSeenAndFlaggedColumnsFollowTheEnvelope() async throws {
        let store = try MailStore(directory: directory)
        defer { store.close() }
        let cache = try makeCache(store: store)
        try await cache.merge(envelopes: [envelope(1), envelope(2)], uidValidity: 7, uidNext: 3, into: "INBOX")
        XCTAssertEqual(try row(1, in: store), Row(seen: 0, flagged: 0, flags: []))

        try await cache.setFlag(.flagged, added: true, on: [ref(1)], in: "INBOX")
        XCTAssertEqual(try row(1, in: store), Row(seen: 0, flagged: 1, flags: [.flagged]))

        try await cache.setFlag(.seen, added: true, on: [ref(1)], in: "INBOX")
        XCTAssertEqual(try row(1, in: store), Row(seen: 1, flagged: 1, flags: [.seen, .flagged]))

        try await cache.setFlag(.flagged, added: false, on: [ref(1)], in: "INBOX")
        XCTAssertEqual(try row(1, in: store), Row(seen: 1, flagged: 0, flags: [.seen]))

        try await cache.setFlag(.seen, added: false, on: [ref(1)], in: "INBOX")
        XCTAssertEqual(try row(1, in: store), Row(seen: 0, flagged: 0, flags: []))

        XCTAssertEqual(try row(2, in: store), Row(seen: 0, flagged: 0, flags: []), "the other row never moved")
    }

    /// A flag with no column of its own leaves both columns where they
    /// were and is in the envelope.
    func testAFlagWithNoColumnChangesOnlyTheEnvelope() async throws {
        let store = try MailStore(directory: directory)
        defer { store.close() }
        let cache = try makeCache(store: store)
        try await cache.merge(envelopes: [envelope(1)], uidValidity: 7, uidNext: 2, into: "INBOX")

        try await cache.setFlag(.answered, added: true, on: [ref(1)], in: "INBOX")

        XCTAssertEqual(try row(1, in: store), Row(seen: 0, flagged: 0, flags: [.answered]))
    }

    /// No row is made for a message the folder's list never held, and no
    /// folder for one that was never saved.
    func testNoRowIsMadeForAMessageOrAFolderThatHasNone() async throws {
        let store = try MailStore(directory: directory)
        defer { store.close() }
        let cache = try makeCache(store: store)
        try await cache.merge(envelopes: [envelope(1)], uidValidity: 7, uidNext: 2, into: "INBOX")

        try await cache.setFlag(.seen, added: true, on: [ref(9)], in: "INBOX")
        try await cache.setFlag(.seen, added: true, on: [ref(1, in: "Archive")], in: "Archive")

        XCTAssertNil(try row(9, in: store))
        let folders = try store.withDatabase {
            try $0.rows("SELECT folder FROM folders ORDER BY folder").map { $0.string(0) }
        }
        XCTAssertEqual(folders, ["INBOX"])
    }

    // MARK: - A folder still in an older build's file

    /// A folder this build has not opened yet has its rows in the older
    /// build's snapshot file. The flag write brings the file in first and
    /// then marks the row, so the import that would otherwise come later
    /// cannot replace the row with the file's unflagged one.
    func testAWaitingSnapshotFileIsImportedBeforeTheFlagIsWritten() async throws {
        try await olderBuildSaves([1, 2], in: "INBOX")
        XCTAssertTrue(fileExists(for: "INBOX"))
        let store = try MailStore(directory: directory)
        defer { store.close() }
        let cache = try makeCache(store: store)

        try await cache.setFlag(.flagged, added: true, on: [ref(1)], in: "INBOX")

        XCTAssertFalse(fileExists(for: "INBOX"), "the file was imported, and deleted")
        XCTAssertEqual(try row(1, in: store), Row(seen: 0, flagged: 1, flags: [.flagged]))
        XCTAssertEqual(try row(2, in: store), Row(seen: 0, flagged: 0, flags: []))
        let found = await cache.snapshot(for: "INBOX")
        let snapshot = try XCTUnwrap(found)
        XCTAssertEqual(snapshot.uidValidity, 7)
        XCTAssertEqual(Set(snapshot.envelopes.keys), [1, 2])
        XCTAssertEqual(snapshot.envelopes[1]?.flags, [.flagged])
    }
}
