import XCTest
@testable import toccata_studio

final class AIModelDistributionTests: XCTestCase {
    func testModelTotalsTrackRangeAndToolAcrossGranularities() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = DateInterval(start: Date(timeIntervalSince1970: 0), duration: 86_400)
        let shared = AIModel.named("shared")
        let a = AIUsage(calls: 1, input: 100, output: 21, cacheRead: 300, cacheWrite: 30)
        let b = AIUsage(calls: 2, input: 12, output: 45)
        let c = AIUsage(calls: 1, cacheRead: 47)
        let sources: [AIHarness: AISourceSummary] = [
            .codex: AISourceSummary(fiveMinuteBuckets: [
                -300_000: [shared: c], 0: [shared: a, .unknown: c],
                3_600_000: [shared: b], 86_400_000: [shared: a]
            ]),
            .openCode: AISourceSummary(fiveMinuteBuckets: [
                300_000: [shared: b, .named("other"): c],
                4_200_000: [.named("future"): a]
            ])
        ]
        func series(_ tool: AIHarness?, _ step: AITrendGranularity) -> AIActivitySeries {
            AIActivitySeries(interval: day, now: Date(timeIntervalSince1970: 3_619), calendar: calendar,
                             keyboard: nil, captureAvailable: false, summaries: sources,
                             tool: tool, granularity: step)
        }
        let all = series(nil, .fiveMinutes)
        XCTAssertEqual(all.byModel, [shared: a + b + b, .unknown: c, .named("other"): c])
        XCTAssertEqual(all.byModel, series(nil, .hour).byModel)
        XCTAssertEqual(all.byModel.values.reduce(AIUsage(), +), all.totals)
        let selected = series(.codex, .hour)
        XCTAssertEqual(selected.byModel, [shared: a + b, .unknown: c])
        XCTAssertEqual(selected.byTool, all.byTool)
        XCTAssertEqual(AIUsageDistribution(byModel: selected.byModel).totalTokens, selected.totals?.totalTokens)
        XCTAssertTrue(series(.claude, .hour).byModel.isEmpty)
    }

    func testSharesIncludeUnspecifiedUsageAndKeepTiesStable() {
        let quarter = AIUsage(calls: 1, output: 25)
        let distribution = AIUsageDistribution(byModel: [
            .named("A"): quarter, .named("B"): quarter, .unknown: quarter,
            .named("C"): AIUsage(calls: 1, cacheWrite: 75), .named("empty"): AIUsage(calls: 4)
        ])
        XCTAssertEqual(distribution.segments.map(\.id), [.named("C"), .named("A"), .named("B"), .unknown])
        XCTAssertEqual(distribution.totalTokens, 150)
        XCTAssertEqual(distribution.segments.first?.fraction, 0.5)
        XCTAssertEqual(distribution.segments.map(\.fraction).reduce(0, +), 1, accuracy: 1e-10)
        XCTAssertTrue(AIUsageDistribution(byModel: [:]).segments.isEmpty)
    }

    func testBlurIsIndependentPerModelAndRestoresWithoutPlainNames() {
        var masks = AIModelBlurSelection()
        masks.toggle("provider/private-model")
        masks.toggle("model-2")
        XCTAssertFalse(masks.rawValue.contains("private-model"))
        var restored = AIModelBlurSelection(rawValue: masks.rawValue)
        XCTAssertTrue(restored.contains("provider/private-model"))
        XCTAssertTrue(restored.contains("model-2"))
        restored.toggle("model-2")
        XCTAssertTrue(restored.contains("provider/private-model"))
        XCTAssertFalse(restored.contains("model-2"))
        restored.toggle("provider/private-model")
        XCTAssertEqual(restored.rawValue, "")
    }

    func testModelNamesAreBoundedAndDoNotAffectUsage() {
        XCTAssertEqual(AIUsageRecord.normalizedModel("  vendor/model-v1.0:latest\n"), "vendor/model-v1.0:latest")
        for name in ["", "unknown", "N/A", "/Users/example", "https://api.example", "sk-private",
                     "text\ntext", String(repeating: "x", count: 161)] {
            let record = AIUsageRecord(id: "x", timeMs: 0, input: 12, output: 3, model: name)
            XCTAssertNil(record.model)
            XCTAssertEqual(record.input, 12)
        }
    }
}
