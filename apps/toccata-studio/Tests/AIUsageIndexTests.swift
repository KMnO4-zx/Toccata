import Foundation
import SQLite3
import XCTest
@testable import toccata_studio

final class AIUsageIndexTests: XCTestCase {
    private func temporaryHome() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    func testTimestampsAndChunkBoundaries() throws {
        XCTAssertEqual(AIJSONL.timestamp("1970-01-01T00:15:01Z"), 901_000)
        XCTAssertEqual(AIJSONL.timestamp("1970-01-01T08:15:01.123+08:00"), 901_123)
        XCTAssertEqual(AIJSONL.timestamp(901_123), 901_123)
        XCTAssertEqual(AIJSONL.timestamp("901123"), 901_123)
        XCTAssertNil(AIJSONL.timestamp("not a timestamp"))
        let url = try temporaryHome().appendingPathComponent("lines.jsonl")
        let expected = ["{}", #"{"body":""# + String(repeating: "日", count: 400_000) + #""}"#, #"{"end":1}"#]
        try Data(expected.joined(separator: "\n").utf8).write(to: url)
        var rows: [Data] = []
        try AIJSONL.forEachLine(in: url) { rows.append($0) }
        XCTAssertEqual(rows.map(\.count), expected.map { $0.utf8.count })
        XCTAssertTrue(rows == expected.map { Data($0.utf8) })
    }

    func testDiscoveryUsesOnlyConfiguredRootsAndPrefersOpenCodeDatabase() throws {
        let home = try temporaryHome()
        let defaults = AISourceLocations(home: home, environment: [:])
        XCTAssertTrue(defaults.detected().isEmpty)
        for dir in [".codex/archived_sessions", ".claude/projects", ".kimi/sessions",
                    ".local/share/opencode/storage/message", ".zcode/cli/db", ".dsh/sessions",
                    ".gemini/antigravity/conversations"] {
            try FileManager.default.createDirectory(at: home.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        XCTAssertFalse(defaults.detected().contains(.zCode))
        try Data().write(to: home.appendingPathComponent(".zcode/cli/db/db.sqlite"))
        XCTAssertFalse(defaults.detected().contains(.antigravity))
        try Data().write(to: home.appendingPathComponent(".gemini/antigravity/conversations/first.db"))
        XCTAssertEqual(defaults.detected(), Set(AIHarness.allCases))
        let database = home.appendingPathComponent(".local/share/opencode/opencode.db")
        try Data().write(to: database)
        XCTAssertEqual(defaults.roots(.openCode).map(\.path), [database.path])
        let custom = AISourceLocations(home: home, environment: [
            "CODEX_HOME": home.path + "/codex", "CLAUDE_CONFIG_DIR": home.path + "/claude",
            "KIMI_CODE_HOME": home.path + "/new", "KIMI_SHARE_DIR": home.path + "/old",
            "XDG_DATA_HOME": home.path + "/xdg", "DSH_HOME": home.path + "/custom"
        ])
        XCTAssertEqual(custom.detected(), [.zCode, .antigravity])
        XCTAssertEqual(custom.roots(.deepSeek).first?.path, home.path + "/custom/sessions")
        XCTAssertEqual(custom.roots(.codex).map(\.path), [home.path + "/codex/sessions", home.path + "/codex/archived_sessions"])
        XCTAssertEqual(custom.roots(.claude).first?.path, home.path + "/claude/projects")
        XCTAssertEqual(custom.roots(.kimiCode).map(\.path), [home.path + "/new/sessions", home.path + "/old/sessions"])
        XCTAssertEqual(custom.roots(.openCode).first?.path, home.path + "/xdg/opencode/storage/message")
    }

    func testKimiMigratedSessionOnlyCountsDistinctWireEvents() async throws {
        let home = try temporaryHome()
        let locations = AISourceLocations(home: home, environment: [:])
        let index = AIUsageIndex(locations: locations, directory: home.appendingPathComponent("cache"))
        let row = #"{"type":"usage.record","time":901000,"usage":{"inputOther":9,"output":4}}"#
        for root in locations.roots(.kimiCode) {
            let folder = root.appendingPathComponent("session/agents/main")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(row.utf8).write(to: folder.appendingPathComponent("wire.jsonl"))
            let unrelated = row.replacingOccurrences(of: "901000", with: "909000")
            try Data(unrelated.utf8).write(to: folder.appendingPathComponent("context.jsonl"))
        }
        let usage = try await index.refresh(.kimiCode)
        XCTAssertEqual(usage.fiveMinuteBuckets, [900_000: [.unknown: AIUsage(calls: 1, input: 9, output: 4)]])
    }

    func testZCodeRefreshSeesUncheckpointedUpdates() async throws {
        let home = try temporaryHome()
        let locations = AISourceLocations(home: home, environment: [:])
        let index = AIUsageIndex(locations: locations, directory: home.appendingPathComponent("cache"))
        let file = try XCTUnwrap(locations.roots(.zCode).first)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let setup = """
            PRAGMA journal_mode=WAL;
            PRAGMA wal_autocheckpoint=0;
            CREATE TABLE model_usage(id TEXT, started_at INTEGER, input_tokens INTEGER, output_tokens INTEGER);
            INSERT INTO model_usage VALUES ('one',901000,23,1);
            """
        XCTAssertEqual(sqlite3_exec(db, setup, nil, nil, nil), SQLITE_OK)
        let first = try await index.refresh(.zCode)
        XCTAssertEqual(first.fiveMinuteBuckets[900_000]?[.unknown]?.output, 1)
        XCTAssertEqual(sqlite3_exec(db, "UPDATE model_usage SET output_tokens=12", nil, nil, nil), SQLITE_OK)
        let second = try await index.refresh(.zCode)
        XCTAssertEqual(second.fiveMinuteBuckets[900_000]?[.unknown], AIUsage(calls: 1, input: 23, output: 12))
    }

    func testLegacyCacheKeepsTotalsAndBackfillsModelsForUnchangedFiles() async throws {
        let home = try temporaryHome()
        let locations = AISourceLocations(home: home, environment: [:])
        let root = try XCTUnwrap(locations.roots(.claude).first)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let row = #"{"type":"assistant","timestamp":901000,"message":{"id":"one","model":"claude-sample","usage":{"input_tokens":10,"output_tokens":7,"cache_read_input_tokens":28,"cache_creation_input_tokens":3}}}"#
        try Data(row.utf8).write(to: root.appendingPathComponent("session.jsonl"))
        let cache = home.appendingPathComponent("cache")
        let index = AIUsageIndex(locations: locations, directory: cache)
        let first = try await index.refresh(.claude)
        let usage = AIUsage(calls: 1, input: 10, output: 7, cacheRead: 28, cacheWrite: 3)
        XCTAssertEqual(first.fiveMinuteBuckets, [900_000: [.named("claude-sample"): usage]])

        // Recreate the previous on-disk format without touching the source or its stamp.
        typealias Fields = [String: Any]
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil).first)
        let decoded = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil)
        var plist = try XCTUnwrap(decoded as? Fields)
        let files = try XCTUnwrap(plist["files"] as? [String: Fields])
        plist["files"] = try files.mapValues { original in
            var entry = original
            entry.removeValue(forKey: "includesModelMetadata")
            let calls = try XCTUnwrap(entry["calls"] as? [Fields])
            entry["calls"] = calls.map { $0.filter { $0.key != "model" } }
            return entry
        }
        try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0).write(to: file)

