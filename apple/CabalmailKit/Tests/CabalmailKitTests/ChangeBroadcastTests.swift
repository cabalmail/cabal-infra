import XCTest
@testable import CabalmailKit

/// `ChangeBroadcast`: the announcements a store hands its observers. The
/// feed store's own use of it is `RssStoreChangeStreamTests`.
final class ChangeBroadcastTests: XCTestCase {
    /// What is already on `stream`, without waiting for more: cancelling
    /// the drain finishes the stream, which still hands over its buffer.
    private func buffered(_ stream: AsyncStream<Int>) async -> [Int] {
        let drain = Task {
            var seen: [Int] = []
            for await value in stream { seen.append(value) }
            return seen
        }
        drain.cancel()
        return await drain.value
    }

    func testEveryObserverGetsEachAnnouncementInOrder() async {
        let broadcast = ChangeBroadcast<Int>()
        let first = broadcast.stream()
        let second = broadcast.stream()

        broadcast.emit(1)
        broadcast.emit(2)

        let firstSeen = await buffered(first)
        let secondSeen = await buffered(second)
        XCTAssertEqual(firstSeen, [1, 2])
        XCTAssertEqual(secondSeen, [1, 2])
    }

    func testNothingIsReplayedToALateObserver() async {
        let broadcast = ChangeBroadcast<Int>()
        broadcast.emit(1)

        let late = broadcast.stream()
        broadcast.emit(2)

        let seen = await buffered(late)
        XCTAssertEqual(seen, [2])
    }

    func testAStreamEndsWhenTheBroadcastIsReleased() async {
        let stream: AsyncStream<Int>
        do {
            let broadcast = ChangeBroadcast<Int>()
            stream = broadcast.stream()
        }

        let finished = await finishesWithoutCancelling(stream)
        XCTAssertTrue(finished, "a consumer's loop ends with the store that fed it")
    }

    func testAnObserverThatStopsListeningIsForgotten() async throws {
        let broadcast = ChangeBroadcast<Int>()
        XCTAssertFalse(broadcast.hasObservers)

        let stream = broadcast.stream()
        XCTAssertTrue(broadcast.hasObservers)

        _ = await buffered(stream)
        XCTAssertFalse(broadcast.hasObservers, "a finished stream's termination handler drops its observer")
    }
}
