import XCTest
import Synchronization
import CabalmailKit
@testable import CabalmailUI

/// `FlaggedFeedReads`: the Flagged view's reads of the feed store take
/// turns. A read asked for while another is under way used to run beside
/// it, or, when it was for the next page, not at all (#2626).
@MainActor
final class FlaggedFeedReadsTests: XCTestCase {
    /// A read that stays under way until the test lets it go.
    @MainActor
    private final class HeldRead {
        private(set) var isUnderWay = false
        private var waiting: CheckedContinuation<Void, Never>?

        func run() async {
            isUnderWay = true
            await withCheckedContinuation { waiting = $0 }
        }

        func end() {
            waiting?.resume()
            waiting = nil
        }
    }

    /// What ran, in the order it ran, and how many reads were asked for.
    @MainActor
    private final class Ran {
        var reads: [String] = []
        var asked = 0
    }

    private let reads = FlaggedFeedReads()
    private let ran = Ran()

    /// Asks for a read from a task of its own, as the model's callers do,
    /// and returns once it has been asked for: under way, or waiting its
    /// turn. `returned` runs when the request does.
    private func ask(
        nextPage: Bool = false, returned: @escaping @MainActor () -> Void = {},
        _ read: @escaping @MainActor () async -> Void
    ) async throws -> Task<Void, Never> {
        let before = ran.asked
        let task = Task { [reads, ran] in
            // No suspension lies between this line and the request.
            ran.asked += 1
            await reads.inTurn(nextPage: nextPage, read)
            returned()
        }
        try await waitUntilOnMainActor { self.ran.asked > before }
        return task
    }

    /// A read under way, held.
    private func readUnderWay(_ name: String) async throws -> (held: HeldRead, task: Task<Void, Never>) {
        let held = HeldRead()
        let task = try await ask { [ran] in
            ran.reads.append("\(name) begins")
            await held.run()
            ran.reads.append("\(name) ends")
        }
        try await waitUntilOnMainActor { held.isUnderWay }
        return (held, task)
    }

    func testTheNextPageAskedForDuringAReadIsReadWhenThatReadEnds() async throws {
        let first = try await readUnderWay("first")

        let nextPage = try await ask(nextPage: true) { [ran] in ran.reads.append("next page") }
        let beganBeside = await holdsOnMainActor(within: 0.2) { self.ran.reads.contains("next page") }
        XCTAssertFalse(beganBeside, "it waits for the read under way")

        first.held.end()
        await nextPage.value

        XCTAssertEqual(ran.reads, ["first begins", "first ends", "next page"])
    }

    func testReadsRunOneAtATimeInTheOrderTheyWereAskedFor() async throws {
        let first = try await readUnderWay("first")
        let held = HeldRead()
        let second = try await ask { [ran] in
            ran.reads.append("second begins")
            await held.run()
            ran.reads.append("second ends")
        }
        let third = try await ask { [ran] in ran.reads.append("third") }
        let beganBeside = await holdsOnMainActor(within: 0.2) { self.ran.reads.count > 1 }
        XCTAssertFalse(beganBeside)

        first.held.end()
        try await waitUntilOnMainActor { held.isUnderWay }
        let thirdBeganBeside = await holdsOnMainActor(within: 0.2) { self.ran.reads.contains("third") }
        XCTAssertFalse(thirdBeganBeside, "the third waits for the second")
        held.end()
        await second.value
        await third.value

        XCTAssertEqual(ran.reads, ["first begins", "first ends", "second begins", "second ends", "third"])
    }

    /// The asking row can come on screen twice, and a page of mail landing
    /// asks as well: the page they want is the one already waiting.
    func testASecondRequestForTheNextPageWhileOneWaitsStartsNothingAndReturns() async throws {
        let first = try await readUnderWay("first")
        let nextPage = try await ask(nextPage: true) { [ran] in ran.reads.append("next page") }

        // The second request returns with the first read still under way.
        let returned: @MainActor () -> Void = { [ran] in ran.reads.append("second request returned") }
        let second = try await ask(nextPage: true, returned: returned) { [ran] in
            ran.reads.append("a second next page")
        }
        try await waitUntilOnMainActor { self.ran.reads.count > 1 }
        XCTAssertEqual(ran.reads, ["first begins", "second request returned"])

        first.held.end()
        await nextPage.value
        await second.value
        XCTAssertEqual(ran.reads, ["first begins", "second request returned", "first ends", "next page"])
    }

    func testOnceTheNextPageHasLandedThePageAfterItCanBeAskedFor() async throws {
        await reads.inTurn(nextPage: true) { [ran] in ran.reads.append("page two") }
        await reads.inTurn(nextPage: true) { [ran] in ran.reads.append("page three") }

        XCTAssertEqual(ran.reads, ["page two", "page three"])
    }