        let migrating = AIUsageIndex(locations: locations, directory: cache)
        let legacy = await migrating.cached(.claude)
        XCTAssertEqual(legacy?.fiveMinuteBuckets, [900_000: [.unknown: usage]])
        let migrated = try await migrating.refresh(.claude)
        XCTAssertEqual(migrated.fiveMinuteBuckets, first.fiveMinuteBuckets)
        let restarted = AIUsageIndex(locations: locations, directory: cache)
        let restored = await restarted.cached(.claude)
        XCTAssertEqual(restored?.fiveMinuteBuckets, first.fiveMinuteBuckets)
        let unchanged = try await restarted.refresh(.claude)
        XCTAssertEqual(unchanged, restored)
    }

    func testIdenticalMirroredCallsPreferKnownModelWithoutDoubleCounting() async throws {
        let home = try temporaryHome()
        let locations = AISourceLocations(home: home, environment: [:])
        let root = try XCTUnwrap(locations.roots(.claude).first)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let row = #"{"type":"assistant","timestamp":901000,"message":{"id":"same","model":"claude-sample","usage":{"output_tokens":13}}}"#
        let copy = row.replacingOccurrences(of: #""model":"claude-sample","#, with: "")
        try Data(row.utf8).write(to: root.appendingPathComponent("original.jsonl"))
        try Data(copy.utf8).write(to: root.appendingPathComponent("copy.jsonl"))
        let index = AIUsageIndex(locations: locations, directory: home.appendingPathComponent("cache"))
        let result = try await index.refresh(.claude)
        XCTAssertEqual(result.fiveMinuteBuckets, [900_000: [.named("claude-sample"): AIUsage(calls: 1, output: 13)]])
    }

    func testReconciliationCachePrivacyAndRevocation() async throws {
        let home = try temporaryHome()
        let locations = AISourceLocations(home: home, environment: [:])
        let cache = home.appendingPathComponent("cache")
        let index = AIUsageIndex(locations: locations, directory: cache)
        let files = try locations.roots(.codex).map { root in
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            return root.appendingPathComponent("rollout-private-thread.jsonl")
        }
        let record = #"{"type":"token_usage_record","timestamp":"1970-01-01T00:15:01Z","payload":{"response_id":"private-id","usage":{"input_tokens":25,"cached_input_tokens":5,"output_tokens":7},"text":"private-body"}}"#
        for file in files { try Data(record.utf8).write(to: file) }
        let first = try await index.refresh(.codex)
        XCTAssertEqual(first.fiveMinuteBuckets, [900_000: [.unknown: AIUsage(calls: 1, input: 20, output: 7, cacheRead: 5)]])
        XCTAssertFalse(first.cacheFailure)
        let again = try await index.refresh(.codex)
        XCTAssertEqual(again, first)
        let restarted = AIUsageIndex(locations: locations, directory: cache)
        let restored = await restarted.cached(.codex)
        XCTAssertEqual(restored?.fiveMinuteBuckets, first.fiveMinuteBuckets)
        for file in try FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil) {
            let bytes = try Data(contentsOf: file)
            for secret in ["private-thread", "private-id", "private-body", home.path] {
                XCTAssertNil(bytes.range(of: Data(secret.utf8)))
            }
        }

        let revision = record.replacingOccurrences(of: "15:01", with: "30:01")
            .replacingOccurrences(of: #""output_tokens":7"#, with: #""output_tokens":79"#)
        try Data(revision.utf8).write(to: files[0], options: .atomic)
        let updated = try await restarted.refresh(.codex)
        XCTAssertEqual(updated.fiveMinuteBuckets, [1_800_000: [.unknown: AIUsage(calls: 1, input: 20, output: 79, cacheRead: 5)]])
        try FileManager.default.removeItem(at: files[0])
        let remaining = try await restarted.refresh(.codex)
        XCTAssertEqual(remaining.fiveMinuteBuckets, first.fiveMinuteBuckets)
        try await restarted.remove(.codex)
        let cleared = await restarted.cached(.codex)
        XCTAssertNil(cleared)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: cache.path), [])
        XCTAssertEqual(try Data(contentsOf: files[1]), Data(record.utf8))
    }
}
