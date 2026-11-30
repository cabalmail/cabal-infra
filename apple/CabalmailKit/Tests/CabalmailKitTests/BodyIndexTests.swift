import XCTest
import CabalmailKitTestSupport
@testable import CabalmailKit

/// The body cache's index against its directory
/// (`docs/1.x/post-wave-3/sqlite-mail-store.md`, PR 2.3): the files are
/// the truth, and the `bodies` table in `mail.sqlite` is brought in step
/// with them once for each connection the store opens, and wherever a
/// missing file is noticed. Neither a wipe nor a store that cannot be
/// opened is held up by it.
final class BodyIndexTests: XCTestCase {
    private var fixture: BodyIndexFixture!

    override func setUp() async throws {
        fixture = try BodyIndexFixture()
    }

    override func tearDown() async throws {
        fixture.tearDown()
    }

    // MARK: - Files with no row

    func testFilesWithNoRowAreGivenOneWithTheirSizeAndInTheOrderOfTheirDates() async throws {
        try fixture.plant(8, size: 120, age: 3_000)
        try fixture.plant(9, size: 80, age: 6_000)
        try fixture.plant(4, size: 50, age: 4_000, in: "Archive")

        try await fixture.save(1, size: 100)

        XCTAssertEqual(try fixture.rows(), [1: 100, 8: 120, 9: 80, 4: 50])
        XCTAssertEqual(try fixture.order(), [9, 4, 8, 1])
    }

    /// What is in the directory and is not a body is not counted and not
    /// removed.
    func testWhatIsNotABodyFileIsLeftAlone() async throws {
        try fixture.plant(8, size: 120, age: 3_000)
        let stray = fixture.fileURL(8).deletingLastPathComponent().appendingPathComponent("notes.txt")
        try fixture.body(5_000).write(to: stray)

        try await fixture.save(1, size: 100)

        XCTAssertEqual(try fixture.rows(), [1: 100, 8: 120])
        XCTAssertTrue(FileManager.default.fileExists(atPath: stray.path))
    }

    /// The directory is listed once for a connection: a file that turns up
    /// behind the cache's back later waits for the next launch.
    func testTheDirectoryIsListedOnceForAConnection() async throws {
        try await fixture.save(1, size: 100)
        try fixture.plant(8, size: 120, age: 3_000)

        try await fixture.save(2, size: 100)
        XCTAssertEqual(try fixture.rows(), [1: 100, 2: 100])

        try await fixture.relaunch()
        try await fixture.save(3, size: 100)
        XCTAssertEqual(try fixture.rows(), [1: 100, 2: 100, 3: 100, 8: 120])
    }

    /// A read of a file with no row gives it one, without a listing.
    func testAReadGivesAFileWithNoRowOne() async throws {
        try await fixture.save(1, size: 100)
        try fixture.plant(8, size: 120, age: 3_000)

        let read = await fixture.read(8)

        XCTAssertEqual(read?.count, 120)
        XCTAssertEqual(try fixture.rows(), [1: 100, 8: 120])
        XCTAssertEqual(try fixture.order(), [1, 8])
    }

    // MARK: - Rows with no file

    func testARowWhoseFileHasGoneIsDroppedWhenTheBodyIsAskedFor() async throws {
        try await fixture.save(1, size: 100)
        try await fixture.save(2, size: 100)
        try FileManager.default.removeItem(at: fixture.fileURL(1))

        let read = await fixture.read(1)

        XCTAssertNil(read)
        XCTAssertEqual(try fixture.rows(), [2: 100])
    }

    func testRowsWhoseFilesHaveGoneAreDroppedAtTheNextLaunch() async throws {
        try await fixture.save(1, size: 400)
        try await fixture.save(2, size: 400)
        try FileManager.default.removeItem(at: fixture.fileURL(1))
        try await fixture.relaunch()

        // 400 + 400 + 300 would be over the capacity, were the lost body
        // still counted.
        try await fixture.save(3, size: 300)

        XCTAssertEqual(try fixture.rows(), [2: 400, 3: 300])
        XCTAssertTrue(fixture.fileExists(2))
    }

    func testARowWithTheWrongSizeIsCorrectedAtTheNextLaunch() async throws {
        try await fixture.save(1, size: 400)
        try fixture.body(150).write(to: fixture.fileURL(1))
        try await fixture.relaunch()

        try await fixture.save(2, size: 100)

        XCTAssertEqual(try fixture.rows(), [1: 150, 2: 100])
    }

    /// The account directory's legacy move replaces `bodies/` at launch
    /// with what an older build left.
    func testAReplacedDirectoryIsBroughtInStepAtTheNextLaunch() async throws {
        try await fixture.save(1, size: 400)
        try await fixture.save(2, size: 400)
        await fixture.cache.close()
        fixture.store.close()
        try FileManager.default.removeItem(at: fixture.bodies)
        try fixture.plant(7, size: 250, age: 5_000)
        try fixture.plant(8, size: 250, age: 2_000)
        try await fixture.relaunch()

        try await fixture.save(3, size: 600)

        XCTAssertEqual(try fixture.rows(), [8: 250, 3: 600], "the older build's oldest body made room")
        XCTAssertFalse(fixture.fileExists(7))
    }

