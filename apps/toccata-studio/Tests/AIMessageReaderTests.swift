import Foundation
import XCTest
@testable import toccata_studio

final class AIMessageReaderTests: XCTestCase {
    private func parse(_ text: String, with reader: (URL) throws -> [AIUsageRecord]) throws -> [AIUsageRecord] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jsonl")
        try Data(text.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return try reader(url)
    }

    func testClaudeStreamingAndReplayUseFinalCountersOnlyOnce() throws {
        let rows = try parse(#"""
        {"type":"assistant","timestamp":"2026-12-30T23:59:57Z","uuid":"a","message":{"id":"one","usage":{"input_tokens":7,"output_tokens":1}}}
        {"type":"assistant","timestamp":"2026-12-30T23:59:58Z","uuid":"b","requestId":"req","message":{"id":"one","usage":{"input_tokens":7,"output_tokens":1}}}
        {"type":"assistant","timestamp":"2026-12-30T23:59:59Z","uuid":"c","message":{"id":"one","usage":{"input_tokens":7,"output_tokens":15,"cache_read_input_tokens":54,"cache_creation_input_tokens":8,"cache_creation":{"ephemeral_5m_input_tokens":3,"ephemeral_1h_input_tokens":5}}}}
        {"type":"assistant","timestamp":"2026-12-31T00:00:02Z","requestId":"req","message":{"id":"one","usage":{"input_tokens":7,"output_tokens":1}}}
        """#, with: AIMessageReader.claude)
        XCTAssertEqual(rows.count, 1)
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.timeMs, AIJSONL.timestamp("2026-12-30T23:59:59Z"))
        XCTAssertEqual([row.input, row.output, row.cacheRead, row.cacheWrite], [7, 15, 54, 8])
    }

    func testClaudeModelFollowsRequestAcrossBlocksWithoutLeakingIntoOtherCalls() throws {
        let rows = try parse(#"""
        {"type":"assistant","timestamp":1000,"message":{"id":"a","usage":{"output_tokens":1}}}
        {"type":"assistant","timestamp":1100,"requestId":"one","message":{"id":"a","model":"claude-sonnet","usage":{"output_tokens":1}}}
        {"type":"assistant","timestamp":1200,"requestId":"one","message":{"id":"a","usage":{"output_tokens":7}}}
        {"type":"assistant","timestamp":1300,"requestId":"two","message":{"id":"a","model":"claude-opus","usage":{"output_tokens":2}}}
        {"type":"assistant","timestamp":1400,"message":{"id":"b","content":[{"model":"untrusted"}],"usage":{"output_tokens":4}}}
        {"type":"assistant","timestamp":1500,"message":{"id":"c","model":{"unexpected":true},"usage":{"output_tokens":5}}}
        """#, with: AIMessageReader.claude)
        XCTAssertEqual(rows.map(\.model), ["claude-sonnet", "claude-opus", nil, nil])
        XCTAssertEqual(rows.map(\.output), [7, 2, 4, 5])
        XCTAssertEqual(rows.map(\.timeMs), [1200, 1300, 1400, 1500])
    }

    func testClaudeIncludesSubagentsAndRespectsExplicitRequestIdentity() throws {
        let rows = try parse(#"""
        {"type":"assistant","timestamp":1000,"requestId":"first","message":{"id":"shared","usage":{"input_tokens":9,"output_tokens":4}}}
        {"type":"assistant","timestamp":1200,"requestId":"second","message":{"id":"shared","usage":{"input_tokens":9,"output_tokens":5}}}
        {"type":"assistant","timestamp":1300,"isSidechain":true,"message":{"id":"worker","usage":{"input_tokens":10,"output_tokens":4,"cache_creation":{"ephemeral_5m_input_tokens":11,"ephemeral_1h_input_tokens":12}}}}
        """#, with: AIMessageReader.claude)
        XCTAssertEqual(rows.map(\.output), [4, 5, 4])
        XCTAssertEqual(rows.last?.cacheWrite, 23)
        XCTAssertEqual(Set(rows.map(\.id)).count, 3)
        let copy = try parse(#"{"type":"assistant","timestamp":1300,"message":{"id":"worker","usage":{"input_tokens":10,"output_tokens":4}}}"#, with: AIMessageReader.claude)
        XCTAssertEqual(rows.last?.id, copy.first?.id)
    }

    func testClaudeIgnoresIncompleteSyntheticAndInvalidUsage() throws {
        let rows = try parse(#"""
        {"type":"user","timestamp":1000,"message":{"usage":{"input_tokens":3}}}
        {"type":"assistant","timestamp":1000,"isApiErrorMessage":true,"message":{"usage":{"input_tokens":7}}}
        {"type":"assistant","timestamp":1000,"message":{"model":"<synthetic>","usage":{"output_tokens":15}}}
        {"type":"assistant","message":{"usage":{"output_tokens":15}}}
        {"type":"assistant","timestamp":1000,"message":{"usage":{"input_tokens":true,"output_tokens":7}}}
        {"type":"assistant","timestamp":1000,"message":{"usage":{"input_tokens":8,"output_tokens":-2}}}
        {"type":"assistant","timestamp":1000,"message":{"usage":{"input_tokens":0,"output_tokens":0}}}
        {"type":"assistant","timestamp":"2026-12-30T00:00:00.123Z","uuid":"uuid","message":{"role":"assistant","content":[{"text":"private"}],"usage":{"output_tokens":6}}}
        {"type":"assistant","timestamp":1200,"message":{"usage":{
        """#, with: AIMessageReader.claude)
        XCTAssertEqual(rows.map(\.output), [6])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(rows), as: UTF8.self).contains("private"))
    }
}
