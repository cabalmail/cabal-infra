import XCTest
@testable import CabalmailKit

/// A snapshot file that cannot be read, and an import SQLite refuses: the
/// failure is that call's, the file and the rows stay as they were, and no
/// folder is left without a saved list.
final class SnapshotImportFailureTests: SnapshotImportTestCase {
    /// The folder is not answered from its older rows meanwhile, and the
    /// file comes in once it can be read.
    func testAFileThatCannotBeReadIsLeftAndImportedLater() async throws {
        try await thisBuildSaves([1], in: "INBOX")
        try await olderBuildSaves([8, 9], in: "INBOX")
        try setPermissions(0o000, of: file(for: "INBOX"))
        let cache = try makeCache()

        let unread = await cache.snapshot(for: "INBOX")
        XCTAssertNil(unread, "not answered from rows older than the file")
        do {
            try await cache.markAllSeen(folder: "INBOX")
            XCTFail("a change was made to rows the file is about to replace")
        } catch {}
        XCTAssertTrue(fileExists(for: "INBOX"))

        try setPermissions(0o644, of: file(for: "INBOX"))
        let imported = await uids("INBOX", in: cache)
        XCTAssertEqual(imported, [8, 9])
        XCTAssertFalse(fileExists(for: "INBOX"))
    }

    /// A merge does not wait for a file that cannot be read, and does not
    /// throw it away either: a device still locked after a restart cannot
    /// read a file that is perfectly good. The file is passed over for this
    /// launch, the merge lands on the rows as they are, and the next launch
    /// imports the file.
    func testAMergeIntoAFolderWhoseFileCannotBeReadPassesItOverUntilTheNextLaunch() async throws {
        try await thisBuildSaves([1, 2], in: "INBOX")
        try await olderBuildSaves([8, 9], in: "INBOX")
        try setPermissions(0o000, of: file(for: "INBOX"))
        let store = try MailStore(directory: directory)
        let cache = try makeCache(store: store)

        try await cache.merge(envelopes: [envelope(7)], uidValidity: 7, uidNext: 8, into: "INBOX")

        let now = await uids("INBOX", in: cache)
        XCTAssertEqual(now, [1, 2, 7], "the rows were kept and the merge landed on them")
        XCTAssertTrue(fileExists(for: "INBOX"), "it is still there for the next launch")

        store.close()
        try setPermissions(0o644, of: file(for: "INBOX"))
        let relaunched = try makeCache()
        let later = await uids("INBOX", in: relaunched)
        XCTAssertEqual(later, [8, 9])
        XCTAssertFalse(fileExists(for: "INBOX"))
    }

    /// The same when the file cannot be deleted either: nothing tries to.
    func testAFileThatCanBeNeitherReadNorDeletedIsPassedOver() async throws {
        try await thisBuildSaves([1, 2], in: "INBOX")
        try await olderBuildSaves([8, 9], in: "INBOX")
        try setPermissions(0o000, of: file(for: "INBOX"))
        try setPermissions(0o555, of: legacy)
        let cache = try makeCache()

        try await cache.merge(envelopes: [envelope(7)], uidValidity: 7, uidNext: 8, into: "INBOX")

        let now = await uids("INBOX", in: cache)
        XCTAssertEqual(now, [1, 2, 7])
        XCTAssertTrue(fileExists(for: "INBOX"), "it is still there for the next launch")
    }

    // MARK: - Before the store has opened

    /// The files are not looked for when the cache is made: a directory
    /// that appears before the cache's first use is still imported.
    func testADirectoryMadeAfterTheCacheButBeforeItsFirstUseIsImported() async throws {
        let cache = try makeCache()
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path), "precondition")

        try await olderBuildSaves([8, 9], in: "INBOX")

        let imported = await uids("INBOX", in: cache)
        XCTAssertEqual(imported, [8, 9])
        XCTAssertFalse(fileExists(for: "INBOX"))
    }

    /// While the store cannot open, a folder with a file waiting is not
    /// answered and its file is not written off; once the store opens, the
    /// file comes in.
    func testAFileWaitsWhileTheStoreCannotOpenAndIsImportedOnceItDoes() async throws {
        try await thisBuildSaves([1], in: "INBOX")
        try await olderBuildSaves([8, 9], in: "INBOX")
        let database = MailStore.fileURL(in: directory)
        try setPermissions(0o000, of: database)
        let cache = try makeCache(store: MailStore(directory: directory, retryInterval: 0))

        let unanswered = await cache.snapshot(for: "INBOX")
        XCTAssertNil(unanswered)
        XCTAssertTrue(fileExists(for: "INBOX"))

        try setPermissions(0o644, of: database)
        let imported = await uids("INBOX", in: cache)
        XCTAssertEqual(imported, [8, 9])
        XCTAssertFalse(fileExists(for: "INBOX"))
    }

    /// A wipe on a cache whose store never opened still deletes the files.
    func testEmptyingACacheThatWasNeverUsedDeletesTheFilesStillWaiting() async throws {
        try await olderBuildSaves([8, 9], in: "INBOX")
        let cache = try makeCache()

        try await cache.clearAll()

        XCTAssertFalse(fileExists(for: "INBOX"))
        let emptied = await cache.snapshot(for: "INBOX")
        XCTAssertNil(emptied)
    }

    #if DEBUG
    /// A write SQLite refuses is that call's failure: the file and the rows
    /// are as they were, and the next use imports.
    func testAnImportThatFailsLeavesTheFileAndTheRowsAndIsTriedAgain() async throws {
        try await thisBuildSaves([1], in: "INBOX")
        try await olderBuildSaves([8, 9], in: "INBOX")
        let store = try MailStore(directory: directory)
        let cache = try makeCache(store: store)
        try store.withDatabase { $0.faults.arm(table: "envelopes") }

        let failed = await cache.snapshot(for: "INBOX")
        XCTAssertNil(failed)
        XCTAssertTrue(fileExists(for: "INBOX"))
        let rows = try store.withDatabase { try $0.rows("SELECT uid FROM envelopes").map { $0.int(0) } }
        XCTAssertEqual(rows, [1], "the import is one transaction")

        let imported = await uids("INBOX", in: cache)
        XCTAssertEqual(imported, [8, 9])
        XCTAssertFalse(fileExists(for: "INBOX"))
    }
    #endif
}
