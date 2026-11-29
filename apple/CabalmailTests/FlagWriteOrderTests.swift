import XCTest
import CabalmailKit
@testable import CabalmailUI

/// `FlagWriteOrder`: of the writes to one flag of one message that the
/// server has taken, the one begun last is the one the saved lists stand
/// on, whichever answered last; and the saves run in the order they were
/// asked for.
@MainActor
final class FlagWriteOrderTests: XCTestCase {
    private let start = ContinuousClock.now

    private func at(_ seconds: Int) -> ContinuousClock.Instant {
        start.advanced(by: .seconds(seconds))
    }

    private func ref(_ uid: UInt32) -> MessageRef {
        MessageRef(folder: "INBOX", uid: uid)
    }

    // MARK: - Claims

    /// Flag, then unflag, answered in that order: each is the newest taken
    /// when it answers, so each is saved and the second value stands.
    func testWritesAnsweredInTheOrderTheyBeganAreEachSaved() {
        let order = FlagWriteOrder()

        let first = order.claim([ref(1)], flag: .flagged, begunAt: at(0), now: at(2))
        let second = order.claim([ref(1)], flag: .flagged, begunAt: at(1), now: at(3))

        XCTAssertEqual(first, [ref(1)])
        XCTAssertEqual(second, [ref(1)])
    }

    /// The older write answers after the newer one was taken: it is not
    /// saved over it.
    func testAnOlderWriteAnsweringLastIsNotSaved() {
        let order = FlagWriteOrder()

        let newer = order.claim([ref(1)], flag: .flagged, begunAt: at(1), now: at(2))
        let older = order.claim([ref(1)], flag: .flagged, begunAt: at(0), now: at(3))

        XCTAssertEqual(newer, [ref(1)])
        XCTAssertEqual(older, [])
    }

    /// A refused write never claims, so it holds nothing against the older
    /// write, whose value is then the server's.
    func testAnOlderWriteIsSavedWhenTheNewerOneWasRefused() {
        let order = FlagWriteOrder()

        // The newer write, begun at 1, is refused: nothing is claimed.
        let older = order.claim([ref(1)], flag: .flagged, begunAt: at(0), now: at(3))

        XCTAssertEqual(older, [ref(1)])
    }

    /// A partly refused newer write holds only the messages it changed.
    func testOnlyTheMessagesTheNewerWriteChangedAreHeld() {
        let order = FlagWriteOrder()
        _ = order.claim([ref(1)], flag: .seen, begunAt: at(1), now: at(2))

        let older = order.claim([ref(1), ref(2)], flag: .seen, begunAt: at(0), now: at(3))

        XCTAssertEqual(older, [ref(2)])
    }

    func testAnotherFlagOfTheSameMessageIsItsOwnQuestion() {
        let order = FlagWriteOrder()
        _ = order.claim([ref(1)], flag: .flagged, begunAt: at(1), now: at(2))

        let older = order.claim([ref(1)], flag: .seen, begunAt: at(0), now: at(3))

        XCTAssertEqual(older, [ref(1)])
    }

    /// Two writes begun at one instant are not told apart, and neither is
    /// dropped: the later answer stands.
    func testWritesBegunAtTheSameInstantAreBothSaved() {
        let order = FlagWriteOrder()

        let one = order.claim([ref(1)], flag: .flagged, begunAt: at(0), now: at(1))
        let other = order.claim([ref(1)], flag: .flagged, begunAt: at(0), now: at(2))

        XCTAssertEqual(one, [ref(1)])
        XCTAssertEqual(other, [ref(1)])
    }

    /// A write is remembered for the window and no longer. One that
    /// answered later than any request can stay out is saved whatever came
    /// between.
    func testAWriteIsForgottenAfterTheWindow() {
        let order = FlagWriteOrder()
        let window = Int(FlagWriteOrder.window.components.seconds)
        _ = order.claim([ref(1)], flag: .flagged, begunAt: at(1), now: at(2))

        let within = order.claim([ref(1)], flag: .flagged, begunAt: at(0), now: at(window))
        let after = order.claim([ref(1)], flag: .flagged, begunAt: at(0), now: at(window + 2))

        XCTAssertEqual(within, [], "the newer write began less than the window ago")
        XCTAssertEqual(after, [ref(1)])
    }

    // MARK: - Saves

    /// A save waits for the one asked for before it, however long that
    /// takes, so two answers reach the cache in the order they were
    /// claimed.
    func testSavesRunInTheOrderTheyWereAskedFor() async {
        let order = FlagWriteOrder()
        let log = SaveLog()
        let (held, release) = AsyncStream<Void>.makeStream()

        let first = order.inTurn {
            for await _ in held { break }
            await log.add("first")
        }
        let second = order.inTurn { await log.add("second") }
        // The second has every chance to run ahead of the first here.
        for _ in 0..<50 { await Task.yield() }
        let early = await log.entries
        XCTAssertEqual(early, [], "the second save waits for the first")

        release.yield()
        await first.value
        await second.value

        let entries = await log.entries
        XCTAssertEqual(entries, ["first", "second"])
    }
}

private actor SaveLog {
    private(set) var entries: [String] = []

    func add(_ entry: String) {
        entries.append(entry)
    }
}
