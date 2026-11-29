import XCTest
@testable import CabalmailKit

/// What `MessageBodyCache` removes when a store takes it past its capacity:
/// the bodies least recently stored or read, oldest first, until the total
/// is back at or under the capacity.
///
/// Each test saves its bodies through the cache, dates their files, and then
/// opens a second cache on the directory, as the next launch does. So the
/// order the bodies were last used in is the one the test gave them, with no
/// waiting, and it is read the way a launch reads it.
final class MessageBodyCacheEvictionTests: XCTestCase {
    private static let capacity: UInt64 = 1000
    private static let validity: UInt32 = 100

    private var directory: URL!
    /// Well before any date a test's own writes carry.
    private let longAgo = Date(timeIntervalSinceNow: -86_400)

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cabalmail-body-eviction-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Tests

    func testAStoreWithinTheCapacityRemovesNothing() async throws {
        let cache = try await relaunched(over: [Saved("INBOX", 1, 400), Saved("INBOX", 2, 400)])

        try await cache.store(folder: "INBOX", uidValidity: Self.validity, uid: 3, bytes: body(200))

        let kept = await remaining(in: cache, of: [("INBOX", 1), ("INBOX", 2), ("INBOX", 3)])
        XCTAssertEqual(kept, ["INBOX/1", "INBOX/2", "INBOX/3"])
    }

    func testAStorePastTheCapacityRemovesTheBodyUsedLongestAgo() async throws {
        let cache = try await relaunched(over: [Saved("INBOX", 1, 400), Saved("INBOX", 2, 400)])

        try await cache.store(folder: "INBOX", uidValidity: Self.validity, uid: 3, bytes: body(400))

        let kept = await remaining(in: cache, of: [("INBOX", 1), ("INBOX", 2), ("INBOX", 3)])
        XCTAssertEqual(kept, ["INBOX/2", "INBOX/3"])
    }

    /// The order is by last use, not by UID or by the order of the files in
    /// their directory: here the highest UID is the oldest.
    func testTheOrderIsByLastUseNotByUID() async throws {
        let cache = try await relaunched(over: [Saved("INBOX", 9, 400), Saved("INBOX", 1, 400)])

        try await cache.store(folder: "INBOX", uidValidity: Self.validity, uid: 5, bytes: body(400))

        let kept = await remaining(in: cache, of: [("INBOX", 9), ("INBOX", 1), ("INBOX", 5)])
        XCTAssertEqual(kept, ["INBOX/1", "INBOX/5"])
    }

    func testRemovingStopsOnceTheTotalIsWithinTheCapacity() async throws {
        let cache = try await relaunched(over: [Saved("INBOX", 1, 300), Saved("INBOX", 2, 300), Saved("INBOX", 3, 300)])

        try await cache.store(folder: "INBOX", uidValidity: Self.validity, uid: 4, bytes: body(300))

        let kept = await remaining(in: cache, of: [("INBOX", 1), ("INBOX", 2), ("INBOX", 3), ("INBOX", 4)])
        XCTAssertEqual(kept, ["INBOX/2", "INBOX/3", "INBOX/4"])
    }

    /// One removal is not enough here, so the next oldest goes too; and a
    /// total of exactly the capacity is within it.
    func testSeveralAreRemovedOldestFirstDownToExactlyTheCapacity() async throws {
        let cache = try await relaunched(over: [Saved("INBOX", 1, 300), Saved("INBOX", 2, 300), Saved("INBOX", 3, 300)])

        try await cache.store(folder: "INBOX", uidValidity: Self.validity, uid: 4, bytes: body(700))

        let kept = await remaining(in: cache, of: [("INBOX", 1), ("INBOX", 2), ("INBOX", 3), ("INBOX", 4)])
        XCTAssertEqual(kept, ["INBOX/3", "INBOX/4"])
    }

    func testAReadProtectsABody() async throws {
        let cache = try await relaunched(over: [Saved("INBOX", 1, 400), Saved("INBOX", 2, 400)])

        let read = await cache.fetch(folder: "INBOX", uidValidity: Self.validity, uid: 1)
        XCTAssertEqual(read?.count, 400)
        try await cache.store(folder: "INBOX", uidValidity: Self.validity, uid: 3, bytes: body(400))

        let kept = await remaining(in: cache, of: [("INBOX", 1), ("INBOX", 2), ("INBOX", 3)])
        XCTAssertEqual(kept, ["INBOX/1", "INBOX/3"])
    }

