import Foundation
import SQLite3

/// OpenCode and ZCode both store assistant metadata in a message's data column.
/// Only project text identifiers. An unrecognized model object must not invalidate usage.
enum AIMessageModel {
    static let jsonSQL: String = {
        let paths = ["modelID", "modelId", "model_id", "model.modelID", "model.id", "model"]
        let fields = paths.map { path in
            "CASE WHEN json_type(data, '$.\(path)') = 'text' THEN NULLIF(trim(json_extract(data, '$.\(path)')), '') END"
        }
        return "COALESCE(" + fields.joined(separator: ", ") + ")"
    }()

    static func sql(columns: Set<String>, fallback: String) -> String {
        let names = ["response_model", "model_id", "model", "model_name"].filter(columns.contains)
        guard !names.isEmpty else { return fallback }
        let fields = names.map { "CASE WHEN typeof(\($0)) = 'text' THEN NULLIF(trim(\($0)), '') END" }
        return "COALESCE(" + (fields + [fallback]).joined(separator: ", ") + ")"
    }
}

/// OpenCode writes one assistant message per step and updates it in place.
/// Session totals and step-finish parts describe the same work.
enum AIOpenCodeReader {
    enum ReadError: Error { case unsupportedDatabase }

    static func database(_ url: URL) throws -> [AIUsageRecord] {
        try Task.checkCancellation()
        let db = try Database(url: url) // SQLITE_OPEN_READONLY, including live WAL changes
        return try db.readSnapshot {
            let tables = Set(try db.query("""
                SELECT name FROM sqlite_master
                WHERE type = 'table' AND name IN ('message', 'session_message', 'session_v2')
                """) { columnText($0, 0) })
            guard tables.contains("message") || tables.contains("session_message") else {
                throw ReadError.unsupportedDatabase
            }
            var records: [String: AIUsageRecord] = [:]
            // A migration may leave both projections on disk. A v2 copy wins by ID.
            for table in ["message", "session_message"] where tables.contains(table) {
                let modern = table == "session_message"
                let role = modern ? "m.type" : "json_extract(m.data, '$.role')"
                var skipForkHistory = ""
                if modern && tables.contains("session_v2") {
                    let columns = try db.query("PRAGMA table_info(session_v2)") { columnText($0, 1) }
                    if columns.contains("fork_session_id") {
                        // A fork copies its parent's earlier messages with new IDs.
                        skipForkHistory = """
                            AND NOT EXISTS (SELECT 1 FROM session_v2 AS s WHERE s.id = m.session_id
                                AND s.fork_session_id IS NOT NULL AND m.time_created < s.time_created)
                            """
                    }
                }
                let columns = Set(try db.query("PRAGMA table_info(\(table))") { columnText($0, 1) })
                let model = AIMessageModel.sql(columns: columns, fallback: AIMessageModel.jsonSQL)
                // Project only usage, timestamp, model and identity into Swift. Batch by
                // rowid so a cancelled import releases its snapshot promptly.
                let sql = """
                    SELECT m.rowid, m.id, m.time_created, json_extract(m.data, '$.time.completed'),
                           json_extract(m.data, '$.tokens'), \(model)
                    FROM \(table) AS m
                    WHERE m.rowid > ? AND json_valid(m.data) AND \(role) = 'assistant'
                    \(skipForkHistory)
                    ORDER BY m.rowid LIMIT 512
                    """
                let decoder = JSONDecoder()
                var cursor = Int64.min
                while true {
                    try Task.checkCancellation()
                    let batch = try db.query(sql, params: [cursor]) { row -> Int64 in
                        let completed = columnInt64(row, 3)
                        let time = completed > 0 ? completed : columnInt64(row, 2)
                        let id = columnText(row, 1)
                        let name = sqlite3_column_type(row, 5) == SQLITE_TEXT ? columnText(row, 5) : records[id]?.model
                        if let bytes = sqlite3_column_blob(row, 4),
                           let tokens = try? decoder.decode(Tokens.self, from: Data(
                               bytes: bytes, count: Int(sqlite3_column_bytes(row, 4))
                           )), let record = tokens.record(id: id, time: time, model: name) {
                            records[record.id] = record
                        }
                        return columnInt64(row, 0)
                    }
                    guard batch.count == 512, let last = batch.last else { break }
                    cursor = last
                }
            }
            return Array(records.values)
        }
    }

    /// Older installs keep a JSON file per message in storage/message/<session>/.
    static func message(_ url: URL) throws -> [AIUsageRecord] {
        try Task.checkCancellation()
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard let message = try? JSONDecoder().decode(Message.self, from: data),
              message.role == "assistant",
              let time = message.time.completed ?? message.time.created,
              let record = message.tokens.record(id: message.id, time: time, model: message.model) else { return [] }
        return [record]
    }

    private struct Message: Decodable {
        struct Time: Decodable {
            let created: Int64?
            let completed: Int64?
        }
        let id: String
        let role: String
        let time: Time
        let tokens: Tokens
        let model: String?

        private enum Key: String, CodingKey { case id, role, time, tokens, modelID, modelId, model_id, model }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            id = try values.decode(String.self, forKey: .id)
            role = try values.decode(String.self, forKey: .role)
            time = try values.decode(Time.self, forKey: .time)
            tokens = try values.decode(Tokens.self, forKey: .tokens)
            let nested = try? values.nestedContainer(keyedBy: Key.self, forKey: .model)
            let names = [Key.modelID, .modelId, .model_id, .model].compactMap { try? values.decode(String.self, forKey: $0) }
            model = names.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                ?? (try? nested?.decode(String.self, forKey: .modelID))
                ?? (try? nested?.decode(String.self, forKey: .id))
        }
    }

    private struct Tokens: Decodable {
        struct Cache: Decodable {
            let read: Int?
            let write: Int?
        }
        let input: Int
        let output: Int
        let reasoning: Int?
        let cache: Cache?

        func record(id: String, time: Int64, model: String?) -> AIUsageRecord? {
            let thought = reasoning ?? 0, read = cache?.read ?? 0, write = cache?.write ?? 0
            let counters = [input, output, thought, read, write]
            guard !id.isEmpty, time > 0,
                  counters.allSatisfy({ (0...Int(Int32.max)).contains($0) }),
                  counters.contains(where: { $0 > 0 }) else { return nil }
            // OpenCode reports disjoint counters. "total" already includes them all.
            return AIUsageRecord(id: id, timeMs: time, input: input, output: output + thought,
                                 cacheRead: read, cacheWrite: write, model: model)
        }
    }
}
