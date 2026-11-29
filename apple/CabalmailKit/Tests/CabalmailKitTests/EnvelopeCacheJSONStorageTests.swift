import XCTest
@testable import CabalmailKit

// The five `EnvelopeCache` suites again, over the JSON file per folder that
// builds before `mail.sqlite` kept, instead of `mail.sqlite`: each subclass
// inherits every test of its suite and changes only where the cache keeps
// its folders, so both storages are held to the same expectations. The
// JSON one no longer ships, but it is what the import reads, and what an
// older build installed over this one writes.

final class EnvelopeCacheJSONTests: EnvelopeCacheTests {
    override func makeCache() throws -> EnvelopeCache {
        try EnvelopeCache(jsonDirectory: tempDir)
    }
}

final class EnvelopeCacheJSONChangeStreamTests: EnvelopeCacheChangeStreamTests {
    override func makeCache() throws -> EnvelopeCache {
        try EnvelopeCache(jsonDirectory: tempDir)
    }
}

final class EnvelopeCacheJSONMarkAllSeenTests: EnvelopeCacheMarkAllSeenTests {
    override func makeCache() throws -> EnvelopeCache {
        try EnvelopeCache(jsonDirectory: tempDir)
    }
}

final class EnvelopeCacheJSONWindowRecordTests: EnvelopeCacheWindowRecordTests {
    override func makeCache() throws -> EnvelopeCache {
        try EnvelopeCache(jsonDirectory: tempDir)
    }
}

final class EnvelopeCacheJSONFlagWriteTests: EnvelopeCacheFlagWriteTests {
    override func makeCache() throws -> EnvelopeCache {
        try EnvelopeCache(jsonDirectory: tempDir)
    }
}