    /// The capacity is the whole cache's, not a folder's, and the oldest
    /// body goes whichever folder it is in.
    func testTheCapacityCountsEveryFolderTogether() async throws {
        let cache = try await relaunched(over: [Saved("Archive", 1, 400), Saved("INBOX", 1, 400)])

        try await cache.store(folder: "INBOX", uidValidity: Self.validity, uid: 2, bytes: body(400))

        let kept = await remaining(in: cache, of: [("Archive", 1), ("INBOX", 1), ("INBOX", 2)])
        XCTAssertEqual(kept, ["INBOX/1", "INBOX/2"])
    }

    /// A body bigger than the whole capacity: everything older goes, and
    /// then the body itself, and the store does not fail.
    func testABodyLargerThanTheCapacityIsNotKeptAndTakesTheOlderOnesWithIt() async throws {
        let cache = try await relaunched(over: [Saved("INBOX", 1, 300)])

        try await cache.store(folder: "INBOX", uidValidity: Self.validity, uid: 2, bytes: body(1500))

        let kept = await remaining(in: cache, of: [("INBOX", 1), ("INBOX", 2)])
        XCTAssertEqual(kept, [])
    }

    /// The cache goes on working after it has removed bodies: the next
    /// store is counted against what is left.
    func testStoresAfterARemovalAreCountedAgainstWhatIsLeft() async throws {
        let cache = try await relaunched(over: [Saved("INBOX", 1, 400), Saved("INBOX", 2, 400)])
        try await cache.store(folder: "INBOX", uidValidity: Self.validity, uid: 3, bytes: body(400))

        try await cache.store(folder: "INBOX", uidValidity: Self.validity, uid: 4, bytes: body(200))

        let kept = await remaining(in: cache, of: [("INBOX", 1), ("INBOX", 2), ("INBOX", 3), ("INBOX", 4)])
        XCTAssertEqual(kept, ["INBOX/2", "INBOX/3", "INBOX/4"])
    }

    // MARK: - Helpers

    /// A body an earlier cache saved.
    private struct Saved {
        let folder: String
        let uid: UInt32
        let size: Int

        init(_ folder: String, _ uid: UInt32, _ size: Int) {
            self.folder = folder
            self.uid = uid
            self.size = size
        }
    }

    private func body(_ size: Int) -> Data {
        Data(repeating: 0x61, count: size)
    }

    /// A cache on the directory after `bodies` were saved in it by an
    /// earlier one, the first of them used longest ago and each of the rest
    /// a minute after the one before.
    private func relaunched(over bodies: [Saved]) async throws -> MessageBodyCache {
        let earlier = try MessageBodyCache(directory: directory, capacityBytes: Self.capacity)
        for (index, saved) in bodies.enumerated() {
            try await earlier.store(
                folder: saved.folder, uidValidity: Self.validity, uid: saved.uid, bytes: body(saved.size)
            )
            let used = longAgo.addingTimeInterval(TimeInterval(60 * index))
            try FileManager.default.setAttributes(
                [.modificationDate: used], ofItemAtPath: fileURL(folder: saved.folder, uid: saved.uid).path
            )
        }
        return try MessageBodyCache(directory: directory, capacityBytes: Self.capacity)
    }

    private func fileURL(folder: String, uid: UInt32) -> URL {
        directory
            .appendingPathComponent(FolderCacheName.component(for: folder))
            .appendingPathComponent(String(Self.validity))
            .appendingPathComponent("\(uid).eml")
    }

    /// Which of `bodies` the cache still answers with, as `folder/uid`, in
    /// the order asked.
    private func remaining(in cache: MessageBodyCache, of bodies: [(folder: String, uid: UInt32)]) async -> [String] {
        var kept: [String] = []
        for asked in bodies {
            let found = await cache.fetch(folder: asked.folder, uidValidity: Self.validity, uid: asked.uid)
            if found != nil { kept.append("\(asked.folder)/\(asked.uid)") }
        }
        return kept
    }
}
