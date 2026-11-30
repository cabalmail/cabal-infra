import XCTest
@testable import CabalmailKit

class EnvelopeCacheTests: XCTestCase {
    private(set) var tempDir: URL!
    private var cache: EnvelopeCache!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cabalmail-envelope-cache-\(UUID().uuidString)")
        cache = try makeCache()
    }

    /// The cache under test. The suite runs once over `mail.sqlite`, which
    /// is what ships, and once over the JSON files of the builds before it
    /// (`EnvelopeCacheJSONStorageTests.swift`), with the same expectations.
    func makeCache() throws -> EnvelopeCache {
        try EnvelopeCache(directory: tempDir)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private func envelope(uid: UInt32) -> Envelope {
        Envelope(uid: uid, subject: "uid-\(uid)")
    }

    // MARK: - remove(uids:folder:)

    func testRemoveDropsUIDsFromSnapshot() async throws {
        try await cache.merge(
            envelopes: [envelope(uid: 1), envelope(uid: 2), envelope(uid: 3)],
            uidValidity: 100,
            uidNext: 4,
            into: "INBOX"
        )
        try await cache.remove(uids: [2], folder: "INBOX")
        let snapshot = await cache.snapshot(for: "INBOX")
        XCTAssertEqual(Set(snapshot?.envelopes.keys ?? [:].keys), Set([1, 3]))
        XCTAssertEqual(snapshot?.uidValidity, 100)
        XCTAssertEqual(snapshot?.uidNext, 4)
    }

    func testRemoveIsNoOpForUnknownUID() async throws {
        try await cache.merge(
            envelopes: [envelope(uid: 1)],
            uidValidity: 100,
            uidNext: 2,
            into: "INBOX"
        )
        try await cache.remove(uids: [999], folder: "INBOX")
        let snapshot = await cache.snapshot(for: "INBOX")
        XCTAssertEqual(Array(snapshot?.envelopes.keys ?? [:].keys), [1])
    }

    func testRemoveWithoutSnapshotIsNoOp() async throws {
        try await cache.remove(uids: [1], folder: "Nope")
        let snapshot = await cache.snapshot(for: "Nope")
        XCTAssertNil(snapshot)
    }

    // MARK: - clearAll()

    func testClearAllDropsEverySnapshot() async throws {
        try await cache.merge(
            envelopes: [envelope(uid: 1)],
            uidValidity: 100,
            uidNext: 2,
            into: "INBOX"
        )
        try await cache.merge(
            envelopes: [envelope(uid: 7)],
            uidValidity: 100,
            uidNext: 8,
            into: "Archive"
        )
        try await cache.clearAll()
        let inbox = await cache.snapshot(for: "INBOX")
        let archive = await cache.snapshot(for: "Archive")
        XCTAssertNil(inbox)
        XCTAssertNil(archive)
    }

    /// The cache must stay usable after a clear: the next store should land
    /// on disk rather than throw because the directory went missing.
    func testClearAllLeavesCacheUsable() async throws {
        try await cache.merge(
            envelopes: [envelope(uid: 1)],
            uidValidity: 100,
            uidNext: 2,
            into: "INBOX"
        )
        try await cache.clearAll()
        try await cache.merge(
            envelopes: [envelope(uid: 9)],
            uidValidity: 100,
            uidNext: 10,
            into: "INBOX"
        )
        let snapshot = await cache.snapshot(for: "INBOX")
        XCTAssertEqual(Array(snapshot?.envelopes.keys ?? [:].keys), [9])
    }
}
