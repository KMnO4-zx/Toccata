import Foundation
import SQLite3

/// ZCode has per-request telemetry as well as a projection of assistant messages.
/// Aggregate turn_usage rows and tool calls are never added to either source.
enum AIZCodeReader {
    enum ReadError: Error { case unsupportedDatabase }

    static func database(_ url: URL) throws -> [AIUsageRecord] {
        try Task.checkCancellation()
        let db = try Database(url: url)
        return try db.readSnapshot {
            let columns = Set(try db.query("PRAGMA table_info(model_usage)") { columnText($0, 1) })
            let messages = Set(try db.query("PRAGMA table_info(message)") { columnText($0, 1) })
            let hasMessages = messages.isSuperset(of: ["id", "time_created", "data"])
            guard !columns.isEmpty || hasMessages else { throw ReadError.unsupportedDatabase }

            var records = [AIUsageRecord]()
            var covered = Set<String>()
            var firstRequest = Int64.max
            if !columns.isEmpty {
                func field(_ name: String) -> String { columns.contains(name) ? name : "NULL" }
                // A linked assistant message can supply a missing model, but its
                // token counters remain excluded by the coverage check below.
                let linkedModel = hasMessages && columns.contains("assistant_message_id") ? """
                    (SELECT CASE WHEN json_valid(data) THEN \(AIMessageModel.jsonSQL) END
                     FROM message WHERE id = model_usage.assistant_message_id LIMIT 1)
                    """ : "NULL"
                let model = AIMessageModel.sql(columns: columns, fallback: linkedModel)
                let sql = """
                    SELECT rowid, id, started_at, \(field("completed_at")), input_tokens, output_tokens,
                           \(field("cache_read_input_tokens")), \(field("cache_creation_input_tokens")),
                           \(field("reasoning_tokens")), COALESCE(NULLIF(\(field("provider_total_tokens")), 0),
                           \(field("computed_total_tokens"))), \(model), \(field("assistant_message_id"))
                    FROM model_usage WHERE rowid > ? ORDER BY rowid LIMIT 512
                    """
                try scan(db, sql) { row in
                    guard let record = record(row, prefix: "request:") else { return }
                    records.append(record)
                    let message = columnText(row, 11)
                    if !message.isEmpty { covered.insert(message) }
                    firstRequest = min(firstRequest, columnInt64(row, 2))
                }
            }
            if hasMessages {
                // Retain pre-migration history. Older schemas without a message
                // link can only be joined safely before the first request.
                let sql = """
                    SELECT rowid, id, time_created, json_extract(data,'$.time.completed'),
                           json_extract(data,'$.tokens.input'), json_extract(data,'$.tokens.output'),
                           json_extract(data,'$.tokens.cache.read'), json_extract(data,'$.tokens.cache.write'),
                           json_extract(data,'$.tokens.reasoning'), json_extract(data,'$.tokens.total'),
                           \(AIMessageModel.jsonSQL)
                    FROM message WHERE rowid > ? AND json_valid(data) AND json_extract(data,'$.role') = 'assistant'
                    ORDER BY rowid LIMIT 512
                    """
                let linked = columns.contains("assistant_message_id")
                try scan(db, sql) { row in
                    guard linked || columnInt64(row, 2) < firstRequest,
                          !covered.contains(columnText(row, 1)),
                          let record = record(row, prefix: "message:") else { return }
                    records.append(record)
                }
            }
            return records
        }
    }

    private static func scan(_ db: Database, _ sql: String, consume: (OpaquePointer) -> Void) throws {
        var cursor = Int64.min
        while true {
            try Task.checkCancellation()
            let batch = try db.query(sql, params: [cursor]) { row -> Int64 in
                consume(row)
                return columnInt64(row, 0)
            }
            guard batch.count == 512, let last = batch.last else { return }
            cursor = last
        }
    }

    private static func record(_ row: OpaquePointer, prefix: String) -> AIUsageRecord? {
        let id = columnText(row, 1)
        let completed = columnInt64(row, 3)
        let time = completed > 0 ? completed : columnInt64(row, 2)
        let input = columnInt(row, 4), output = columnInt(row, 5)
        let read = columnInt(row, 6), write = columnInt(row, 7)
        let reasoning = columnInt(row, 8), total = columnInt(row, 9)
        guard !id.isEmpty, time > 0, sqlite3_column_type(row, 4) == SQLITE_INTEGER,
              sqlite3_column_type(row, 5) == SQLITE_INTEGER,
              [input, output, read, write, reasoning].allSatisfy({ (0...Int(Int32.max)).contains($0) }),
              input >= read + write else { return nil }
        // In ZCode the prompt includes both cache counters. Reasoning is already
        // in output unless the reported total accounts for it separately.
        let generated = total == input + output + reasoning ? output + reasoning : output
        guard input + generated > 0 else { return nil }
        let model = sqlite3_column_type(row, 10) == SQLITE_TEXT ? columnText(row, 10) : nil
        return AIUsageRecord(id: prefix + id, timeMs: time, input: input - read - write,
                             output: generated, cacheRead: read, cacheWrite: write, model: model)
    }
}
