import Combine
import Foundation
import SwiftUI
import XCTest
@testable import toccata_studio

@MainActor
final class AIActivityStoreTests: XCTestCase {
    private func waitUntil(_ condition: () throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while try !condition() {
            guard ContinuousClock.now < deadline else { throw XCTWaiterError.timedOut }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private enum XCTWaiterError: Error { case timedOut }

    func testImmediateRefreshBypassesPollingDelayAndSharesAnActiveScan() async throws {
        let suite = "Toccata.AIActivityTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let locations = AISourceLocations(home: home, environment: [:])
        let folder = try XCTUnwrap(locations.roots(.claude).first)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: home)
        }
        let store = AIActivityStore(defaults: defaults, locations: locations,
                                    cacheDirectory: home.appendingPathComponent("cache"))
        store.setEnabled([.claude])
        try await waitUntil { store.lastChecked != nil }
        let firstCheck = store.lastChecked
        let row = #"{"type":"assistant","timestamp":910000,"message":{"id":"a","usage":{"output_tokens":11}}}"#
        try Data(row.utf8).write(to: folder.appendingPathComponent("new.jsonl"))
        store.refresh(after: 12)
        XCTAssertNil(store.importing)

        var scans = [AIHarness]()
        let subscription = store.$importing.compactMap { $0 }.sink { scans.append($0) }
        store.refresh()
        XCTAssertEqual(store.importing, .claude)
        store.refresh()
        try await waitUntil { store.lastChecked != firstCheck }
        subscription.cancel()
        XCTAssertEqual(scans, [.claude])
        XCTAssertNil(store.importing)
        XCTAssertEqual(store.shareSummaries[.claude]?.fiveMinuteBuckets[900_000]?[.unknown]?.output, 11)
    }

    func testLaunchClearsLeftoverCacheWithoutReopeningRevokedSource() async throws {
        let suite = "Toccata.AIActivityTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let cache = home.appendingPathComponent("cache")
        let locations = AISourceLocations(home: home, environment: [:])
        let folder = try XCTUnwrap(locations.roots(.claude).first)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: home)
        }
        _ = try await AIUsageIndex(locations: locations, directory: cache).refresh(.claude)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: cache.path).isEmpty)
        try FileManager.default.removeItem(at: folder)
        let store = AIActivityStore(defaults: defaults, locations: locations, cacheDirectory: cache)
        try await waitUntil { try FileManager.default.contentsOfDirectory(atPath: cache.path).isEmpty }
        XCTAssertFalse(store.cleanupFailed)
        XCTAssertTrue(store.summaries.isEmpty)
        XCTAssertNil(store.lastChecked)
    }

    func testDetectionDoesNotGrantAccessAndRevocationSurvivesRapidReenable() async throws {
        let suite = "Toccata.AIActivityTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let cache = home.appendingPathComponent("cache")
        let locations = AISourceLocations(home: home, environment: [:])
        let folder = try XCTUnwrap(locations.roots(.claude).first)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: home)
        }
        let file = folder.appendingPathComponent("example.jsonl")
        func writeUsage(_ output: Int) throws {
            let row = #"{"type":"assistant","timestamp":910000,"message":{"id":"a","usage":{"output_tokens":\#(output)}}}"#
            try Data(row.utf8).write(to: file, options: .atomic)
        }
        try writeUsage(5)
        let store = AIActivityStore(defaults: defaults, locations: locations, cacheDirectory: cache)
        store.detect()
        store.refresh()
        try await waitUntil { store.hasDetected }
        XCTAssertEqual(store.detected, [.claude])
        XCTAssertTrue(store.enabled.isEmpty)
        XCTAssertTrue(store.summaries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))

        store.setEnabled([.claude])
        try await waitUntil { store.lastChecked != nil }
        XCTAssertEqual(store.summaries[.claude]?.fiveMinuteBuckets[900_000]?[.unknown]?.output, 5)
        XCTAssertEqual(store.shareSummaries[.claude]?.fiveMinuteBuckets[900_000]?[.unknown]?.output, 5)
        let codex = try XCTUnwrap(locations.roots(.codex).first)
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)
        try await waitUntil {
            if store.detected.contains(.codex) { return true }
            store.detect()
            return false
        }
        XCTAssertEqual(store.newSources, [.codex])
        XCTAssertEqual(store.enabled, [.claude])

        store.setEnabled([.claude, .codex])
        store.setEnabled([])
        XCTAssertTrue(store.summaries.isEmpty)
        XCTAssertTrue(store.shareSummaries.isEmpty)
        try writeUsage(19)
        var observed: [Int] = []
        let subscription = store.$summaries.sink { values in
            if let output = values[.claude]?.fiveMinuteBuckets[900_000]?[.unknown]?.output { observed.append(output) }
            XCTAssertNil(values[.codex])
        }
        store.setEnabled([.claude])
        try await waitUntil { store.lastChecked != nil }
        subscription.cancel()
        XCTAssertEqual(Set(observed), [19])
        XCTAssertEqual(AIActivityStore(defaults: defaults, locations: locations, cacheDirectory: cache).enabled,
                       [.claude])
        store.setEnabled([])
        try await waitUntil { try FileManager.default.contentsOfDirectory(atPath: cache.path).isEmpty }
        XCTAssertFalse(store.cleanupFailed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }
}