    /// A caller that waits on a read (a refresh, a row's mark) has what it
    /// landed when it returns.
    func testARequestReturnsOnceItsOwnReadHasRun() async throws {
        let first = try await readUnderWay("first")
        let second = try await ask(returned: { [ran] in ran.reads.append("second returned") }, { [ran] in
            ran.reads.append("second")
        })
        let returnedEarly = await holdsOnMainActor(within: 0.2) { self.ran.reads.contains("second returned") }
        XCTAssertFalse(returnedEarly)

        first.held.end()
        await second.value

        XCTAssertEqual(ran.reads, ["first begins", "first ends", "second", "second returned"])
    }
}

/// The same in `FlaggedListViewModel`, against a real feed store: the next
/// page asked for while a read of the feed half is under way.
@MainActor
final class FlaggedFeedNextPageTests: XCTestCase {
    private var fixture: FlaggedFixture!

    override func setUp() async throws {
        fixture = try await FlaggedFixture()
    }

    override func tearDown() async throws {
        fixture.tearDown()
    }

    /// More flagged feed items than one read brings, newest first by sort
    /// key and by date alike.
    private func addItems(_ count: Int) async throws {
        let start = FlaggedFixture.date("2026-03-01T00:00:00Z")
        try await fixture.store.upsertItems((0..<count).map { index in
            RssItem(
                feedId: "f", subscriptionId: "s", itemId: "i\(index)", sortKey: String(format: "k%04d", 9999 - index),
                publishedAt: start.addingTimeInterval(TimeInterval(-60 * index)).formatted(.iso8601),
                isFavorite: true
            )
        })
    }

    /// A model with no feed sync, so the only thing a refresh asks of the
    /// feed store is the read.
    private func makeModel() -> FlaggedListViewModel {
        FlaggedListViewModel(
            client: fixture.client, preferences: fixture.preferences, mailStore: fixture.mailStore,
            source: fixture.source, store: fixture.store
        )
    }

    func testTheNextPageAskedForWhileAReadIsUnderWayIsReadWhenThatReadEnds() async throws {
        let size = FlaggedList.feedPageSize
        try await addItems(size + 5)
        let oldest = ItemRef.feed(feedID: "f", sortKey: String(format: "k%04d", 9999 - (size + 4)))
        let model = makeModel()
        model.start()
        try await waitUntilOnMainActor { model.page.next == .feed && !model.mailLoading }
        XCTAssertEqual(model.page.rows.count, size - 1)
        XCTAssertNil(model.row(for: oldest), "the oldest item is on the next page")

        // The store answers nothing from here, so a read asked of it stays
        // under way: the one a refresh makes.
        let hold = try await StoreHold(on: fixture.store)
        defer { hold.release() }
        let refresh = Task { await model.refresh() }
        try await waitUntilOnMainActor { model.isRefreshing && !model.mailLoading }
        // Nothing tells a test that the refresh has asked for its read: it
        // is a hop or two from here, and nothing else can move while the
        // store is held. Asked for too late, the read comes after the next
        // page instead of before it, which is no failure: see below.
        try await Task.sleep(for: .milliseconds(200))

        // The asking row comes on screen.
        model.loadMore()
        hold.release()

        await refresh.value
        try await waitUntilOnMainActor { model.row(for: oldest) != nil }
        // Either order shows every item: a read from the top that came after
        // the next page asks for as many rows as are loaded, and learns from
        // the row past them that the store has no more (#2627).
        XCTAssertEqual(model.page.rows.count, size + 5)
        XCTAssertNil(model.page.next)
        let lostAgain = await holdsOnMainActor(within: 0.3) { model.row(for: oldest) == nil }
        XCTAssertFalse(lostAgain, "no read still to land takes the page away")
    }
}

/// Occupies a feed store, so that nothing else runs on it until the test
/// lets go and every read asked of it meanwhile stays under way.
private final class StoreHold: Sendable {
    private let entered = Mutex(false)
    private let gate = DispatchSemaphore(value: 0)

    /// Returns once the store is occupied.
    @MainActor
    init(on store: RssStore) async throws {
        Task.detached { [self] in await store.occupy(self) }
        try await waitUntilOnMainActor { self.entered.withLock { $0 } }
    }

    /// Lets the store go. Safe to call again.
    func release() {
        gate.signal()
    }

    /// Called on the store: stays there until `release()`.
    func wait() {
        entered.withLock { $0 = true }
        gate.wait()
    }
}

private extension RssStore {
    func occupy(_ hold: StoreHold) {
        hold.wait()
    }
}
