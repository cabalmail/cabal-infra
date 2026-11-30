import XCTest
import CabalmailKit
@testable import CabalmailUI

/// `FlaggedFeedHalf` and the read that fills it, against a real feed store:
/// what a read concludes about whether the store holds more. A full page
/// used to be taken to mean it does, and a half that is read whole fills
/// the page a read from the top asks for, every time (#2627).
@MainActor
final class FlaggedFeedHalfTests: XCTestCase {
    private var fixture: FlaggedFixture!
    private var half = FlaggedFeedHalf()
    private let size = FlaggedList.feedPageSize

    override func setUp() async throws {
        fixture = try await FlaggedFixture()
    }

    override func tearDown() async throws {
        fixture.tearDown()
    }

    /// The sort key of the item at `index`, newest first.
    private func key(_ index: Int) -> String {
        String(format: "k%04d", 9999 - index)
    }

    /// Flagged feed items `range`, newest first by sort key and by date
    /// alike.
    private func addItems(_ range: Range<Int>) async throws {
        let start = FlaggedFixture.date("2026-03-01T00:00:00Z")
        try await fixture.store.upsertItems(range.map { index in
            RssItem(
                feedId: "f", subscriptionId: "s", itemId: "i\(index)", sortKey: key(index),
                publishedAt: start.addingTimeInterval(TimeInterval(-60 * index)).formatted(.iso8601),
                isFavorite: true
            )
        })
    }

    /// One read of the store into the half, as the model makes it: from the
    /// top, or with `more` the page after what is loaded.
    private func read(more: Bool = false) async throws {
        let store = FlaggedFeedStore(store: fixture.store, engine: nil)
        let answer = await store.read(half.query(matching: .any, more: more))
        half.land(try XCTUnwrap(answer, "the store could not be read"), more: more)
    }

    /// A model with no feed sync, so all it asks of the feed store is reads.
    private func makeModel() -> FlaggedListViewModel {
        FlaggedListViewModel(
            client: fixture.client, preferences: fixture.preferences, mailStore: fixture.mailStore,
            source: fixture.source, store: fixture.store
        )
    }

    // MARK: - The half and its read

    /// A refresh, a change to the store and a mark on a row each read the
    /// half again from the top, as deep as it is loaded.
    func testAHalfReadWholeIsStillWholeAfterAReadFromTheTop() async throws {
        try await addItems(0..<(size + 5))
        try await read()
        XCTAssertEqual(half.items.count, size)
        XCTAssertTrue(half.hasMore, "five are on the next page")
        try await read(more: true)
        XCTAssertEqual(half.items.count, size + 5)
        XCTAssertFalse(half.hasMore)

        try await read()

        XCTAssertEqual(half.items.count, size + 5)
        XCTAssertFalse(half.hasMore, "the store answered with every row it has, which is not a sign of more")
        XCTAssertNil(half.cutoff, "so no row waits behind a horizon")
    }

    func testAHalfOfExactlyOnePageIsWholeAtItsFirstRead() async throws {
        try await addItems(0..<size)

        try await read()

        XCTAssertEqual(half.items.count, size)
        XCTAssertFalse(half.hasMore)
        XCTAssertNil(half.cutoff)
    }

    /// The row a read asks for past its page says there is more, and is
    /// left for the next page to bring.
    func testOneItemPastAPageIsMoreToReadAndIsNotKept() async throws {
        try await addItems(0..<(size + 1))

        try await read()

        XCTAssertEqual(half.items.count, size)
        XCTAssertEqual(half.items.last?.sortKey, key(size - 1))
        XCTAssertTrue(half.hasMore)
        XCTAssertNotNil(half.cutoff)

        try await read(more: true)

        XCTAssertEqual(half.items.map(\.sortKey), (0...size).map(key), "each item once, in order")
        XCTAssertFalse(half.hasMore)
    }

    func testANextPageThatIsExactlyAPageEndsTheHalf() async throws {
        try await addItems(0..<(size * 2))
        try await read()
        XCTAssertTrue(half.hasMore)

        try await read(more: true)

        XCTAssertEqual(half.items.count, size * 2)
        XCTAssertFalse(half.hasMore)
    }

    /// The other way round: older items that reach the store after the half
    /// was read whole are more to read, and a read from the top says so.
    func testAReadFromTheTopFindsWhatTheStoreGainedBelowAWholeHalf() async throws {
        try await addItems(0..<(size + 5))
        try await read()
        try await read(more: true)
        XCTAssertFalse(half.hasMore)
        try await addItems((size + 5)..<(size + 8))

        try await read()

        XCTAssertEqual(half.items.count, size + 5, "as deep as it was")
        XCTAssertTrue(half.hasMore)

        try await read(more: true)

        XCTAssertEqual(half.items.count, size + 8)
        XCTAssertFalse(half.hasMore)
    }

    // MARK: - In the list

    /// Every read here is from the top and finds the same rows, so the
    /// order the model's opening reads land in does not matter.
    func testAHalfOfExactlyOnePageShowsWholeAndStaysWholeThroughARefresh() async throws {
        try await addItems(0..<size)
        let model = makeModel()

        model.start()

        try await waitUntilOnMainActor { model.feedLoaded && !model.mailLoading }
        XCTAssertEqual(model.page.rows.count, size)
        XCTAssertEqual(model.page.heldBack, 0)
        XCTAssertNil(model.page.next, "nothing is left to read, so no row asks for more")

        await model.refresh()

        XCTAssertEqual(model.page.rows.count, size)
        XCTAssertNil(model.page.next)
        let asksAgain = await holdsOnMainActor(within: 0.3) { model.page.next != nil }
        XCTAssertFalse(asksAgain, "no read still to land holds a row back")
    }
}
