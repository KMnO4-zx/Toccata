import XCTest
@testable import toccata_studio

final class AICodexReaderTests: XCTestCase {
    private func read(_ events: [String]) throws -> [AIUsageRecord] {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(events.joined(separator: "\n").utf8).write(to: file)
        return try AICodexReader.read(file)
    }

    private func row(_ second: Int, _ type: String, _ payload: String) -> String {
        let stamp = String(format: "2026-01-01T00:00:%02d.123Z", second)
        return #"{"timestamp":"\#(stamp)","type":"\#(type)","payload":\#(payload)}"#
    }

    private func usage(_ input: Int, _ output: Int, read: Int = 0, write: Int = 0) -> String {
        #"{"input_tokens":\#(input),"output_tokens":\#(output),"cached_input_tokens":\#(read),"cache_write_input_tokens":\#(write),"reasoning_output_tokens":1}"#
    }

    private func response(_ second: Int, _ id: String, _ tokens: String) -> String {
        row(second, "token_usage_record", #"{"response_id":"\#(id)","usage":\#(tokens)}"#)
    }

    private func checkpoint(_ second: Int, _ total: String, last: String? = nil) -> String {
        let item = last ?? "null"
        return row(second, "event_msg", #"{"type":"token_count","info":{"total_token_usage":\#(total),"last_token_usage":\#(item)}}"#)
    }

    func testModelFollowsTurnsAndReroutingWithoutGuessingFromProvidersOrMessages() throws {
        let records = try read([
            row(1, "session_meta", #"{"model_provider":"openai"}"#),
            response(2, "unknown", usage(1, 1)),
            row(3, "turn_context", #"{"model":"gpt-a"}"#),
            checkpoint(4, usage(2, 2)),
            row(5, "event_msg", #"{"type":"model_reroute","from_model":"gpt-a","to_model":"gpt-b"}"#),
            response(6, "r", usage(3, 3)),
            row(7, "turn_context", #"{"model":"gpt-c"}"#),
            row(8, "token_usage_record", #"{"response_id":"s","model":"actual","usage":\#(usage(4, 4))}"#),
            row(9, "response_item", #"{"type":"message","model":"ignored"}"#),
            response(10, "t", usage(5, 5)),
            response(11, "r", usage(3, 3)),
            row(12, "turn_context", #"{"model":null}"#),
            row(13, "token_usage_record", #"{"response_id":"u","model":{},"usage":\#(usage(6, 6))}"#)
        ])
        XCTAssertEqual(records.map(\.model), [nil, "gpt-a", "gpt-b", "actual", "gpt-c", nil])
        XCTAssertEqual(records.map(\.input), [1, 2, 3, 4, 5, 6])
    }

    func testExplicitModelSurvivesPairingAndCompaction() throws {
        let t = usage(19, 4, read: 3)
        let context = row(1, "turn_context", #"{"model":"requested"}"#)
        let checkpoint = row(2, "event_msg", #"{"type":"token_count","info":{"model":"reported","last_token_usage":\#(t)}}"#)
        let legacy = response(3, "r", t)
        let explicit = row(3, "token_usage_record", #"{"response_id":"r","model_slug":"actual","usage":\#(t)}"#)
        for pair in [[checkpoint, legacy], [legacy, checkpoint]] {
            XCTAssertEqual(try read([context] + pair).map(\.model), ["reported"])
        }
        for pair in [[checkpoint, explicit], [explicit, checkpoint]] {
            XCTAssertEqual(try read([context] + pair).map(\.model), ["actual"])
        }
        let compact = row(4, "compacted", #"{"compaction_response_id":"c","latest_token_usage_record":{"response_id":"c","model":"compact","usage":\#(t)}}"#)
        XCTAssertEqual(try read([context, compact]).map(\.model), ["compact"])
    }

    func testPairsLegacyAndNewEventsWithoutAddingCacheOrReasoningTwice() throws {
        let t = usage(50, 6, read: 35, write: 10)
        let records = try read([
            response(1, "r1", t),
            checkpoint(2, t, last: t),
            checkpoint(3, t, last: t),
            response(4, "r2", t),
            checkpoint(5, usage(100, 12, read: 70, write: 20), last: t),
            response(6, "r1", t), checkpoint(2, t, last: t)
        ])
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(Set(records.map(\.id)).count, 2)
        XCTAssertEqual(records.first?.timeMs, 1_767_225_601_123)
        XCTAssertEqual(records.map(\.input), [5, 5])
        XCTAssertEqual(records.map(\.output), [6, 6])
        XCTAssertEqual(records.map(\.cacheRead), [35, 35])
        XCTAssertEqual(records.map(\.cacheWrite), [10, 10])
    }

    func testLegacyDeltasDuplicatesAndCounterRestart() throws {
        let a = usage(50, 6, read: 35)
        let b = usage(65, 11, read: 40, write: 3)
        let records = try read([
            checkpoint(1, a), checkpoint(2, a),
            checkpoint(3, b), checkpoint(4, b),
            checkpoint(5, usage(8, 2)),
            checkpoint(6, usage(300, 50), last: usage(9, 3))
        ])
        XCTAssertEqual(records.map(\.input), [15, 7, 8, 9])
        XCTAssertEqual(records.map(\.output), [6, 5, 2, 3])
        XCTAssertEqual(records.map(\.cacheRead), [35, 5, 0, 0])
        XCTAssertEqual(records.map(\.cacheWrite), [0, 3, 0, 0])
    }

    func testLateResponseReplacesProvisionalIdentityAndMatchesAcrossFiles() throws {
        let tokens = usage(19, 4)
        let new = response(2, "r", tokens)
        let records = try read([checkpoint(1, tokens, last: tokens), new])
        XCTAssertEqual(records, try read([new]))
    }

    func testDistantEqualSizedRequestsRemainDistinctInEitherOrder() throws {
        let tokens = usage(19, 4, read: 3)
        let legacy = #"{"input_tokens":19,"output_tokens":4}"#
        let first = response(1, "r", tokens)
        let modernFirst = try read([first, response(30, "r", tokens), checkpoint(31, legacy)])
        XCTAssertEqual(modernFirst.map(\.input), [16, 19])
        let legacyFirst = try read([checkpoint(1, legacy), response(31, "r", tokens)])
        XCTAssertEqual(legacyFirst.map(\.input), [19, 16])
    }

    func testPairingWindowIncludesBoundaryAndPreservesCacheInEitherOrder() throws {
        let modern = response(3, "r", usage(19, 4, read: 3, write: 2))
        let legacy = #"{"input_tokens":19,"output_tokens":4}"#
        let expected = try read([modern])
        XCTAssertEqual(try read([modern, checkpoint(5, legacy)]), expected)
        XCTAssertEqual(try read([checkpoint(1, legacy), modern]), expected)
    }

    func testMissingTotalAndOptionalCacheFields() throws {
        let tokens = usage(19, 4, read: 3)
        let lastOnly = checkpoint(1, "null", last: tokens)
        XCTAssertEqual(try read([lastOnly, lastOnly]).map(\.input), [16])
        let replay = #"{"input_tokens":19,"output_tokens":4}"#
        XCTAssertEqual(try read([checkpoint(2, tokens), checkpoint(3, replay, last: replay)]).map(\.input), [16])
    }

    func testCompactionAndRestoredHistoryAreCountedOnlyAtOrigin() throws {
        let a = usage(109, 14)
        let b = usage(101, 15)
        let snapshot = row(1, "compacted", #"{"compaction_response_id":"earlier","latest_token_usage_record":{"response_id":"parent","usage":\#(a)}}"#)
        let compact = row(5, "compacted", #"{"compaction_response_id":"r","latest_token_usage_record":{"response_id":"r","usage":\#(b)}}"#)
        let records = try read([snapshot, checkpoint(2, a, last: a), response(4, "r", b), compact, checkpoint(6, a, last: a)])
        XCTAssertEqual(records.map(\.output), [15])
        XCTAssertEqual(try read([compact]).map(\.output), [15])
    }

    func testForkedOlderRowsAreOnlyBaselines() throws {
        let records = try read([
            row(3, "session_meta", #"{"id":"branch","forked_from_id":"parent"}"#),
            response(1, "parent-r", usage(50, 6)), checkpoint(2, usage(50, 6)),
            checkpoint(4, usage(58, 8))
        ])
        XCTAssertEqual(records.map(\.input), [8])
        XCTAssertEqual(records.map(\.output), [2])
    }

    func testSkipsMalformedUnrelatedAndIncompleteReadings() throws {
        let records = try read([
            "malformed", row(1, "event_msg", #"{"type":"token_count","info":null}"#),
            row(1, "response_item", #"{"type":"token_count","info":{}}"#),
            response(2, "bad", usage(10, 4, read: 9, write: 2)),
            response(3, "negative", usage(10, -5)),
            response(4, "empty", usage(0, 0)),
            response(5, "valid", #"{"input_tokens":4,"output_tokens":3}"#),
            #"{"type":"token_usage_record","timestamp":"#
        ])
        XCTAssertEqual(records.map(\.output), [3])
    }
}
