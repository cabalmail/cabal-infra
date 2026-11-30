import XCTest
@testable import CabalmailKit

/// `EnvelopeCache.setFlag(_:added:on:in:)`: a flag change the server has
/// confirmed, written to the folder's saved list whether or not a list has
/// those rows loaded (`docs/1.x/post-wave-3/sqlite-mail-store.md`, PR 2.4).
class EnvelopeCacheFlagWriteTests: XCTestCase {
    private(set) var tempDir: URL!
    private var cache: EnvelopeCache!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cabalmail-envelope-flag-\(UUID().uuidString)")
        cache = try makeCache()
    }

    /// The cache under test. The suite runs once over `mail.sqlite`, which
    /// is what ships, and once over the JSON files of the builds before it
    /// (`EnvelopeCacheJSONStorageTests.swift`), with the same expectations.
    func makeCache() throws -> EnvelopeCache {
        try EnvelopeCache(directory: tempDir)
    }

    override func tearDown() async throws {
        cache = nil
        try? FileManager.default.removeItem(at: tempDir)
    }

    private func ref(_ uid: UInt32, uidValidity: UInt32? = nil, folder: String = "Archive") -> MessageRef {
        MessageRef(folder: folder, uid: uid, uidValidity: uidValidity)
    }

    /// Three messages in Archive under UIDVALIDITY 100: one flagged, one
    /// plain, one read.
    private func saveArchive(window: EnvelopeCache.WindowRecord? = nil) async throws {
        try await cache.merge(
            envelopes: [
                Envelope(uid: 1, subject: "flagged", flags: [.flagged]),
                Envelope(uid: 2, subject: "plain"),
                Envelope(uid: 3, subject: "read", flags: [.seen]),
            ],
            uidValidity: 100, uidNext: 4, window: window, into: "Archive"
        )
    }

    private func archive() async throws -> EnvelopeCache.Snapshot {
        let found = await cache.snapshot(for: "Archive")
        return try XCTUnwrap(found)
    }

    // MARK: - What is written

    func testAddingAFlagMarksTheNamedEnvelopesAndNoOthers() async throws {
        try await saveArchive()
        let before = try await archive()

        try await cache.setFlag(.seen, added: true, on: [ref(1), ref(2)], in: "Archive")

        let after = try await archive()
        XCTAssertEqual(after.envelopes[1]?.flags, [.seen, .flagged], "other flags stay")
        XCTAssertEqual(after.envelopes[2]?.flags, [.seen])
        XCTAssertEqual(after.envelopes[3], before.envelopes[3])
        XCTAssertEqual(after.envelopes[1]?.subject, "flagged", "the rest of the envelope stays")
        XCTAssertEqual(Set(after.envelopes.keys), [1, 2, 3])
        XCTAssertEqual(after.uidValidity, 100)
        XCTAssertEqual(after.uidNext, 4)
    }

    func testRemovingAFlagClearsItAndKeepsTheOthers() async throws {
        try await saveArchive()
        try await cache.setFlag(.seen, added: true, on: [ref(1)], in: "Archive")

        try await cache.setFlag(.flagged, added: false, on: [ref(1)], in: "Archive")

        let after = try await archive()
        XCTAssertEqual(after.envelopes[1]?.flags, [.seen])
    }

    /// The composer's `\Answered` is a flag like any other.
    func testAFlagTheListsDoNotCountIsWrittenToo() async throws {
        try await saveArchive()

        try await cache.setFlag(.answered, added: true, on: [ref(2)], in: "Archive")

        let after = try await archive()
        XCTAssertEqual(after.envelopes[2]?.flags, [.answered])
    }

    /// There is no envelope to save for a message the folder's list never
    /// held, so it gets no row.
    func testAMessageWithNoSavedEnvelopeGetsNone() async throws {
        try await saveArchive()
        let before = try await archive()
        let stream = await cache.changes()

        try await cache.setFlag(.seen, added: true, on: [ref(9)], in: "Archive")

        let after = try await archive()
        XCTAssertEqual(after.envelopes, before.envelopes)
        let events = await buffered(stream)
        XCTAssertTrue(events.isEmpty)
    }

    func testAFolderWithNoSavedListStaysWithout() async throws {
        let stream = await cache.changes()

        try await cache.setFlag(.seen, added: true, on: [ref(1)], in: "Archive")

        let snapshot = await cache.snapshot(for: "Archive")
        XCTAssertNil(snapshot)
        let events = await buffered(stream)
        XCTAssertTrue(events.isEmpty)
    }

    /// Only the named folder is written, whatever folders the refs name.
    func testARefForAnotherFolderIsLeftToThatFolder() async throws {
        try await saveArchive()
        try await cache.merge(envelopes: [Envelope(uid: 2)], uidValidity: 7, uidNext: 3, into: "INBOX")

        try await cache.setFlag(.seen, added: true, on: [ref(2, folder: "INBOX")], in: "Archive")

        let after = try await archive()
        XCTAssertEqual(after.envelopes[2]?.flags, [])
        let inbox = await cache.snapshot(for: "INBOX")
        XCTAssertEqual(inbox?.envelopes[2]?.flags, [])
    }

    // MARK: - UIDVALIDITY

    /// A ref made before the folder was renumbered names a UID that may be
    /// another message now.
    func testARefFromAnotherUIDValidityIsPassedOver() async throws {
        try await saveArchive()

        try await cache.setFlag(
            .seen, added: true, on: [ref(1, uidValidity: 99), ref(2, uidValidity: 100)], in: "Archive"
        )

        let after = try await archive()
        XCTAssertEqual(after.envelopes[1]?.flags, [.flagged], "made under 99, and the folder is at 100")
        XCTAssertEqual(after.envelopes[2]?.flags, [.seen])
    }

    func testARefThatKnowsNoUIDValidityIsApplied() async throws {
        try await saveArchive()

        try await cache.setFlag(.seen, added: true, on: [ref(2)], in: "Archive")

        let after = try await archive()
        XCTAssertEqual(after.envelopes[2]?.flags, [.seen])
    }

    // MARK: - The window record

    /// The rows are the same rows, so the record that vouches for them
    /// stays.
    func testTheWindowRecordIsKept() async throws {
        let record = EnvelopeCache.WindowRecord(total: 600, uidNext: 601, sort: .default, uids: [1, 2, 3])
        try await saveArchive(window: record)

        try await cache.setFlag(.seen, added: true, on: [ref(1), ref(2)], in: "Archive")

        let after = try await archive()
        XCTAssertEqual(after.window, record)
    }

    // MARK: - What is announced

    /// Only the envelopes it changed are reported, as they now are, so the
    /// Spotlight indexer re-indexes those alone.
    func testOnlyTheChangedEnvelopesAreReported() async throws {
        try await saveArchive()
        let stream = await cache.changes()

        try await cache.setFlag(.seen, added: true, on: [ref(2), ref(3), ref(9)], in: "Archive")

        let events = await buffered(stream)
        guard events.count == 1, case .upserted(let envelopes, let folder) = events[0] else {
            return XCTFail("expected one upsert, got \(events)")
        }
        XCTAssertEqual(folder, "Archive")
        XCTAssertEqual(envelopes.map(\.uid), [2])
        XCTAssertEqual(envelopes.first?.flags, [.seen])
    }

    func testAFlagAlreadyAsAskedIsNotRewritten() async throws {
        try await saveArchive()
        let stream = await cache.changes()

        try await cache.setFlag(.seen, added: true, on: [ref(3)], in: "Archive")
        try await cache.setFlag(.seen, added: false, on: [ref(2)], in: "Archive")

        let events = await buffered(stream)
        XCTAssertTrue(events.isEmpty)
    }

    // MARK: - A closed cache

    /// The account's directory belongs to whoever closed the cache: a flag
    /// change answered after sign-out is not written into it.
    func testAClosedCacheWritesNothing() async throws {
        try await saveArchive()
        await cache.close()

        do {
            try await cache.setFlag(.seen, added: true, on: [ref(2)], in: "Archive")
            XCTFail("a closed cache took a flag write")
        } catch {
            // Refused, which is the point; the caller does not look at why.
        }
    }

    /// The events already on `stream`, without waiting for more.
    private func buffered(_ stream: AsyncStream<EnvelopeCache.ChangeEvent>) async -> [EnvelopeCache.ChangeEvent] {
        let drain = Task {
            var events: [EnvelopeCache.ChangeEvent] = []
            for await event in stream { events.append(event) }
            return events
        }
        drain.cancel()
        return await drain.value
    }
}