    // MARK: - `mail.sqlite` gone, bodies still there

    /// The file was deleted under the cache (a damaged file, an emptied
    /// list cache). The bodies are adopted on the new connection, in the
    /// order they were last read, which is the date a read leaves on the
    /// file.
    func testBodiesAreAdoptedIntoANewFileInTheOrderTheyWereLastUsed() async throws {
        try await fixture.save(1, size: 400)
        try await fixture.save(2, size: 400)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -3_000)], ofItemAtPath: fixture.fileURL(2).path
        )
        await fixture.read(1)
        XCTAssertNil(try fixture.store.reset())
        XCTAssertFalse(fixture.mailStoreIsOnDisk)

        try await fixture.save(3, size: 400)

        XCTAssertEqual(try fixture.rows(), [1: 400, 3: 400])
        XCTAssertFalse(fixture.fileExists(2))
    }

    // MARK: - A store that cannot be opened

    /// A device still locked after a restart: `mail.sqlite` cannot be
    /// read. Bodies are still saved and still read, nothing is removed,
    /// and the index catches up once the file can be opened.
    func testAStoreThatCannotBeOpenedDoesNotStopBodiesBeingSavedAndRead() async throws {
        try await fixture.save(1, size: 400)
        let file = MailStore.fileURL(in: fixture.directory)
        try await fixture.relaunch()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)

        try await fixture.save(2, size: 400)
        try await fixture.save(3, size: 400)
        let read = await fixture.read(2)

        XCTAssertEqual(read?.count, 400)
        XCTAssertTrue(fixture.fileExists(1), "nothing is removed while the index is out of reach")

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        try await fixture.save(4, size: 100)

        XCTAssertEqual(try fixture.rows(), [2: 400, 3: 400, 4: 100], "caught up, and back within the capacity")
        XCTAssertFalse(fixture.fileExists(1))
    }

    // MARK: - Taking bodies out

    func testRemovingABodyAndInvalidatingAFolderDeleteTheirRows() async throws {
        try await fixture.save(1, size: 100)
        try await fixture.save(2, size: 100)
        try await fixture.save(5, size: 100, in: "Archive")
        try await fixture.save(6, size: 100, in: "Archive")

        await fixture.cache.remove(folder: "INBOX", uidValidity: BodyIndexFixture.validity, uid: 1)
        XCTAssertEqual(try fixture.rows(), [2: 100, 5: 100, 6: 100])

        try await fixture.cache.invalidate(folder: "Archive")
        XCTAssertEqual(try fixture.rows(), [2: 100])
    }

    func testEmptyingTheBodyCacheAloneEmptiesItsIndex() async throws {
        try await fixture.save(1, size: 100)

        try await fixture.cache.clearAll()

        XCTAssertEqual(try fixture.rows(), [:])
        try await fixture.save(2, size: 100)
        XCTAssertEqual(try fixture.rows(), [2: 100])
    }

    /// The wipe empties the lists, which deletes `mail.sqlite`, and then
    /// the bodies. The second step must not make the file again: no cached
    /// file outlives a wipe.
    func testEmptyingTheBodiesAfterTheListsMakesNoFile() async throws {
        let lists = EnvelopeCache(store: fixture.store)
        try await lists.merge(
            envelopes: [TestFixtures.makeEnvelope(uid: 1)], uidValidity: 1, uidNext: 2, into: "INBOX"
        )
        try await fixture.save(1, size: 100)

        try await lists.clearAll()
        try await fixture.cache.clearAll()
        let read = await fixture.read(1)

        XCTAssertNil(read)
        XCTAssertFalse(fixture.mailStoreIsOnDisk, "the wipe left a mail.sqlite behind")
        // And both carry on.
        try await fixture.save(2, size: 100)
        XCTAssertEqual(try fixture.rows(), [2: 100])
    }

    /// The other order, which nothing uses today: rows are left without
    /// files only until the lists are emptied too.
    func testEmptyingTheListsAfterTheBodiesLeavesNoRows() async throws {
        let lists = EnvelopeCache(store: fixture.store)
        try await fixture.save(1, size: 100)

        try await fixture.cache.clearAll()
        try await lists.clearAll()

        XCTAssertFalse(fixture.mailStoreIsOnDisk)
        try await fixture.save(2, size: 100)
        XCTAssertEqual(try fixture.rows(), [2: 100])
    }

    // MARK: - After the stores are closed

    func testAClosedCacheStillRefusesAStore() async throws {
        await fixture.cache.close()
        fixture.store.close()

        do {
            try await fixture.cache.store(
                folder: "INBOX", uidValidity: BodyIndexFixture.validity, uid: 1, bytes: fixture.body(10)
            )
            XCTFail("a closed cache saved a body")
        } catch MailStoreError.closed {
            // As before the index.
        }
        XCTAssertFalse(fixture.fileExists(1))
    }
}
