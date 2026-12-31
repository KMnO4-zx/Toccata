import Foundation
import SQLite3
import XCTest
@testable import toccata_studio

final class AIZCodeReaderTests: XCTestCase {
    private let requests = """
        CREATE TABLE model_usage(
            id TEXT PRIMARY KEY, assistant_message_id TEXT, started_at INTEGER, completed_at INTEGER,
            input_tokens INTEGER, output_tokens INTEGER, cache_read_input_tokens INTEGER,
            cache_creation_input_tokens INTEGER, reasoning_tokens INTEGER, provider_total_tokens INTEGER,
            computed_total_tokens INTEGER
        );
        """
    private let messages = """
        CREATE TABLE message(id TEXT PRIMARY KEY, time_created INTEGER, data TEXT);
        """

    func testRequestRowsCoverMirroredMessagesAndIncludeHelperCalls() throws {
        let url = try database(requests + messages + """
            INSERT INTO model_usage VALUES
                ('a', 'copy', 100, 105, 100, 10, 60, 4, 2, 110, 110),
                ('helper', NULL, 110, NULL, 50, 5, 20, 0, 2, NULL, 57);
            CREATE TABLE turn_usage(input_tokens INTEGER, output_tokens INTEGER);
            INSERT INTO turn_usage VALUES (150, 15);
            INSERT INTO message VALUES
                ('old', 50, '{"role":"assistant","tokens":{"input":10,"output":2,"cache":{"read":4}}}'),
                ('copy', 103, '{"role":"assistant","tokens":{"input":100,"output":10}}');
            """)
        let bytes = try Data(contentsOf: url)
        XCTAssertEqual(try AIZCodeReader.database(url).sorted { $0.timeMs < $1.timeMs }, [
            AIUsageRecord(id: "message:old", timeMs: 50, input: 6, output: 2, cacheRead: 4),
            AIUsageRecord(id: "request:a", timeMs: 105, input: 36, output: 10, cacheRead: 60, cacheWrite: 4),
            AIUsageRecord(id: "request:helper", timeMs: 110, input: 30, output: 7, cacheRead: 20)
        ])
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    func testLegacyOnlyReadsAssistantCounters() throws {
        let url = try database(messages + """
            INSERT INTO message VALUES
                ('old', 12, '{"role":"assistant","time":{"completed":15},
                              "tokens":{"input":13,"output":2,"cache":{"read":6,"write":4}}}'),
                ('user', 12, '{"role":"user","tokens":{"input":2,"output":3}}'),
                ('broken', 12, '{'),
                ('partial', 12, '{"role":"assistant","tokens":{"input":13}}');
            """)
        XCTAssertEqual(try AIZCodeReader.database(url), [
            AIUsageRecord(id: "message:old", timeMs: 15, input: 3, output: 2, cacheRead: 6, cacheWrite: 4)
        ])
    }

    func testRequestModelsTakePriorityOverLinkedMessageModelsWithoutDoubleCounting() throws {
        let url = try database(requests + messages + """
            ALTER TABLE model_usage ADD COLUMN model_id TEXT;
            ALTER TABLE model_usage ADD COLUMN model TEXT;
            INSERT INTO model_usage(id,assistant_message_id,started_at,input_tokens,output_tokens,model_id,model) VALUES
                ('a','one',10,12,3,'actual','secondary'),
                ('b','two',20,12,4,'  ',NULL),
                ('c','broken',30,12,5,NULL,NULL),
                ('d',NULL,40,12,6,NULL,'plain');
            INSERT INTO message VALUES
                ('one',10,'{"role":"assistant","modelID":"alias","tokens":{"input":12,"output":3}}'),
                ('two',20,'{"role":"assistant","modelID":"linked","tokens":{"input":12,"output":4}}'),
                ('broken',30,'{'),
                ('legacy',50,'{"role":"assistant","model":{"id":"old"},"tokens":{"input":12,"output":7}}');
            """)
        let rows = try AIZCodeReader.database(url).sorted { $0.timeMs < $1.timeMs }
        XCTAssertEqual(rows.map(\.model), ["actual", "linked", nil, "plain", "old"])
        XCTAssertEqual(rows.map(\.output), [3, 4, 5, 6, 7])
    }

    func testUnlinkedRequestsKeepOnlyEarlierHistoryAcrossBatches() throws {
        let url = try database(messages + """
            CREATE TABLE model_usage(id TEXT PRIMARY KEY, started_at INTEGER, input_tokens INTEGER, output_tokens INTEGER);
            WITH RECURSIVE n(x) AS (VALUES(1) UNION ALL SELECT x+1 FROM n WHERE x < 513)
            INSERT INTO model_usage SELECT x, 100+x, 2, 1 FROM n;
            INSERT INTO message VALUES
                ('old', 50, '{"role":"assistant","tokens":{"input":1,"output":1}}'),
                ('new', 101, '{"role":"assistant","tokens":{"input":2,"output":1}}');
            """)
        let rows = try AIZCodeReader.database(url)
        XCTAssertEqual(rows.count, 514)
        XCTAssertEqual(rows.filter { $0.id.hasPrefix("message:") }.map(\.id), ["message:old"])
    }

    func testInvalidReadingsAndUnknownDatabase() throws {
        let url = try database(requests + """
            INSERT INTO model_usage VALUES
                ('idle', NULL, 12, 13, 0, 0, 0, 0, 0, NULL, 0),
                ('cache', NULL, 12, 14, 4, 3, 3, 2, 0, 7, 7),
                ('bad', NULL, 15, 16, 5, -2, 0, 0, 0, 3, 3),
                ('huge', NULL, 15, 16, 9223372036854775807, 2, 0, 0, 0, NULL, NULL);
            """)
        XCTAssertTrue(try AIZCodeReader.database(url).isEmpty)
        let unrelated = try database("CREATE TABLE turn_usage(id TEXT);")
        XCTAssertThrowsError(try AIZCodeReader.database(unrelated))
    }

    private func database(_ sql: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("db.sqlite")
        var handle: OpaquePointer?
        let status = sqlite3_open(url.path, &handle)
        defer { sqlite3_close(handle) }
        XCTAssertEqual(status, SQLITE_OK)
        let db = try XCTUnwrap(handle)
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        return url
    }
}
