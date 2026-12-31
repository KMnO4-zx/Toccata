import SwiftUI
import XCTest
@testable import toccata_studio

final class AITrendTests: XCTestCase {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    func testSingleDayZoomUsesRecordedFiveMinuteBoundariesForBothTracks() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let locations = AISourceLocations(home: home, environment: [:])
        let folder = try XCTUnwrap(locations.roots(.kimiCode).first)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let stamps: [Int64] = [299_999, 300_000, 900_000, 1_200_000]
        let rows = stamps.enumerated().map { i, stamp in
            #"{"type":"usage.record","time":\#(stamp),"usage":{"inputOther":1,"output":\#(i + 1)}}"#
        }
        try Data(rows.joined(separator: "\n").utf8).write(to: folder.appendingPathComponent("wire.jsonl"))
        let index = AIUsageIndex(locations: locations, directory: home.appendingPathComponent("cache"))
        let usage = try await index.refresh(.kimiCode)
        let now = Date(timeIntervalSince1970: 960)
        let keys = ActivityCalculator.snapshot(events: stamps.map { ActivityKeyEvent(timestampMs: $0, keycode: 0, kind: 0) },
                                               range: .today, now: now, calendar: utc)
        func series(_ step: AITrendGranularity? = nil) -> AIActivitySeries {
            AIActivitySeries(interval: ActivityRange.today.interval(now: now, calendar: utc), now: now, calendar: utc,
                             keyboard: keys, captureAvailable: true, summaries: [.kimiCode: usage], tool: nil, granularity: step)
        }
        let quarter = series(), fine = series(.fiveMinutes)
        XCTAssertEqual(quarter.granularity, .quarterHour)
        XCTAssertEqual(quarter.points.count, 96)
        XCTAssertEqual(quarter.points.prefix(3).map(\.keys), [2, 1, nil])
        XCTAssertEqual(quarter.points.prefix(3).map { $0.usage?.output }, [3, 3, nil])
        XCTAssertEqual(fine.points.count, 288)
        XCTAssertEqual(fine.points.prefix(5).map(\.keys), [1, 1, 0, 1, nil])
        XCTAssertEqual(fine.points.prefix(5).map { $0.usage?.output }, [1, 2, 0, 3, nil])
        XCTAssertEqual(fine.keyCount, quarter.keyCount)
        XCTAssertEqual(fine.totals, quarter.totals)
        XCTAssertEqual(quarter.totals, series(.hour).totals)
        let size = CGSize(width: 576, height: 184)
        XCTAssertEqual(fine.hoveredDate(.active(CGPoint(x: 2, y: 115)), in: size, now: now), fine.points[1].start)
        XCTAssertNil(fine.hoveredDate(.active(CGPoint(x: 8, y: 30)), in: size, now: now))
    }

    func testWeeklyZoomKeepsMidnightAndFilteredTotalsAligned() {
        let now = Date(timeIntervalSince1970: 6 * 86_400 + 3_600)
        let interval = ActivityRange.lastSevenDays.interval(now: now, calendar: utc)
        let stamps: [Int64] = [86_399_999, 86_400_000]
        let events = stamps.map { ActivityKeyEvent(timestampMs: $0, keycode: 0, kind: 0) }
        let keys = ActivityCalculator.snapshot(events: events, range: .lastSevenDays, now: now, calendar: utc)
        let a = AIUsage(calls: 1, output: 17), b = AIUsage(calls: 1, cacheRead: 45)
        let sources: [AIHarness: AISourceSummary] = [
            .codex: AISourceSummary(fiveMinuteBuckets: [86_100_000: [.unknown: a], 86_400_000: [.unknown: b]]),
            .claude: AISourceSummary(fiveMinuteBuckets: [86_400_000: [.unknown: a]])
        ]
        func series(_ step: AITrendGranularity? = nil) -> AIActivitySeries {
            AIActivitySeries(interval: interval, now: now, calendar: utc, keyboard: keys,
                             captureAvailable: true, summaries: sources, tool: .codex, granularity: step)
        }
        let hourly = series()
        XCTAssertEqual(hourly.granularity, .hour)
        XCTAssertEqual(hourly.points.count, 168)
        XCTAssertEqual(hourly.points[23...24].map(\.usage), [a, b])
        XCTAssertEqual(hourly.points[23...24].map(\.keys), [1, 1])
        XCTAssertEqual(hourly.byTool[.claude], a)
        XCTAssertEqual(hourly.totals, a + b)
        for (step, count) in [(AITrendGranularity.threeHours, 56), (.day, 7)] {
            let other = series(step)
            XCTAssertEqual(other.points.count, count)
            XCTAssertEqual(other.byTool, hourly.byTool)
            XCTAssertEqual(other.detail(at: nil, now: now), hourly.detail(at: nil, now: now))
        }
    }

    func testDSTWeeksKeepShortAndLongDaysAndRestartAtLocalMidnight() throws {
        var calendar = utc
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        for (month, monday, hours) in [(3, 9, 23), (11, 2, 25)] {
            let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: monday, hour: 12)))
            func series(_ range: ActivityRange, _ step: AITrendGranularity? = nil) -> AIActivitySeries {
                AIActivitySeries(interval: range.interval(now: now, calendar: calendar), now: now, calendar: calendar,
                                 keyboard: nil, captureAvailable: false, summaries: [:], tool: nil, granularity: step)
            }
            let day = series(.yesterday), week = series(.lastSevenDays)
            XCTAssertEqual(day.points.count, hours * 4)
            XCTAssertEqual(week.dayColumns.map(\.count), [24, 24, 24, 24, 24, hours, 24])
            XCTAssertNil(week.points[0].keys)
            XCTAssertNil(week.points[0].usage)
            let grouped = series(.lastSevenDays, .threeHours)
            let mondayStart = grouped.dayColumns[6].lowerBound
            XCTAssertEqual(grouped.points[mondayStart].start, calendar.startOfDay(for: now))
            XCTAssertEqual(grouped.points[mondayStart - 1].end, grouped.points[mondayStart].start)
        }
    }
}
