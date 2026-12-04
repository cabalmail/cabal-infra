import XCTest
@testable import CabalmailKit

/// What the body cache removes at its capacity when its index is in an
/// account's `mail.sqlite` (`docs/1.x/post-wave-3/sqlite-mail-store.md`,
/// PR 2.3), within one run of the app: the order comes from the index's
/// own record of each store and read. `MessageBodyCacheEvictionTests`
/// hold the same rules across a launch.
final class BodyIndexEvictionTests: XCTestCase {
    private var fixture: BodyIndexFixture!

    override func setUp() async throws {
        fixture = try BodyIndexFixture()
    }

    override func tearDown() async throws {
        fixture.tearDown()
    }

    func testAStoreWithinTheCapacityRemovesNothing() async throws {
        try await fixture.save(1, size: 400)
        try await fixture.save(2, size: 400)
        try await fixture.save(3, size: 200)

        XCTAssertEqual(try fixture.rows(), [1: 400, 2: 400, 3: 200])
        XCTAssertTrue(fixture.fileExists(1))
    }

    func testBodiesStoredInOneRunAreRemovedInTheOrderTheyWereStored() async throws {
        try await fixture.save(1, size: 400)
        try await fixture.save(2, size: 400)

        try await fixture.save(3, size: 400)

        XCTAssertEqual(try fixture.rows(), [2: 400, 3: 400])
        XCTAssertFalse(fixture.fileExists(1), "the row went and the file stayed")
        XCTAssertTrue(fixture.fileExists(2))
        XCTAssertTrue(fixture.fileExists(3))
    }

    func testAReadInTheSameRunProtectsABody() async throws {
        try await fixture.save(1, size: 400)
        try await fixture.save(2, size: 400)
        let read = await fixture.read(1)
        XCTAssertEqual(read?.count, 400)

        try await fixture.save(3, size: 400)

        XCTAssertEqual(try fixture.rows(), [1: 400, 3: 400])
        XCTAssertFalse(fixture.fileExists(2))
    }

    func testRemovingStopsOnceTheTotalIsExactlyTheCapacity() async throws {
        try await fixture.save(1, size: 300)
        try await fixture.save(2, size: 300)
        try await fixture.save(3, size: 300)

        try await fixture.save(4, size: 700)

        XCTAssertEqual(try fixture.rows(), [3: 300, 4: 700])
        XCTAssertFalse(fixture.fileExists(1))
        XCTAssertFalse(fixture.fileExists(2))
    }

    func testABodyLargerThanTheCapacityIsNotKeptAndTakesTheOlderOnesWithIt() async throws {
        try await fixture.save(1, size: 300)

        try await fixture.save(2, size: 1500)

        XCTAssertEqual(try fixture.rows(), [:])
        XCTAssertFalse(fixture.fileExists(1))
        XCTAssertFalse(fixture.fileExists(2))
    }

    func testTheCapacityCountsEveryFolderTogether() async throws {
        try await fixture.save(1, size: 400, in: "Archive")
        try await fixture.save(1, size: 400, in: "INBOX")

        try await fixture.save(2, size: 400, in: "INBOX")

        XCTAssertFalse(fixture.fileExists(1, in: "Archive"))
        XCTAssertTrue(fixture.fileExists(1, in: "INBOX"))
        XCTAssertTrue(fixture.fileExists(2, in: "INBOX"))
    }

    /// Saving a body again replaces its file and its row: it is counted
    /// once, at its new size, and is the most recently used.
    func testABodySavedAgainIsCountedOnceAtItsNewSize() async throws {
        try await fixture.save(1, size: 400)
        try await fixture.save(2, size: 400)

        try await fixture.save(1, size: 600)

        XCTAssertEqual(try fixture.rows(), [1: 600, 2: 400])
        XCTAssertEqual(try fixture.order(), [2, 1])
    }

    /// More bodies over the capacity than the index reads at a time while
    /// removing.
    func testManySmallBodiesAreRemovedDownToTheCapacity() async throws {
        for uid in 1...100 {
            try await fixture.save(UInt32(uid), size: 10)
        }
        XCTAssertEqual(try fixture.rows().count, 100)

        try await fixture.save(200, size: 900)

        let rows = try fixture.rows()
        XCTAssertEqual(rows.values.reduce(0, +), 1000)
        XCTAssertEqual(rows.keys.sorted(), Array(91...100) + [200], "the ten most recently stored, and the new one")
        XCTAssertFalse(fixture.fileExists(90))
        XCTAssertTrue(fixture.fileExists(91))
    }
}
