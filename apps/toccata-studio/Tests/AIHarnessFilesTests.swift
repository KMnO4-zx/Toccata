import Foundation
import libzstd
import SQLite3
import XCTest
@testable import toccata_studio

final class AIHarnessFilesTests: XCTestCase {
    private func home() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    private func frame(_ text: String) throws -> Data {
        let source = Data(text.utf8)
        var data = Data(count: ZSTD_compressBound(source.count))
        let size = data.withUnsafeMutableBytes { dst in
            source.withUnsafeBytes { src in
                ZSTD_compress(dst.baseAddress, dst.count, src.baseAddress, src.count, 1)
            }
        }
        guard ZSTD_isError(size) == 0 else { throw CocoaError(.fileWriteUnknown) }
        return data.prefix(size)
    }

    func testDeepSeekChoosesNewestFormatAndStreamsAcrossFrames() async throws {
        let root = try home()
        let folder = root.appendingPathComponent(".dsh/sessions/work/session-x")
        let file = folder.appendingPathComponent("session.v10.jsonl.zstd")
        let header = #"{"type":"session","id":"sample"}"#
        let line = #"{"type":"assistant/message","time":901000,"data":{"turn":1,"step":1,"message":{"id":"one","source":{"model":"alias","replayState":{"response":{"responseModel":"served"}}}},"usage":{"inputTokens":7,"outputTokens":11}}}"#
        let other = line.replacingOccurrences(of: "one", with: "two")
        let prefix = #"{"type":"tool","text":""# + String(repeating: "x", count: 600_000) + #""}"#
        let frames = try frame(header + "\n" + prefix + "\n" + line.prefix(15)) + frame(String(line.dropFirst(15)))
        try write(frames, to: file)
        for name in ["session.jsonl", "session.v9.jsonl", "session.v11.backup.jsonl", "other.jsonl"] {
            try write(Data(other.utf8), to: folder.appendingPathComponent(name))
        }
        let index = AIUsageIndex(locations: AISourceLocations(home: root, environment: [:]),
                                 directory: root.appendingPathComponent("cache"))
        let first = try await index.refresh(.deepSeek)
        XCTAssertFalse(first.unavailable)
        XCTAssertEqual(first.fiveMinuteBuckets, [900_000: [.named("served"): AIUsage(calls: 1, input: 7, output: 11)]])

        let extra = try frame("\n" + other.replacingOccurrences(of: #""step":1"#, with: #""step":2"#))
        try write(frames + extra.dropLast(), to: file)
        let partial = try await index.refresh(.deepSeek)
        XCTAssertTrue(partial.unavailable)
        XCTAssertEqual(partial.fiveMinuteBuckets, first.fiveMinuteBuckets)
        try write(frames + extra, to: file)
        let complete = try await index.refresh(.deepSeek)
        XCTAssertFalse(complete.unavailable)
        XCTAssertEqual(complete.fiveMinuteBuckets, [900_000: [.named("served"): AIUsage(calls: 2, input: 14, output: 22)]])
    }

    func testDeepSeekDesktopSettingsAndEnvironmentPriority() throws {
        let root = try home()
        let support = root.appendingPathComponent("Library/Application Support")
        let locations = AISourceLocations(home: root, environment: ["DSH_DESKTOP_NEXT_HOME": "~/fallback"])
        XCTAssertEqual(locations.deepSeekHome.path, root.path + "/fallback")
        let setting = support.appendingPathComponent("DSH Desktop/data-directory/state.json")
        try write(Data(#"{"version":1,"activeHome":"/custom"}"#.utf8), to: setting)
        XCTAssertEqual(locations.deepSeekHome.path, "/custom")
        let next = support.appendingPathComponent("DSH NEXT/home/desktop-next-location.json")
        try write(Data(#"{"home":"/next"}"#.utf8), to: next)
        XCTAssertEqual(locations.deepSeekHome.path, "/next")
        let override = AISourceLocations(home: root, environment: ["DSH_HOME": "~/override"])
        XCTAssertEqual(override.deepSeekHome.path, root.path + "/override")
    }

    func testAntigravityDesktopPrefersDatabasesAndDeduplicatesSharedResponses() async throws {
        let root = try home()
        let store = root.appendingPathComponent(".gemini/antigravity")
        let conversations = store.appendingPathComponent("conversations")
        try write(Data(), to: conversations.appendingPathComponent("archive.pb"))
        let locations = AISourceLocations(home: root, environment: [:])
        XCTAssertFalse(locations.detected().contains(.antigravity))
        // Both databases reference the same response ID. The mirrored transcript
        // also has counters but cannot identify this cross-conversation duplicate.
        let line = #"{"source":"MODEL","step_index":1,"created_at":"1970-01-01T00:15:01Z","input_tokens":9,"output_tokens":2}"#
        try write(Data(line.utf8), to: store.appendingPathComponent("brain/a/.system_generated/logs/transcript.jsonl"))
        for file in ["a.db", "b.db"] {
            var handle: OpaquePointer?
            XCTAssertEqual(sqlite3_open(conversations.appendingPathComponent(file).path, &handle), SQLITE_OK)
            defer { sqlite3_close(handle) }
            let setup = """
                CREATE TABLE steps(idx INTEGER PRIMARY KEY, metadata BLOB);
                INSERT INTO steps VALUES(1, X'0a030885074a0c100718085a06736861726564');
                """
            XCTAssertEqual(sqlite3_exec(handle, setup, nil, nil, nil), SQLITE_OK)
        }
        let index = AIUsageIndex(locations: locations, directory: root.appendingPathComponent("cache"))
        let summary = try await index.refresh(.antigravity)
        XCTAssertFalse(summary.unavailable)
        XCTAssertEqual(summary.fiveMinuteBuckets, [900_000: [.unknown: AIUsage(calls: 1, input: 7, output: 8)]])
    }

    func testAntigravityCLIUsesLastModelStepOnceAndTracksBothFiles() async throws {
        let root = try home()
        let cli = root.appendingPathComponent(".gemini/antigravity-cli")
        let folder = cli.appendingPathComponent("brain/conversation/.system_generated/logs")
        let log = folder.appendingPathComponent("transcript_full.jsonl")
        let line = #"{"step_index":1,"created_at":"1970-01-01T00:15:01Z","source":"MODEL","model":"requested","input_tokens":10,"cache_read_tokens":20,"output_tokens":2}"#
        let other = line.replacingOccurrences(of: #""step_index":1"#, with: #""step_index":2"#)
        let updated = line.replacingOccurrences(of: #""output_tokens":2"#, with: #""output_tokens":5"#)
        let user = other.replacingOccurrences(of: "MODEL", with: "USER")
        let rows = [line, updated, user, #"{"source":"MODEL","step_index":3}"#].joined(separator: "\n")
        try write(Data(rows.utf8), to: log)
        try write(Data(other.utf8), to: folder.appendingPathComponent("transcript.jsonl"))
        try write(Data(other.utf8), to: folder.appendingPathComponent("chunks/transcript_full/00000000.jsonl"))
        let locations = AISourceLocations(home: root, environment: [:])
        XCTAssertEqual(locations.detected(), [.antigravity])
        let index = AIUsageIndex(locations: locations, directory: root.appendingPathComponent("cache"))
        let initial = try await index.refresh(.antigravity)
        let usage = AIUsage(calls: 1, input: 10, output: 5, cacheRead: 20)
        XCTAssertEqual(initial.fiveMinuteBuckets, [900_000: [.named("requested"): usage]])

        // A step with generation metadata but no counts can still identify the served model.
        let db = cli.appendingPathComponent("conversations/conversation.db")
        try FileManager.default.createDirectory(at: db.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(db.path, &handle), SQLITE_OK)
        defer { sqlite3_close(handle) }
        let setup = """
            PRAGMA journal_mode=WAL;
            PRAGMA wal_autocheckpoint=0;
            CREATE TABLE steps(idx INTEGER PRIMARY KEY, metadata BLOB);
            CREATE TABLE gen_metadata(idx INTEGER PRIMARY KEY, data BLOB);
            INSERT INTO gen_metadata VALUES(0, X'0a099a0106736572766564');
            INSERT INTO steps VALUES(1, X'a20100');
            """
        XCTAssertEqual(sqlite3_exec(handle, setup, nil, nil, nil), SQLITE_OK)
        let named = try await index.refresh(.antigravity)
        XCTAssertEqual(named.fiveMinuteBuckets, [900_000: [.named("served"): usage]])
        try write(Data((rows + "\n" + other).utf8), to: log)
        let added = try await index.refresh(.antigravity)
        XCTAssertEqual(added.fiveMinuteBuckets[900_000]?[.named("requested")]?.totalTokens, 32)
        let finish = "UPDATE steps SET metadata=X'0a030885074a0410071808a20100' WHERE idx=1"
        XCTAssertEqual(sqlite3_exec(handle, finish, nil, nil, nil), SQLITE_OK)
        let complete = try await index.refresh(.antigravity)
        XCTAssertEqual(complete.fiveMinuteBuckets[900_000]?[.named("served")], AIUsage(calls: 1, input: 7, output: 8))
        XCTAssertEqual(complete.fiveMinuteBuckets[900_000]?[.named("requested")]?.totalTokens, 32)
    }
}
