import XCTest
@testable import CabalmailKit

/// The message lists an older build saved as a JSON file per folder, read
/// into `mail.sqlite` the first time each folder is used
/// (`PendingSnapshotFiles`, `docs/1.x/post-wave-3/sqlite-mail-store.md`,
/// PR 2.2). The files here are written by the storage those builds run.
final class SnapshotImportTests: SnapshotImportTestCase {
    // MARK: - What comes in

    func testAFolderAnOlderBuildSavedReadsBackAsItWasAndItsFileGoes() async throws {
        try await olderBuildSaves([1, 2, 3], window: record(uids: [3, 2, 1]), in: "INBOX")
        let cache = try makeCache()

        let found = await cache.snapshot(for: "INBOX")
        let snapshot = try XCTUnwrap(found)
        XCTAssertEqual(snapshot.uidValidity, 7)
        XCTAssertEqual(snapshot.uidNext, 4)
        XCTAssertEqual(Set(snapshot.envelopes.keys), [1, 2, 3])
        XCTAssertEqual(snapshot.envelopes[2]?.subject, "Message 2")
        XCTAssertEqual(snapshot.window, record(uids: [3, 2, 1]))
        XCTAssertFalse(fileExists(for: "INBOX"), "an imported file is deleted")
        XCTAssertEqual(try rowCount("INBOX"), 3)
    }

    /// A file in the shape builds wrote before a snapshot carried a window
    /// record comes in too, with none.
    func testAFileWrittenBeforeTheWindowRecordComesIn() async throws {
        struct EarlierSnapshot: Codable {
            let uidValidity: UInt32
            let uidNext: UInt32
            let envelopes: [UInt32: Envelope]
        }
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try JSONEncoder().encode(EarlierSnapshot(uidValidity: 7, uidNext: 4, envelopes: [1: envelope(1)]))
            .write(to: file(for: "INBOX"))
        let cache = try makeCache()

        let snapshot = await cache.snapshot(for: "INBOX")
        XCTAssertEqual(snapshot.map { Set($0.envelopes.keys) }, [1])
        XCTAssertNil(snapshot?.window)
    }

    /// A file's name is all that says whose it is, and #1871's pairs and a
    /// pair that differ only in case have different names.
    func testEachFileComesInAsItsOwnFolder() async throws {
        let folders = ["zzc/qq", "zzc_qq", "Foo", "foo"]
        for (offset, folder) in folders.enumerated() {
            try await olderBuildSaves([UInt32(offset + 1)], uidValidity: UInt32(100 + offset), in: folder)
        }
        let cache = try makeCache()

        for (offset, folder) in folders.enumerated() {
            let snapshot = await cache.snapshot(for: folder)
            XCTAssertEqual(snapshot?.uidValidity, UInt32(100 + offset), folder)
            XCTAssertEqual(snapshot.map { Set($0.envelopes.keys) }, [UInt32(offset + 1)], folder)
        }
    }

    /// A file is there because an older build ran after the rows were
    /// written, so it replaces them, rows it does not hold included.
    func testAFileReplacesTheRowsItsFolderHad() async throws {
        try await thisBuildSaves([1, 2, 3], in: "INBOX")
        try await thisBuildSaves([4], in: "Archive")
        try await olderBuildSaves([9], uidValidity: 8, in: "INBOX")
        let cache = try makeCache()

        let snapshot = await cache.snapshot(for: "INBOX")
        XCTAssertEqual(snapshot?.uidValidity, 8)
        XCTAssertEqual(snapshot.map { Set($0.envelopes.keys) }, [9])
        let archive = await uids("Archive", in: cache)
        XCTAssertEqual(archive, [4], "a folder with no file keeps its rows")
    }

    /// The JSON storage read such a file as no saved list, and it is newer
    /// than the rows.
    func testAFileThatDoesNotDecodeClearsItsFoldersRowsAndGoes() async throws {
        try await thisBuildSaves([1, 2], in: "INBOX")
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data("not a snapshot".utf8).write(to: file(for: "INBOX"))
        let cache = try makeCache()

        let snapshot = await cache.snapshot(for: "INBOX")
        XCTAssertNil(snapshot)
        XCTAssertFalse(fileExists(for: "INBOX"))
        XCTAssertEqual(try rowCount("INBOX"), 0)
    }

