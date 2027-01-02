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
                        capturing: Bool = true, partial: Bool = false) -> AIActivitySeries {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let start = Date(timeIntervalSince1970: 0)
        let step: Int64 = daily ? 300_000 : 3_600_000
        let now = start.addingTimeInterval(Double(Int64(keys.count) * step) / 1000 - (partial ? 1 : 0))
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
        XCTAssertEqual(AIRhythm(series: matched).score, 100)
        let rhythm = AIRhythm(series: offset)
        XCTAssertEqual(rhythm.score, 0)
        XCTAssertEqual(rhythm.samples[2], .init(keys: 0.5, tokens: 0))
        XCTAssertEqual(rhythm.samples.count, offset.points.count)
    }

    func testNearlyIdenticalHeightsMovingInOppositeDirectionsScoreZero() {
        // All token counts in this fixture come from cache reads.
        let rhythm = AIRhythm(series: series([99, 100, 101], [101, 100, 99]))
        XCTAssertEqual(rhythm.score, 0)
        XCTAssertEqual(rhythm.movement(at: 1), .opposite)
    }

    func testMatchingPeaksAndValleysScoreFullyAcrossUnits() {
        let rhythm = AIRhythm(series: series([1, 4, 1, 3, 2], [100, 400, 100, 300, 200]))
        XCTAssertEqual(rhythm.movement(at: 1), .peak)
        XCTAssertEqual(rhythm.movement(at: 2), .valley)
        XCTAssertEqual(rhythm.movement(at: 3), .peak)
        XCTAssertEqual(rhythm.movement(at: 4), .falling)
        XCTAssertEqual(rhythm.score, 100)
        let scaled = AIRhythm(series: series([10, 40, 10, 30, 20], [1_000_000, 4_000_000, 1_000_000, 3_000_000, 2_000_000]))
        XCTAssertEqual(scaled, rhythm)
    }

    func testMixedDirectionsUseRootMeanSquareWithoutChangingIntervalScores() {
        // Equal totals, four equal-sized changes. Only the first two agree.
        let rhythm = AIRhythm(series: series([10, 20, 10, 20, 10], [14, 24, 14, 4, 14]))
        XCTAssertEqual(rhythm.changes.compactMap { $0?.similarity }, [1, 1, 0, 0])
        XCTAssertEqual(rhythm.movement(at: 1), .peak)
        XCTAssertEqual(rhythm.movement(at: 3), .opposite)
        XCTAssertEqual(rhythm.score, 71)

        // Double the size of the two matching changes. Their combined weight
        // is now 2/3, so the period score is 100 × sqrt(2/3).
        let weighted = AIRhythm(series: series([10, 30, 10, 20, 10], [14, 34, 14, 4, 14]))
        XCTAssertEqual(weighted.score, 82)
    }

    func testOnlyIdenticalRelativeChangesCanScoreOneHundred() {
        let keys = [1, 2, 1]
        XCTAssertEqual(AIRhythm(series: series(keys, [100, 200, 100])).score, 100)
        XCTAssertEqual(AIRhythm(series: series(keys, [100, 201, 100])).score, 99)
    }

    func testRelativeSlopeMattersEvenWhenAllTurningPointsAlign() {
        // All three series have a mean of 100, so the ratios are exact.
        let keys = [50, 150, 50, 150]
        let closer = AIRhythm(series: series(keys, [75, 125, 75, 125]))
        let weaker = AIRhythm(series: series(keys, [95, 105, 95, 105]))
        XCTAssertEqual(closer.score, 94)
        XCTAssertEqual(weaker.score, 76)
        XCTAssertEqual(weaker.movement(at: 1), .peak)
        XCTAssertEqual(AIRhythm(series: series(keys, [50, 50, 50, 50])).score, 0)
        XCTAssertEqual(AIRhythm(series: series([10, 10, 10, 10], keys)).score, 0)
    }

    func testClearSharedTurnsBeyondFormerThreefoldSlopeLimit() {
        // Both totals are 800. The slopes differ by 3.26x in both directions.
        let rhythm = AIRhythm(series: series([37, 363, 37, 363], [150, 250, 150, 250]))
        XCTAssertEqual(rhythm.score, 87)
        XCTAssertEqual(rhythm.movement(at: 1), .peak)
        XCTAssertEqual(rhythm.movement(at: 2), .valley)
        XCTAssertEqual(rhythm.movement(at: 3), .rising)
    }

    func testSmallChangeTapersDirectionWeightOnEitherTrack() throws {
        // Equal totals and a 100-count P90 on both tracks. A change of 5
        // earns half of the usual direction weight, leaving 65% for slope.
        let strong = [100, 200, 100, 200, 100]
        let faint = [100, 105, 100, 200, 195]
        let keys = AIRhythm(series: series(strong, faint))
        let tokens = AIRhythm(series: series(faint, strong))
        let expected = 0.35 + 0.65 * (1_000.0 / 10_025.0)
        XCTAssertEqual(try XCTUnwrap(keys.changes[1]).similarity, expected, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(tokens.changes[2]).similarity, expected, accuracy: 1e-12)
        XCTAssertEqual(keys.movement(at: 1), .mostlyKeys)
        XCTAssertEqual(tokens.movement(at: 1), .mostlyTokens)
        XCTAssertEqual(keys.score, tokens.score)
    }

    func testIdenticalSmallChangesStillMatchFully() throws {
        let counts = [100, 101, 100, 200, 100]
        let rhythm = AIRhythm(series: series(counts, counts, daily: true))
        XCTAssertEqual(try XCTUnwrap(rhythm.changes[1]).similarity, 1, accuracy: 1e-12)
        XCTAssertEqual(rhythm.score, 100)
    }

    func testNoMovementProvidesNoEvidenceAndIdlePaddingAddsNoPoints() {
        XCTAssertNil(AIRhythm(series: series([10, 10, 10], [1, 1, 1])).score)
        let k = [10, 20, 20, 10, 0], t = [2, 1, 1, 2, 0]
        let padding = Array(repeating: 0, count: 12)
        let rhythm = AIRhythm(series: series(k, t))
        XCTAssertNil(rhythm.changes[2])
        XCTAssertEqual(rhythm.score, AIRhythm(series: series(k + padding, t + padding)).score)
    }

    func testLivePartialIntervalDoesNotInventASharedDrop() {
        let rhythm = AIRhythm(series: series([99, 100, 101, 1], [101, 100, 99, 1], partial: true))
        XCTAssertNotNil(rhythm.samples[3].tokens)
        XCTAssertNil(rhythm.changes[3])
        XCTAssertEqual(rhythm.score, 0)
    }

    func testIsolatedSampleCannotRescaleUnrelatedSlopesOrSupplyMissingEvidence() {
        let rhythm = AIRhythm(series: series([1, 2, 1, 0, 1, 0], [100, 200, 100, 0, 1_000_000, 0],
                                              daily: true, capturing: false))
        XCTAssertEqual(rhythm.samples[4].tokens, 1_000_000.0 / 1_000_400)
        XCTAssertNil(rhythm.changes[4])
        XCTAssertEqual(rhythm.score, 100)
        let sparse = series([1, 2, 0, 1, 0], [100, 200, 0, 1_000_000, 0], daily: true, capturing: false)
        XCTAssertNil(AIRhythm(series: sparse).score)
    }

    func testMidnightBreaksBothComparisonAndSmoothing() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let interval = DateInterval(start: Date(timeIntervalSince1970: -3600), duration: 7200)
        var source = AISourceSummary(updated: interval.end)
        let days = [1, 10].enumerated().map { index, count in
            let ms = Int64(index - 1) * 3_600_000
            source.fiveMinuteBuckets[ms] = [.unknown: AIUsage(input: count)]
            let bucket = ActivityBucket(startMs: ms, endMs: ms + 3_600_000, activeMs: 0, keyCount: count)
            return ActivityDay(date: Date(timeIntervalSince1970: Double(ms) / 1000),
                               activeMs: 0, fnMs: 0, keyCount: count, buckets: [bucket])
        }
        let series = AIActivitySeries(interval: interval, now: interval.end, calendar: utc,
            keyboard: ActivitySnapshot(days: days), captureAvailable: true,
            summaries: [.codex: source], tool: nil, granularity: .hour)
        let rhythm = AIRhythm(series: series)
        XCTAssertEqual(rhythm.samples[1].tokens, 10.0 / 11)
        XCTAssertEqual(rhythm.samples, rhythm.smoothed)
        XCTAssertNil(rhythm.changes[1])
    }

    func testOutliersKeepTheirHeightButCannotDominateTheScore() {
        let shared = (0..<50).map { $0 % 2 + 1 }
        let rhythm = AIRhythm(series: series(shared + [1, 10_000, 1, 1, 1],
                                             shared + [1, 1, 1, 10_000, 1], daily: true))
        XCTAssertEqual(rhythm.samples[51].keys, 10_000.0 / 10_079)
        // 50 matching changes, four much larger, one-sided changes.
        XCTAssertEqual(rhythm.score, 96)
    }

    func testSharedAxisPreservesPeaksAboveTheFormerPercentileLimit() {
        let keys = Array(repeating: 3_000, count: 9) + [6_000]
        let tokens = Array(repeating: 100, count: 9) + [900]
        let rhythm = AIRhythm(series: series(keys, tokens))
        XCTAssertEqual(rhythm.samples[0].keys, 3_000.0 / 33_000)
        XCTAssertEqual(rhythm.samples[9].keys, 6_000.0 / 33_000)
        XCTAssertEqual(rhythm.samples[9].tokens, 0.5)
        for chart in [rhythm, AIRhythm(series: series(tokens, keys))] {
            XCTAssertGreaterThanOrEqual(chart.ceiling, 0.5)
            XCTAssertLessThanOrEqual(chart.ceiling, 1)
        }
    }

    func testAlternatingFiveMinuteBurstsNeverCreateOverlap() {
        // Neighbour smoothing used to return 66 despite zero simultaneous bins.
        let day = series([0, 4, 0, 4, 0, 0, 4, 0], [0, 0, 400, 0, 0, 400, 0, 400], daily: true)
        let rhythm = AIRhythm(series: day)
        XCTAssertEqual(rhythm.samples[1], .init(keys: 1.0 / 3, tokens: 0))
        XCTAssertEqual(rhythm.samples[2], .init(keys: 0, tokens: 1.0 / 3))
        XCTAssertEqual(rhythm.samples[4], .init(keys: 0, tokens: 0))
        XCTAssertTrue(rhythm.changes.compactMap { $0 }.allSatisfy { $0.similarity == 0 })
        XCTAssertEqual(rhythm.smoothed, rhythm.samples)
        XCTAssertEqual(rhythm.samples[9], .init(keys: nil, tokens: nil))
        XCTAssertNil(rhythm.changes[8])
        XCTAssertEqual(rhythm.score, 0)
    }

    func testSmoothingOnlyRedistributesWithinEachActiveRun() throws {
        let day = series([1, 6, 1, 0, 2], [800, 100, 0, 100, 0], daily: true)
        let rhythm = AIRhythm(series: day)
        let expected = [0.225, 0.35, 0.225, 0, 0.2]
        for (i, value) in expected.enumerated() {
            XCTAssertEqual(try XCTUnwrap(rhythm.smoothed[i].keys), value, accuracy: 1e-12)
        }
        XCTAssertEqual(rhythm.smoothed[2].tokens, 0)
        XCTAssertEqual(rhythm.smoothed[3].tokens, 0.1)
        XCTAssertEqual(rhythm.smoothed[6], .init(keys: nil, tokens: nil))
        XCTAssertEqual(rhythm.smoothed.compactMap(\.tokens).reduce(0, +), 1, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(rhythm.changes[1]).keys, 0.5, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(rhythm.changes[1]).tokens, -0.7, accuracy: 1e-12)
    }

    func testUnpairedSpikeIsVisibleButExcludedFromScoringUnlikeMeasuredZero() {
        let keys = [4, 0, 4, 6, 2], tokens = [400, 4_000_000, 400, 600, 200]
        let gap = AIRhythm(series: series(keys, tokens, daily: true, capturing: false))
        XCTAssertEqual(gap.samples[1], .init(keys: nil, tokens: 4_000_000.0 / 4_001_600))
        XCTAssertNil(gap.changes[1])
        XCTAssertNil(gap.changes[2])
        XCTAssertEqual(gap.score, 100)
        let observed = AIRhythm(series: series(keys, tokens, daily: true))
        XCTAssertEqual(observed.changes[1]?.similarity, 0)
        XCTAssertEqual(observed.score, 0)
    }

    func testMissingTrackKeepsVisibleTrackAndEmptyAxisIsSafe() {
        let missing = AIRhythm(series: series([4, 4, 4], []))
        XCTAssertEqual(missing.samples[0], .init(keys: 1.0 / 3, tokens: nil))
        XCTAssertNil(missing.score)
        let empty = AIRhythm(series: series([0, 0, 0], [0, 0, 0]))
        XCTAssertEqual(empty.samples[0], .init(keys: 0, tokens: 0))
        XCTAssertGreaterThan(empty.ceiling, 0)
        XCTAssertLessThanOrEqual(empty.ceiling, 1)
        XCTAssertNil(empty.score)
    }

    func testEachTrackNeedsThreeActiveBinsWithBothMeasurementsAvailable() {
        let tooFew = series([4, 0, 4], [400, 400, 400], daily: true)
        XCTAssertNil(AIRhythm(series: tooFew).score)
        let unpaired = series([4, 0, 4, 4], [400, 400, 400, 0], capturing: false)
        XCTAssertNil(AIRhythm(series: unpaired).score)
        let single = AIRhythm(series: series([4], [400]))
        XCTAssertEqual(single.ceiling, 1)
        XCTAssertNil(single.score)
    }
}
