import XCTest
@testable import toccata_studio

final class AIKimiReaderTests: XCTestCase {
    private func read(_ lines: [String]) throws -> [AIUsageRecord] {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(lines.joined(separator: "\n").utf8).write(to: file)
        return try AIKimiReader.read(file)
    }

    func testCurrentAgentUsageSkipsMirroredEventsAndKeepsIndependentCalls() throws {
        let usage = #"{"inputOther":6,"inputCacheRead":103,"inputCacheCreation":7,"output":19}"#
        let main = #"{"type":"usage.record","time":1798725000456,"usageScope":"turn","usage":\#(usage)}"#
        let child = #"{"type":"usage.record","time":1798725000456,"agentId":"worker","usage":\#(usage)}"#
        let rows = try read([
            main, main, child,
            #"{"type":"context.append_loop_event","time":1798725000457,"event":{"type":"step.end","usage":\#(usage)}}"#,
            #"{"type":"subagent.completed","time":1798725000458,"usage":\#(usage)}"#,
            #"{"type":"token_counting.measured","time":1798725000459,"tokens":116}"#,
            #"{"type":"usage.record","time":1798725000460,"usageScope":"prediction","usage":{"inputOther":1,"output":2}}"#
        ])
        XCTAssertEqual(rows.map(\.timeMs), [1_798_725_000_456, 1_798_725_000_456, 1_798_725_000_460])
        XCTAssertEqual(rows.map(\.input), [6, 6, 1])
        XCTAssertEqual(rows.map(\.output), [19, 19, 2])
        XCTAssertEqual(rows.map(\.cacheRead), [103, 103, 0])
        XCTAssertEqual(rows.map(\.cacheWrite), [7, 7, 0])
        XCTAssertEqual(Array(rows.prefix(2)), try read([main, child]))
    }

    func testLegacyFractionalSecondsAndNestedSubagentMessageDeduplication() throws {
        let usage = #"{"input_other":3,"input_cache_read":24,"input_cache_creation":2,"output":9}"#
        let status = #"{"type":"StatusUpdate","payload":{"message_id":"child","token_usage":\#(usage)}}"#
        let rows = try read([
            #"{"type":"metadata","protocol_version":"1.0"}"#,
            #"{"timestamp":1798725000.4561,"message":{"type":"StatusUpdate","payload":{"token_usage":\#(usage)}}}"#,
            #"{"timestamp":1798725001.2,"message":{"type":"SubagentEvent","payload":{"task_tool_call_id":"t","event":\#(status)}}}"#,
            #"{"timestamp":1798725001.204,"message":\#(status)}"#,
            #"{"timestamp":1798725001.5,"message":{"type":"StatusUpdate","payload":{"context_usage":0.02}}}"#
        ])
        XCTAssertEqual(rows.map(\.timeMs), [1_798_725_000_456, 1_798_725_001_200])
        XCTAssertEqual(rows.map(\.input), [3, 3])
        XCTAssertEqual(rows.map(\.output), [9, 9])
        XCTAssertEqual(rows.map(\.cacheRead), [24, 24])
        XCTAssertEqual(rows.map(\.cacheWrite), [2, 2])
    }

    func testModelsComeFromEachUsageRecordOrNestedStatus() throws {
        let usage = #"{"inputOther":1,"output":2}"#
        let child = #"{"type":"StatusUpdate","payload":{"model_id":"child","token_usage":\#(usage)}}"#
        let rows = try read([
            #"{"type":"usage.record","time":1000,"model":"kimi-one","usage":\#(usage)}"#,
            #"{"type":"usage.record","time":1001,"model":{"id":"kimi-two"},"usage":\#(usage)}"#,
            #"{"type":"usage.record","time":1002,"usage":{"modelName":"kimi-three","inputOther":1,"output":2}}"#,
            #"{"type":"usage.record","time":1003,"model":false,"usage":\#(usage)}"#,
            #"{"type":"usage.record","time":1004,"content":{"model":"untrusted"},"usage":\#(usage)}"#,
            #"{"timestamp":2,"message":{"type":"SubagentEvent","payload":{"model":"parent","event":\#(child)}}}"#
        ])
        XCTAssertEqual(rows.map(\.model), ["kimi-one", "kimi-two", "kimi-three", nil, nil, "child"])
        XCTAssertEqual(rows.map(\.output), Array(repeating: 2, count: 6))
    }

    func testIgnoresUnreportedUsageAndIncompleteRecords() throws {
        let rows = try read([
            #"{"type":"usage.record","time":1700000000000,"usage":{"inputOther":0,"output":0}}"#,
            #"{"type":"usage.record","time":1700000000000,"usage":{"inputOther":1,"output":-2}}"#,
            #"{"type":"usage.record","time":1700000000000,"usage":{"inputOther":1,"output":2,"inputCacheRead":-1}}"#,
            #"{"type":"usage.record","time":0,"usage":{"inputOther":8,"output":2}}"#,
            #"{"type":"usage.record","time":1700,"usage":"#
        ])
        XCTAssertTrue(rows.isEmpty)
    }
}
