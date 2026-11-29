import XCTest
@testable import CabalmailKit

// The four `EnvelopeCache` suites again, over `mail.sqlite` instead of the
// JSON files: each subclass inherits every test of its suite and changes
// only where the cache keeps its folders, so the SQLite storage is held to
// the expectations the JSON one is.

final class EnvelopeCacheSQLiteTests: EnvelopeCacheTests {
    override func makeCache() throws -> EnvelopeCache {
        try EnvelopeCache(store: MailStore(directory: tempDir))
    }
}

final class EnvelopeCacheSQLiteChangeStreamTests: EnvelopeCacheChangeStreamTests {
    override func makeCache() throws -> EnvelopeCache {
        try EnvelopeCache(store: MailStore(directory: tempDir))
    }
}

final class EnvelopeCacheSQLiteMarkAllSeenTests: EnvelopeCacheMarkAllSeenTests {
    override func makeCache() throws -> EnvelopeCache {
        try EnvelopeCache(store: MailStore(directory: tempDir))
    }
}

final class EnvelopeCacheSQLiteWindowRecordTests: EnvelopeCacheWindowRecordTests {
    override func makeCache() throws -> EnvelopeCache {
        try EnvelopeCache(store: MailStore(directory: tempDir))
    }
}
