import Foundation
import SQLite3
import XCTest
@testable import toccata_studio

final class AIOpenCodeReaderTests: XCTestCase {
    private let legacy = """
        CREATE TABLE message(id TEXT PRIMARY KEY, time_created INTEGER, data TEXT);
        """

    private let modern = """
        CREATE TABLE session_v2(id TEXT PRIMARY KEY, fork_session_id TEXT, time_created INTEGER);
        CREATE TABLE session_message(id TEXT PRIMARY KEY, session_id TEXT, type TEXT,
                                     time_created INTEGER, data TEXT);
        """

    func testReadsOnlyAssistantStepsAndNormalizesDisjointCounters() throws {
        let url = try temporaryFile()
        try createDatabase(url, sql: legacy + """
            INSERT INTO message VALUES
            ('a',100,'{"role":"assistant","providerID":"gateway","time":{"completed":123},
                       "tokens":{"input":50,"output":20,"reasoning":3,"cache":{"read":40,"write":4},"total":117}}'),
            ('user',102,'{"role":"user","tokens":{"input":-1,"output":20}}'),
            ('prompt',103,'{"role":"user","tokens":{"input":12,"output":1}}'),
            ('invalid',104,'{'),
            ('err',105,'{"role":"assistant","tokens":{"input":0,"output":0}}'),
            ('negative',106,'{"role":"assistant","tokens":{"input":-1,"output":3}}'),
            ('overflow',107,'{"role":"assistant","tokens":{"input":1,"output":9223372036854775807,"reasoning":2}}');
            """)
        let before = try Data(contentsOf: url)
        XCTAssertEqual(try AIOpenCodeReader.database(url), [
            AIUsageRecord(id: "a", timeMs: 123, input: 50, output: 23, cacheRead: 40, cacheWrite: 4)
        ])
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    func testMigratedRowsCountOnceAndForksExcludeInheritedHistory() throws {
        let url = try temporaryFile()
        try createDatabase(url, sql: legacy + modern + """
            INSERT INTO message VALUES
            ('original',100,'{"role":"assistant","tokens":{"input":7,"output":1}}'),
            ('legacy',98,'{"role":"assistant","tokens":{"input":6,"output":2}}');
            INSERT INTO session_v2 VALUES ('main',NULL,90),('fork','main',110);
            INSERT INTO session_message VALUES
            ('original','main','assistant',100,'{"tokens":{"input":7,"output":2}}'),
            ('copy','fork','assistant',100,'{"tokens":{"input":7,"output":2}}'),
            ('user','fork','user',110,'{"tokens":{"input":1,"output":3}}'),
            ('new','fork','assistant',110,'{"tokens":{"input":2,"output":1,"reasoning":2}}');
            """)
        XCTAssertEqual(try AIOpenCodeReader.database(url).sorted { $0.timeMs < $1.timeMs }, [
            AIUsageRecord(id: "legacy", timeMs: 98, input: 6, output: 2),
            AIUsageRecord(id: "original", timeMs: 100, input: 7, output: 2),
            AIUsageRecord(id: "new", timeMs: 110, input: 2, output: 3)
        ])
    }

    func testModelMetadataAcrossSchemasDoesNotChangeDeduplication() throws {
        let url = try temporaryFile()
        try createDatabase(url, sql: legacy + modern + """
            ALTER TABLE session_message ADD COLUMN model_id TEXT;
            INSERT INTO message VALUES
            ('a',100,'{"role":"assistant","modelID":"legacy","tokens":{"input":7,"output":1}}'),
            ('b',101,'{"role":"assistant","model":{"id":"nested"},"tokens":{"input":2,"output":3}}');
            INSERT INTO session_message VALUES
            ('a','main','assistant',100,'{"tokens":{"input":7,"output":2}}',NULL),
            ('c','main','assistant',102,'{"model":"fallback","tokens":{"input":4,"output":1}}','column-model'),
            ('d','main','assistant',103,'{"model":{"providerID":"gateway"},"tokens":{"input":5,"output":5}}',NULL),
            ('e','main','assistant',104,'{"model":{"modelID":"nested-model"},"tokens":{"input":6,"output":7}}',NULL);
            """)
        let rows = try AIOpenCodeReader.database(url).sorted { $0.timeMs < $1.timeMs }
        XCTAssertEqual(rows.map(\.model), ["legacy", "nested", "column-model", nil, "nested-model"])
        XCTAssertEqual(rows.map(\.output), [2, 3, 1, 5, 7])
    }

    func testReadsBeyondOneBatchAndSeesUpdates() throws {
        let url = try temporaryFile()
        try createDatabase(url, sql: modern + """
            INSERT INTO session_v2 VALUES ('main',NULL,1);
            WITH RECURSIVE n(x) AS (VALUES(1) UNION ALL SELECT x+1 FROM n WHERE x < 513)
            INSERT INTO session_message
            SELECT x,'main','assistant',x,'{"tokens":{"input":1,"output":1}}' FROM n;
            """)
        XCTAssertEqual(try AIOpenCodeReader.database(url).count, 513)
        try createDatabase(url, sql: """
            UPDATE session_message SET data = '{"tokens":{"input":1,"output":8}}' WHERE id = '513';
            """)
        let rows = try AIOpenCodeReader.database(url)
        XCTAssertEqual(rows.count, 513)
        XCTAssertEqual(rows.first { $0.id == "513" }?.output, 8)
    }

    func testMissingAndUnknownDatabasesDoNotMasqueradeAsEmptyUsage() throws {
        let url = try temporaryFile()
        XCTAssertThrowsError(try AIOpenCodeReader.database(url))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        try createDatabase(url, sql: "CREATE TABLE unrelated(id TEXT);")
        XCTAssertThrowsError(try AIOpenCodeReader.database(url))
    }

    func testLegacyMessageJSON() throws {
        let url = try temporaryFile()
        let json = """
            {"id":"step","role":"assistant","time":{"created":1234},
             "tokens":{"input":5,"output":1,"reasoning":7,"cache":{"read":2,"write":1}}}
            """
        try Data(json.utf8).write(to: url)
        XCTAssertEqual(try AIOpenCodeReader.message(url), [
            AIUsageRecord(id: "step", timeMs: 1234, input: 5, output: 8, cacheRead: 2, cacheWrite: 1)
        ])
        try Data(json.replacingOccurrences(of: "assistant", with: "user").utf8).write(to: url)
        XCTAssertEqual(try AIOpenCodeReader.message(url), [])
    }

    func testLegacyModelCanBeStringOrObjectWithoutLosingUnknownShapes() throws {
        let url = try temporaryFile()
        let cases: [(String, String?)] = [
            (#""modelID":"direct""#, "direct"),
            (#""model":"plain""#, "plain"),
            (#""model":{"id":"nested"}"#, "nested"),
            (#""modelID":false,"model":{"providerID":"gateway"}"#, nil)
        ]
        for (field, expected) in cases {
            let json = """
                {"id":"a","role":"assistant",\(field),"time":{"created":10},"tokens":{"input":4,"output":6}}
                """
            try Data(json.utf8).write(to: url)
            XCTAssertEqual(try AIOpenCodeReader.message(url), [
                AIUsageRecord(id: "a", timeMs: 10, input: 4, output: 6, model: expected)
            ])
        }
    }

    private func temporaryFile() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("fixture")
    }

    private func createDatabase(_ url: URL, sql: String) throws {
        var handle: OpaquePointer?
        let result = sqlite3_open(url.path, &handle)
        defer { sqlite3_close(handle) }
        XCTAssertEqual(result, SQLITE_OK)
        let opened = try XCTUnwrap(handle)
        XCTAssertEqual(sqlite3_exec(opened, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(opened)))
    }
}
