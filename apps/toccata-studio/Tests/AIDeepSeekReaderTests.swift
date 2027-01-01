import XCTest
@testable import toccata_studio

final class AIDeepSeekReaderTests: XCTestCase {
    private func read(_ lines: [String]) throws -> [AIUsageRecord] {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(lines.joined(separator: "\n").utf8).write(to: file)
        return try AIDeepSeekReader.read(file)
    }

    func testCurrentMessageUsesSeparateCacheCountsAndStableMessageIdentity() throws {
        let final = #"{"type":"assistant/message","time":1720000000123,"data":{"turn":1,"step":1,"message":{"id":"reply","source":{"kind":"model","model":"deepseek-v4"},"content":[{"text":"private"}]},"usage":{"inputTokens":2,"outputTokens":9,"cacheReadTokens":84,"cacheWriteTokens":5,"totalTokens":100}}}"#
        let first = try read([
            #"{"type":"session","version":4,"id":"first"}"#,
            #"{"type":"request/context","data":{"model":"other-route"}}"#,
            final
        ])
        XCTAssertEqual(first, [AIUsageRecord(id: "message:reply", timeMs: 1_720_000_000_123,
            input: 2, output: 9, cacheRead: 84, cacheWrite: 5, model: "deepseek-v4")])
        XCTAssertEqual(first, try read([#"{"type":"session","id":"fork"}"#, final]))
    }

    func testLegacyChunkIsReplacedByLastUsageForStepAndInterruptedStepSurvives() throws {
        let rows = try read([
            #"{"type":"session","version":0,"id":"test"}"#,
            #"{"type":"model/selection","data":{"model":"initial"}}"#,
            #"{"type":"assistant/chunk","time":101,"data":{"turn":1,"step":1,"chunk":{"type":"usage","usage":{"inputTokens":7,"outputTokens":3}}}}"#,
            #"{"type":"assistant/message","time":102,"data":{"turn":1,"step":1,"message":{"id":"one"},"usage":{"inputTokens":7,"outputTokens":12,"cacheReadTokens":20,"reasoningTokens":8}}}"#,
            #"{"type":"request/context","data":{"model":"next"}}"#,
            #"{"type":"assistant/chunk","time":103,"data":{"turn":1,"step":2,"chunk":{"type":"usage","usage":{"inputTokens":3,"outputTokens":1}}}}"#,
            #"{"type":"assistant/chunk","time":104,"data":{"turn":1,"step":2,"chunk":{"type":"usage","usage":{"inputTokens":3,"outputTokens":5}}}}"#,
            #"{"type":"assistant/message","time":105,"data":{"turn":1,"step":2,"message":{"id":"interrupted"}}}"#,
            #"{"type":"assistant/message","time":106,"data":{"turn":2,"step":1,"usage":{"inputTokens":4,"outputTokens":3}}}"#
        ])
        XCTAssertEqual(rows.map(\.timeMs), [102, 104, 106])
        XCTAssertEqual(rows.map(\.model), ["initial", "next", "next"])
        XCTAssertEqual(rows.map(\.input), [7, 3, 4])
        XCTAssertEqual(rows.map(\.output), [12, 5, 3])
        XCTAssertEqual(rows.map(\.cacheRead), [20, 0, 0])
        XCTAssertEqual(Set(rows.map(\.id)).count, 3)
    }

    func testForkHistoryIsExcludedButResumingKeepsPreviousCalls() throws {
        let first = #"{"type":"assistant/message","seq":0,"time":101,"data":{"turn":1,"step":1,"usage":{"inputTokens":1,"outputTokens":3}}}"#
        let second = #"{"type":"assistant/message","seq":2,"time":102,"data":{"turn":2,"step":1,"usage":{"inputTokens":4,"outputTokens":2}}}"#
        let boundary = #"{"type":"session/end-seed","data":{"inherited":true}}"#
        let old = try read([#"{"type":"session","version":1,"seedLength":1}"#, first, second])
        let fork = try read([#"{"type":"session","version":4,"isSeeded":true}"#, first, boundary, second])
        let resumed = try read([#"{"type":"session","version":4}"#, first, boundary, second])
        XCTAssertEqual(old.map(\.timeMs), [102])
        XCTAssertEqual(fork, old)
        XCTAssertEqual(resumed.map(\.timeMs), [101, 102])
    }

    func testSkipsInvalidSamplesAndUnrelatedContent() throws {
        let usage = #"{"inputTokens":3,"outputTokens":4}"#
        let rows = try read([
            #"{"type":"user/message","time":1,"data":{"turn":1,"step":1,"usage":\#(usage)}}"#,
            #"{"type":"assistant/chunk","time":2,"data":{"turn":1,"step":2,"chunk":{"type":"text-delta","usage":\#(usage)}}}"#,
            #"{"type":"assistant/message","time":3,"data":{"turn":1,"step":3,"message":{"content":{"usage":\#(usage)}}}}"#,
            #"{"type":"assistant/message","time":0,"data":{"turn":1,"step":4,"usage":\#(usage)}}"#,
            #"{"type":"assistant/message","time":5,"data":{"turn":1,"step":5,"usage":{"inputTokens":3,"outputTokens":4,"cacheReadTokens":-1}}}"#,
            #"{"type":"assistant/message","time":6,"data":{"turn":1,"step":6,"usage":{"inputTokens":0,"outputTokens":0}}}"#,
            #"{"type":"assistant/message","time":7,"data":{"turn":1,"step":7,"usage":{"inputTokens":4294967296,"outputTokens":1}}}"#,
            #"{"type":"assistant/message","time":8,"data":{"turn":1,"step":8,"usage":{"inputTokens":5}}}"#,
            #"{"type":"assistant/message","time":9,"data":{"turn":1,"step":9,"usage":"#
        ])
        XCTAssertTrue(rows.isEmpty)
    }

    func testModelMetadataIsOptionalAndUntrusted() throws {
        let rows = try read([
            #"{"type":"assistant/message","time":101,"data":{"turn":1,"step":1,"message":{"source":{"model":{"private":true}}},"usage":{"inputTokens":3,"outputTokens":1}}}"#,
            #"{"type":"assistant/message","time":102,"data":{"turn":1,"step":2,"message":{"source":{"model":"https://invalid.test"}},"usage":{"inputTokens":4,"outputTokens":2}}}"#
        ])
        XCTAssertEqual(rows.map(\.input), [3, 4])
        XCTAssertTrue(rows.allSatisfy { $0.model == nil })
    }
}