final class AIUsageDistributionTests: XCTestCase {
    func testSingleToolIncludesUncachedInputOutputAndCacheExactlyOnce() {
        let usage = AIUsage(calls: 2_007, input: 3_528_044, output: 607_658, cacheRead: 261_710_932)
        let distribution = AIUsageDistribution(byTool: [.codex: usage, .claude: AIUsage()])
        XCTAssertEqual(usage.totalTokens, 265_846_634)
        XCTAssertEqual(distribution.totalTokens, usage.totalTokens)
        XCTAssertEqual(distribution.segments, [.init(id: .codex, usage: usage, fraction: 1, start: 0)])
    }

    func testCacheOnlyToolsAndStableOrderingForEqualShares() {
        let distribution = AIUsageDistribution(byTool: [
            .codex: AIUsage(cacheRead: 20), .claude: AIUsage(cacheWrite: 20),
            .zCode: AIUsage(output: 40), .openCode: AIUsage(calls: 1)
        ])
        XCTAssertEqual(distribution.totalTokens, 80)
        XCTAssertEqual(distribution.segments.map(\.id), [.zCode, .claude, .codex])
        XCTAssertEqual(distribution.segments.map(\.start), [0, 0.5, 0.75])
        XCTAssertEqual(distribution.segments.map(\.fraction), [0.5, 0.25, 0.25])
    }

    func testNoTokensProducesNoSegments() {
        let distribution = AIUsageDistribution(byTool: [.kimiCode: AIUsage(calls: 3)])
        XCTAssertEqual(distribution.totalTokens, 0)
        XCTAssertTrue(distribution.segments.isEmpty)
        XCTAssertEqual(distribution, AIUsageDistribution(byTool: [:]))
    }
}

