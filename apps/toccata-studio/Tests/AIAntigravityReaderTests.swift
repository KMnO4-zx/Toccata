import Foundation
import SQLite3
import XCTest
@testable import toccata_studio

final class AIAntigravityReaderTests: XCTestCase {
    func testLiveWALCountsStepsOnceAndFollowsGenerationIndexZero() throws {
        let usage = number(2, 25) + number(3, 10) + number(4, 3) + number(5, 400)
            + number(9, 7) + number(10, 3) + text(11, "unique")
        let step = timestamp + field(9, usage) + field(20, text(4, "demo"))
        let generation = field(1, field(4, usage) + text(19, "gemini-example") + text(21, "label"))
        try withDatabase("""
            PRAGMA journal_mode=WAL;
            CREATE TABLE steps(idx INTEGER PRIMARY KEY, metadata BLOB);
            CREATE TABLE gen_metadata(idx INTEGER PRIMARY KEY, data BLOB);
            INSERT INTO gen_metadata VALUES (0, \(blob(generation)));
            INSERT INTO steps VALUES (1, \(blob(step))), (2, \(blob(step)));
            """) { url in
            let original = try Data(contentsOf: url)
            XCTAssertEqual(try AIAntigravityReader.database(url), [
                AIUsageRecord(id: "response:unique", timeMs: 1_800_000_000_123, input: 25, output: 10,
                              cacheRead: 400, cacheWrite: 3, model: "gemini-example")
            ])
            XCTAssertEqual(try Data(contentsOf: url), original)
        }
    }

    func testFallsBackToFirstValidAlternateModel() throws {
        let step = timestamp + field(9, number(2, 11))
        let first = field(1, text(19, " ") + text(21, "gemini-alternate") + text(22, "unused"))
        let second = field(1, text(21, "https://example.invalid") + text(22, "gemini-fallback"))
        try withDatabase("""
            CREATE TABLE steps(idx INTEGER PRIMARY KEY, metadata BLOB);
            CREATE TABLE gen_metadata(idx INTEGER PRIMARY KEY, data BLOB);
            INSERT INTO gen_metadata VALUES (1, \(blob(first))), (2, \(blob(second)));
            INSERT INTO steps VALUES (1, \(blob(step + field(20, number(3, 1))))),
                                     (2, \(blob(step + field(20, number(3, 2)))));
            """) { url in
            let records = try AIAntigravityReader.database(url).sorted { $0.id < $1.id }
            XCTAssertEqual(records.map(\.model), ["gemini-alternate", "gemini-fallback"])
        }
    }

    func testSkipsForkHistoryAndKeepsUsageWithoutAValidModelOrResponseID() throws {
        let usage = field(9, number(2, 10) + number(9, 4) + number(10, 5))
        let inherited = timestamp + usage + field(20, text(4, "parent"))
        let current = timestamp + usage + field(20, number(3, 17) + text(4, "demo"))
        let generation = field(1, text(19, "https://example.invalid"))
        try withDatabase("""
            CREATE TABLE steps(idx INTEGER PRIMARY KEY, metadata BLOB);
            CREATE TABLE gen_metadata(idx INTEGER PRIMARY KEY, data BLOB);
            INSERT INTO gen_metadata VALUES (17, \(blob(generation)));
            INSERT INTO steps VALUES (0, \(blob(inherited))), (4, \(blob(current)));
            """) { url in
            XCTAssertEqual(try AIAntigravityReader.database(url), [
                AIUsageRecord(id: "step:demo:4", timeMs: 1_800_000_000_123, input: 10, output: 9)
            ])
        }
    }

    func testInvalidCountsTimestampsAndWireDataDoNotDiscardOtherSteps() throws {
        let usage = field(9, number(2, 8))
        let invalid: [[UInt8]] = [
            timestamp, usage, timestamp + field(9, number(2, 0)),
            timestamp + field(9, number(2, UInt64.max)), timestamp + field(9, number(2, 1 << 32)),
            field(1, number(1, UInt64(Int64.max))) + usage,
            field(1, number(1, 200) + number(2, 1_000_000_000)) + usage,
            timestamp + [0x4a, 0xff, 0xff, 0x7f], timestamp + [0x4a, 0x02, 0x10, 0x80],
            timestamp + usage + [0x0d], timestamp + usage + [0x09]
        ]
        let rows = invalid.map { "(\(blob($0)))" }.joined(separator: ",")
        let valid = timestamp + [0x75, 1, 2, 3, 4] + usage
        try withDatabase("""
            CREATE TABLE steps(idx INTEGER PRIMARY KEY, metadata BLOB);
            INSERT INTO steps(metadata) VALUES \(rows);
            WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM n WHERE i < 129)
            INSERT INTO steps(metadata) SELECT \(blob(valid)) FROM n;
            """) { url in
            let records = try AIAntigravityReader.database(url)
            XCTAssertEqual(records.count, 129)
            XCTAssertTrue(records.allSatisfy { $0.input == 8 && $0.model == nil })
        }
    }

    func testMissingStepTableIsNotAnEmptySuccessfulRead() throws {
        try withDatabase("CREATE TABLE unrelated(idx INTEGER);") { url in
            XCTAssertThrowsError(try AIAntigravityReader.database(url))
        }
    }

    private var timestamp: [UInt8] { field(1, number(1, 1_800_000_000) + number(2, 123_456_789)) }

    private func varint(_ value: UInt64) -> [UInt8] {
        var value = value
        var bytes: [UInt8] = []
        while value >= 128 {
            bytes.append(UInt8(value & 127) | 128)
            value >>= 7
        }
        return bytes + [UInt8(value)]
    }

    private func number(_ tag: UInt64, _ value: UInt64) -> [UInt8] {
        varint(tag << 3) + varint(value)
    }

    private func text(_ tag: UInt64, _ value: String) -> [UInt8] { field(tag, Array(value.utf8)) }

    private func field(_ tag: UInt64, _ value: [UInt8]) -> [UInt8] {
        varint(tag << 3 | 2) + varint(UInt64(value.count)) + value
    }

    private func blob(_ bytes: [UInt8]) -> String {
        "X'" + bytes.map { String(format: "%02x", $0) }.joined() + "'"
    }

    private func withDatabase(_ sql: String, _ test: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("demo.db")
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        XCTAssertEqual(sqlite3_open(url.path, &handle), SQLITE_OK)
        let db = try XCTUnwrap(handle)
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        try test(url)
    }
}
