import XCTest
@testable import toccata_studio

final class AIRhythmTests: XCTestCase {
    func testRhythmIsOnlyOfferedOnDailyAndWeeklyPresetsAtTheirOwnResolution() throws {
        let monday = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2024, month: 1, day: 1)))
        let interval = ActivityRange.thisWeek.interval(now: monday, calendar: .current)
        XCTAssertEqual(interval, ActivityRange.today.interval(now: monday, calendar: .current))
        XCTAssertEqual(ActivityRange.thisWeek.trendSpan(for: interval), .week)
        XCTAssertEqual(ActivityRange.today.trendSpan(for: interval), .singleDay)
        XCTAssertEqual(ActivityRange.thisWeek.rhythmGranularity, .hour)
        XCTAssertEqual(ActivityRange.lastSevenDays.rhythmGranularity, .hour)
        XCTAssertEqual(ActivityRange.today.rhythmGranularity, .fiveMinutes)
        XCTAssertEqual(ActivityRange.yesterday.rhythmGranularity, .fiveMinutes)
        XCTAssertEqual(ActivityRange.custom(.init(start: monday, end: monday)).rhythmGranularity, .fiveMinutes)
        XCTAssertNil(ActivityRange.custom(.init(start: monday, end: interval.end)).rhythmGranularity)
        XCTAssertNil(ActivityRange.thisMonth.rhythmGranularity)
        XCTAssertNil(ActivityRange.rollingMonth.rhythmGranularity)
    }

    private func series(_ keys: [Int], _ tokens: [Int], daily: Bool = false,
                        capturing: Bool = true) -> AIActivitySeries {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let start = Date(timeIntervalSince1970: 0)
        let step: Int64 = daily ? 300_000 : 3_600_000
        let now = start.addingTimeInterval(Double(Int64(keys.count) * step) / 1000 - 1)
        let buckets = keys.enumerated().map { index, count in
            let ms = Int64(index) * step
            return ActivityBucket(startMs: ms, endMs: ms + step, activeMs: 0, keyCount: count)
        }
        let day = ActivityDay(date: start, activeMs: 0, fnMs: 0, keyCount: keys.reduce(0, +),
                              buckets: buckets, fiveMinuteKeyCounts: daily ? keys : nil)
        var source = AISourceSummary(updated: now)
        for (index, count) in tokens.enumerated() {
            source.fiveMinuteBuckets[Int64(index) * step] = [.unknown: AIUsage(cacheRead: count)]
        }
        return AIActivitySeries(interval: DateInterval(start: start, duration: daily ? 86_400 : 7 * 86_400),
                                now: now, calendar: utc, keyboard: ActivitySnapshot(days: [day]),
                                captureAvailable: capturing, summaries: tokens.isEmpty ? [:] : [.codex: source],
                                tool: nil, granularity: daily ? .fiveMinutes : .hour)
    }

    func testHourlyMatchesAndOffsetActivityWithIdenticalTotals() {
        let matched = series([1, 2, 3, 0, 0, 0], [100, 200, 300, 0, 0, 0])
        let offset = series([1, 2, 3, 0, 0, 0], [0, 0, 0, 100, 200, 300])
        XCTAssertEqual(AIRhythm(series: matched, reference: []).score, 100)
        let rhythm = AIRhythm(series: offset, reference: matched.points)
        XCTAssertEqual(rhythm.score, 0)
        XCTAssertEqual(rhythm.samples[2], .init(keys: 1, tokens: 0))
        XCTAssertEqual(rhythm.samples.count, offset.points.count)
    }

    func testNonzeroNearestRankClipsOutliersAndIncludesCacheReads() throws {
        let history = [0, 0, 0, 0] + Array(1...9) + [10_000]
        let reference = series(history, history.map { $0 * 100 })
        let current = series([3, 9, 1_000], [900, 300, 99_900])
        let rhythm = AIRhythm(series: current, reference: reference.points)
        XCTAssertFalse(rhythm.usesFallback)
        XCTAssertEqual(rhythm.keyLimit, 9)
        XCTAssertEqual(rhythm.tokenLimit, 900)
        XCTAssertEqual(try XCTUnwrap(rhythm.samples[0].keys), 1.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(rhythm.samples[1].tokens), 1.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(rhythm.samples[2], .init(keys: 1, tokens: 1))
        XCTAssertEqual(rhythm.score, 56)
    }

    func testOnlyTrackWithoutPositiveHistoryUsesSelectionScale() {
        let reference = series([20, 20, 20], [0, 0, 0])
        let current = series([5, 5, 5], [100, 100, 100])
        let rhythm = AIRhythm(series: current, reference: reference.points)
        XCTAssertTrue(rhythm.usesFallback)
        XCTAssertEqual(rhythm.keyLimit, 20)
        XCTAssertEqual(rhythm.tokenLimit, 100)
        XCTAssertEqual(rhythm.score, 25)
    }

    func testDailySmoothingPreservesSharedIdleTimeAndFutureGaps() {
        let day = series([0, 4, 0, 4, 0, 0, 4, 0], [0, 0, 400, 0, 0, 400, 0, 400], daily: true)
        let rhythm = AIRhythm(series: day, reference: [])
        XCTAssertEqual(rhythm.samples[1], .init(keys: 0.5, tokens: 0.25))
        XCTAssertEqual(rhythm.samples[2], .init(keys: 0.5, tokens: 0.5))
        XCTAssertEqual(rhythm.samples[4], .init(keys: 0, tokens: 0))
        XCTAssertEqual(rhythm.samples[7], .init(keys: 1.0 / 3, tokens: 2.0 / 3))
        XCTAssertEqual(rhythm.samples[8], .init(keys: nil, tokens: nil))
        XCTAssertEqual(rhythm.score, 66)
    }

    func testMissingKeyboardDoesNotPenalizeNeighbouringSamples() {
        let day = series([4, 0, 4, 4], [400, 4_000, 400, 400], daily: true, capturing: false)
        let rhythm = AIRhythm(series: day, reference: [])
        XCTAssertEqual(rhythm.samples[1], .init(keys: nil, tokens: 1))
        XCTAssertEqual(rhythm.score, 10)
        let missing = AIRhythm(series: series([4, 4, 4], []), reference: [])
        XCTAssertNil(missing.tokenLimit)
        XCTAssertEqual(missing.samples[0], .init(keys: 1, tokens: nil))
        XCTAssertNil(missing.score)
    }

    func testSmoothingCannotTurnSparseObservationsIntoAScore() {
        let tooFew = series([4, 0, 4], [400, 400, 400], daily: true)
        XCTAssertNil(AIRhythm(series: tooFew, reference: []).score)
        let unpaired = series([4, 0, 4, 4], [400, 400, 400, 0], capturing: false)
        XCTAssertNil(AIRhythm(series: unpaired, reference: []).score)
        XCTAssertNil(AIRhythm(series: series([0, 0, 0], [0, 0, 0]), reference: []).score)
    }
}