final class AIActivitySeriesTests: XCTestCase {
    private let midnight = Date(timeIntervalSince1970: 0)
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    func testMonthPresetsIncludeTodayAcrossYearAndLeapDayBoundaries() {
        func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day))!
        }
        let now = date(2027, 1, 1).addingTimeInterval(12 * 3600)
        XCTAssertEqual(ActivityRange.thisMonth.interval(now: now, calendar: calendar),
                       DateInterval(start: date(2027, 1, 1), end: date(2027, 1, 2)))
        XCTAssertEqual(ActivityRange.rollingMonth.interval(now: now, calendar: calendar),
                       DateInterval(start: date(2026, 12, 2), end: date(2027, 1, 2)))
        let leapDay = date(2024, 2, 29)
        XCTAssertEqual(ActivityRange.thisMonth.interval(now: leapDay, calendar: calendar),
                       DateInterval(start: date(2024, 2, 1), end: date(2024, 3, 1)))
        XCTAssertEqual(ActivityRange.rollingMonth.interval(now: leapDay, calendar: calendar),
                       DateInterval(start: date(2024, 1, 30), end: date(2024, 3, 1)))
    }

    func testMonthKeepsBothTracksAlignedAcrossDaylightSavingAndBeyondCustomLimit() throws {
        var local = calendar
        local.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let start = try XCTUnwrap(local.date(from: DateComponents(year: 2024, month: 3, day: 1)))
        let end = try XCTUnwrap(local.date(from: DateComponents(year: 2024, month: 4, day: 1)))
        let now = end.addingTimeInterval(-1)
        let first = ActivityCalculator.milliseconds(start)
        let last = ActivityCalculator.milliseconds(end.addingTimeInterval(-900))
        let events = [first, last].map { ActivityKeyEvent(timestampMs: $0, keycode: 0, kind: 0) }
        let usage = AISourceSummary(fiveMinuteBuckets: [first: [.unknown: AIUsage(calls: 1, output: 4)], last: [.unknown: AIUsage(calls: 1, output: 9)]])
        for range in [ActivityRange.thisMonth, .rollingMonth] {
            let interval = range.interval(now: now, calendar: local)
            XCTAssertEqual(interval, DateInterval(start: start, end: end))
            let keys = ActivityCalculator.snapshot(events: events, range: range, now: now, calendar: local)
            let series = AIActivitySeries(interval: interval, now: now, calendar: local, keyboard: keys,
                                          captureAvailable: true, summaries: [.codex: usage], tool: nil)
            XCTAssertEqual(series.points.count, 31)
            XCTAssertEqual(series.points.first?.keys, 1)
            XCTAssertEqual(series.points.last?.keys, 1)
            XCTAssertEqual(series.points.first?.usage?.output, 4)
            XCTAssertEqual(series.points.last?.usage?.output, 9)
            XCTAssertEqual(series.detail(at: start, now: now), series.points[0])
            XCTAssertEqual(series.detail(at: nil, now: now),
                           AIActivitySeries.Point(start: start, end: end, keys: 2, usage: AIUsage(calls: 2, output: 13)))
        }
        let custom = ActivityRange.custom(CalendarDateRange(start: start, end: now, calendar: local))
        let interval = custom.interval(now: now, calendar: local)
        XCTAssertEqual(local.dateComponents([.day], from: interval.start, to: interval.end).day, 14)
    }

    func testHourBoundariesAndToolSelectionKeepAllKeyboardEvents() {
        let day = ActivityDay(date: midnight, activeMs: 0, fnMs: 0, keyCount: 9, buckets: [
            ActivityBucket(startMs: 2_700_000, endMs: 3_600_000, activeMs: 0, keyCount: 7),
            ActivityBucket(startMs: 3_600_000, endMs: 4_500_000, activeMs: 0, keyCount: 2)
        ])
        let a = AIUsage(calls: 1, output: 9, cacheRead: 200)
        let b = AIUsage(calls: 1, input: 2, output: 3, cacheWrite: 5)
        let now = midnight.addingTimeInterval(7_201)
        let span = DateInterval(start: midnight, duration: 86_400)
        func series(_ tool: AIHarness?) -> AIActivitySeries {
            AIActivitySeries(interval: span, now: now, calendar: calendar,
                             keyboard: ActivitySnapshot(days: [day]), captureAvailable: true,
                             summaries: [.claude: AISourceSummary(fiveMinuteBuckets: [2_700_000: [.unknown: a]]),
                                         .codex: AISourceSummary(fiveMinuteBuckets: [3_600_000: [.unknown: b]])], tool: tool, granularity: .hour)
        }
        let all = series(nil), filtered = series(.codex)
        let distribution = AIUsageDistribution(byTool: all.byTool)
        XCTAssertEqual(distribution.totalTokens, 219)
        XCTAssertEqual(filtered.totals?.totalTokens, 10)
        XCTAssertEqual(AIUsageDistribution(byTool: filtered.byTool), distribution)
        XCTAssertEqual(all.granularity, .hour)
        XCTAssertEqual(all.points.count, 24)
        let total = AIActivitySeries.Point(start: span.start, end: span.end, keys: 9,
                                          usage: AIUsage(calls: 2, input: 2, output: 12, cacheRead: 200, cacheWrite: 5))
        XCTAssertEqual(all.detail(at: nil, now: now), total)
        XCTAssertEqual(all.detail(at: all.points[1].id, now: now), all.points[1])
        XCTAssertEqual(all.detail(at: all.points[3].id, now: now), total)
        XCTAssertEqual(all.detail(at: midnight.addingTimeInterval(-3600), now: now), total)
        XCTAssertEqual(filtered.detail(at: nil, now: now),
                       AIActivitySeries.Point(start: span.start, end: span.end, keys: 9, usage: b))
        XCTAssertEqual(filtered.detail(at: midnight, now: now).usage, AIUsage())
        XCTAssertEqual(filtered.points.map(\.keys), all.points.map(\.keys))
        XCTAssertEqual(filtered.keyCount, 9)
        XCTAssertEqual(filtered.points.prefix(3).map(\.keys), [7, 2, 0])
        XCTAssertEqual(filtered.points.prefix(3).map(\.usage), [AIUsage(), b, AIUsage()])
        XCTAssertNil(filtered.points[3].usage)
        XCTAssertNil(filtered.points[3].keys)
    }

    func testHoverPreviewReturnsToTotalsWhenPointerLeavesEitherTrack() {
        let interval = DateInterval(start: midnight, duration: 86_400)
        let now = midnight.addingTimeInterval(4_500)
        let first = AIUsage(calls: 1, input: 14, output: 8, cacheRead: 21)
        let second = AIUsage(calls: 2, input: 35, output: 18, cacheWrite: 7)
        let series = AIActivitySeries(interval: interval, now: now, calendar: calendar,
            keyboard: nil, captureAvailable: false,
            summaries: [.codex: AISourceSummary(fiveMinuteBuckets: [0: [.unknown: first], 3_600_000: [.unknown: second]])], tool: nil, granularity: .hour)
        let size = CGSize(width: 480, height: 184)
        func preview(_ phase: HoverPhase) -> AIUsage? {
            let date = series.hoveredDate(phase, in: size, now: now)
            return series.detail(at: date, now: now).usage
        }
        XCTAssertEqual(preview(.active(CGPoint(x: 19, y: 10))), first)
        XCTAssertEqual(preview(.active(CGPoint(x: 19, y: 77))), first)
        XCTAssertEqual(preview(.active(CGPoint(x: 20, y: 120))), second)
        XCTAssertEqual(preview(.ended), first + second)
        XCTAssertEqual(preview(.active(CGPoint(x: 25, y: 180))), second)
        XCTAssertEqual(preview(.active(CGPoint(x: 25, y: 185))), first + second)
        XCTAssertEqual(preview(.active(CGPoint(x: 50, y: 60))), first + second)
    }

    func testRetainedChartRequiresAccessToFilteredAndDistributionSources() {
        let span = DateInterval(start: midnight, duration: 86_400)
        func series(_ tool: AIHarness?) -> AIActivitySeries {
            AIActivitySeries(interval: span, now: span.end, calendar: calendar,
                             keyboard: nil, captureAvailable: false,
                             summaries: [.codex: AISourceSummary(updated: span.end),
                                         .claude: AISourceSummary(updated: span.end)], tool: tool)
        }
        let filtered = series(.codex)
        XCTAssertTrue(filtered.isAuthorized(by: [.codex, .claude]))
        XCTAssertFalse(filtered.isAuthorized(by: [.codex]))
        XCTAssertFalse(series(.openCode).isAuthorized(by: [.codex, .claude]))
        XCTAssertNotEqual(filtered, series(.claude))
        XCTAssertEqual(filtered, series(.codex))
    }

    func testDayBoundariesUseLocalTimeAndDistinguishMissingFromZero() throws {
        var local = calendar
        local.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 8 * 3_600))
        let start = local.startOfDay(for: midnight)
        let span = DateInterval(start: start, duration: 2 * 86_400)
        let before = AIUsage(calls: 2, output: 18), after = AIUsage(calls: 1, output: 8)
        let day = ActivityDay(date: start, activeMs: 0, fnMs: 0, keyCount: 0, buckets: [])
        func series(_ tool: AIHarness?) -> AIActivitySeries {
            AIActivitySeries(interval: span, now: span.end, calendar: local,
                             keyboard: ActivitySnapshot(days: [day]), captureAvailable: false,
                             summaries: [.codex: AISourceSummary(fiveMinuteBuckets: [56_700_000: [.unknown: before], 57_600_000: [.unknown: after]]),
                                         .kimiCode: AISourceSummary(updated: span.end),
                                         .openCode: AISourceSummary(unavailable: true)], tool: tool, granularity: .day)
        }
        let all = series(nil)
        XCTAssertEqual(all.granularity, .day)
        XCTAssertEqual(all.points.map(\.usage), [before, after])
        XCTAssertNil(all.detail(at: nil, now: span.end).keys)
        XCTAssertNil(series(.openCode).detail(at: nil, now: span.end).usage)
        XCTAssertEqual(series(.kimiCode).detail(at: nil, now: span.end).usage, AIUsage())
    }
}
