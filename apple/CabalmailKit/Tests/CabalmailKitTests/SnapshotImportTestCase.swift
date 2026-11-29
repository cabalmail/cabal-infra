import XCTest
@testable import CabalmailKit

/// What the snapshot-import suites share: an account directory, an older
/// build that saves JSON files in its `envelopes/`, and this build's cache
/// over `mail.sqlite` beside it.
class SnapshotImportTestCase: XCTestCase {
    /// The account's directory, and where an older build kept its files.
    private(set) var directory: URL!
    var legacy: URL { directory.appendingPathComponent("envelopes") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cabalmail-snapshot-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        // Two tests take permissions away.
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: legacy.path)
        try? FileManager.default.removeItem(at: directory)
    }

    func envelope(_ uid: UInt32) -> Envelope {
        Envelope(uid: uid, subject: "Message \(uid)")
    }

    func record(uids: [UInt32]) -> EnvelopeCache.WindowRecord {
        EnvelopeCache.WindowRecord(total: 600, uidNext: 601, sort: .default, uids: uids)
    }

    func file(for folder: String) -> URL {
        legacy.appendingPathComponent(JSONEnvelopeStorage.fileName(for: folder))
    }

    func fileExists(for folder: String) -> Bool {
        FileManager.default.fileExists(atPath: file(for: folder).path)
    }

    func setPermissions(_ permissions: Int, of url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
    }

    /// An older build saves `uids` for `folder`.
    func olderBuildSaves(
        _ uids: [UInt32], uidValidity: UInt32 = 7, window: EnvelopeCache.WindowRecord? = nil, in folder: String
    ) async throws {
        try await EnvelopeCache(jsonDirectory: legacy).merge(
            envelopes: uids.map(envelope), uidValidity: uidValidity, uidNext: (uids.max() ?? 0) + 1,
            window: window, into: folder
        )
    }

    /// Rows this build saved, through a cache that imports nothing.
    func thisBuildSaves(_ uids: [UInt32], uidValidity: UInt32 = 7, in folder: String) async throws {
        let store = try MailStore(directory: directory)
        try await EnvelopeCache(store: store).merge(
            envelopes: uids.map(envelope), uidValidity: uidValidity, uidNext: (uids.max() ?? 0) + 1, into: folder
        )
        store.close()
    }

    /// This build's cache, made after whatever files the test left.
    func makeCache(store: MailStore? = nil) throws -> EnvelopeCache {
        EnvelopeCache(store: try store ?? MailStore(directory: directory), importingFrom: legacy)
    }

    func uids(_ folder: String, in cache: EnvelopeCache) async -> Set<UInt32>? {
        await cache.snapshot(for: folder).map { Set($0.envelopes.keys) }
    }

    func rowCount(_ folder: String) throws -> Int {
        let store = try MailStore(directory: directory)
        defer { store.close() }
        return try store.withDatabase {
            try $0.rows("SELECT COUNT(*) FROM envelopes WHERE folder = ?", [.text(folder)]).first?.int(0) ?? 0
        }
    }
}