    /// The names from before #1871 say nothing about whose they are.
    func testAFileUnderAnOldNameIsSweptNotImported() async throws {
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let old = legacy.appendingPathComponent("zzc_qq.envelopes.json")
        try JSONEncoder().encode(
            EnvelopeCache.Snapshot(uidValidity: 7, uidNext: 2, envelopes: [1: envelope(1)])
        ).write(to: old)
        let cache = try makeCache()

        let flat = await cache.snapshot(for: "zzc_qq")
        let nested = await cache.snapshot(for: "zzc/qq")
        XCTAssertNil(flat)
        XCTAssertNil(nested)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
    }

    // MARK: - Writes to a folder still waiting

    func testAWriteToAFolderStillWaitingImportsItFirst() async throws {
        try await olderBuildSaves([1, 2], in: "INBOX")
        try await olderBuildSaves([5, 6], in: "Archive")
        let cache = try makeCache()

        try await cache.merge(envelopes: [envelope(3)], uidValidity: 7, uidNext: 4, into: "INBOX")
        try await cache.remove(uids: [5], folder: "Archive")

        let inbox = await uids("INBOX", in: cache)
        let archive = await uids("Archive", in: cache)
        XCTAssertEqual(inbox, [1, 2, 3], "the merge landed on the imported rows")
        XCTAssertEqual(archive, [6])
        XCTAssertFalse(fileExists(for: "INBOX"))
        XCTAssertFalse(fileExists(for: "Archive"))
    }

    /// A whole snapshot replaces the folder, so the file has nothing to
    /// add and must not come back.
    func testStoringAWholeSnapshotDiscardsTheFile() async throws {
        try await olderBuildSaves([1, 2], in: "INBOX")
        let cache = try makeCache()

        try await cache.store(
            EnvelopeCache.Snapshot(uidValidity: 9, uidNext: 5, envelopes: [4: envelope(4)]), for: "INBOX"
        )

        let now = await uids("INBOX", in: cache)
        XCTAssertEqual(now, [4])
        XCTAssertFalse(fileExists(for: "INBOX"))
        let relaunched = try makeCache()
        let later = await uids("INBOX", in: relaunched)
        XCTAssertEqual(later, [4], "and a later launch does not find the file")
    }

    /// Spotlight indexed the folder when the older build wrote it; a list
    /// already on disk at launch has never been announced.
    func testAnImportAnnouncesNothing() async throws {
        try await olderBuildSaves([1, 2], in: "INBOX")
        let cache = try makeCache()
        let changes = await cache.changes()

        _ = await cache.snapshot(for: "INBOX")
        try await cache.merge(envelopes: [envelope(3)], uidValidity: 7, uidNext: 4, into: "INBOX")

        var iterator = changes.makeAsyncIterator()
        guard case .upserted(let envelopes, _)? = await iterator.next() else {
            return XCTFail("the first event was not the merge")
        }
        XCTAssertEqual(envelopes.map(\.uid), [3])
    }

    // MARK: - Emptying

    /// A file left behind by a cache emptied in place would bring its
    /// folder's mail back.
    func testEmptyingTheCacheDeletesTheFilesStillWaiting() async throws {
        try await olderBuildSaves([1], in: "INBOX")
        try await olderBuildSaves([2], in: "Archive")
        let cache = try makeCache()
        _ = await cache.snapshot(for: "INBOX")

        try await cache.clearAll()

        XCTAssertFalse(fileExists(for: "Archive"))
        let inbox = await uids("INBOX", in: cache)
        let archive = await uids("Archive", in: cache)
        XCTAssertNil(inbox)
        XCTAssertNil(archive)
        let relaunched = try makeCache()
        let later = await uids("Archive", in: relaunched)
        XCTAssertNil(later)
    }

    func testDroppingAFolderDeletesItsFileAndLeavesTheOthers() async throws {
        try await olderBuildSaves([1], in: "INBOX")
        try await olderBuildSaves([2], in: "Archive")
        let cache = try makeCache()

        try await cache.invalidate(folder: "INBOX")

        XCTAssertFalse(fileExists(for: "INBOX"))
        let inbox = await uids("INBOX", in: cache)
        let archive = await uids("Archive", in: cache)
        XCTAssertNil(inbox)
        XCTAssertEqual(archive, [2])
    }

    func testAClosedCacheImportsNothing() async throws {
        try await olderBuildSaves([1], in: "INBOX")
        let cache = try makeCache()
        await cache.close()

        let snapshot = await cache.snapshot(for: "INBOX")

        XCTAssertNil(snapshot)
        XCTAssertTrue(fileExists(for: "INBOX"))
    }
}
