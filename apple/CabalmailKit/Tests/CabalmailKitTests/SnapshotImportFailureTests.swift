import XCTest
@testable import CabalmailKit

/// A snapshot file that cannot be read, and an import SQLite refuses: the
/// failure is that call's, the file and the rows stay as they were, and no
/// folder is left without a saved list for good.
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

    /// What the server just sent is newer than the file and than the rows,
    /// so a merge does not wait for a file that cannot be read: the file
    /// goes, the rows it would have replaced go, and the merge is the list.
    func testAMergeIntoAFolderWhoseFileCannotBeReadDeletesItAndStartsTheFolderAgain() async throws {
        try await thisBuildSaves([1, 2], in: "INBOX")
        try await olderBuildSaves([8, 9], in: "INBOX")
        try setPermissions(0o000, of: file(for: "INBOX"))
        let cache = try makeCache()

        try await cache.merge(envelopes: [envelope(7)], uidValidity: 7, uidNext: 8, into: "INBOX")

        let now = await uids("INBOX", in: cache)
        XCTAssertEqual(now, [7])
        XCTAssertFalse(fileExists(for: "INBOX"))
    }

    /// A file that can be neither read nor deleted must not leave its
    /// folder without a saved list for good: it is passed over until the
    /// next launch, and the folder is answered from its rows.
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
