import SwiftUI
import XCTest
@testable import toccata_studio

final class CalendarHeatmapTests: XCTestCase {
    func testBusyDaysStillSpanAllFourColorsWithGapsAndAnOutlier() {
        let counts = [10_000, 11_000, 12_000, 13_000, 14_000, 15_000, 16_000, 1_000_000]
        let scale = CalendarHeatmapScale(counts: Array(counts.reversed()) + Array(repeating: 0, count: 300))
        XCTAssertEqual(counts.map(scale.level), [1, 1, 2, 2, 3, 3, 4, 4])
        XCTAssertEqual(scale.level(for: 0), 0)
        XCTAssertEqual(scale.activeDays, counts.count)
        XCTAssertEqual(scale.totalCount, counts.reduce(0, +))
    }

    func testTiesUseOneColorAcrossQuartileBoundaries() {
        let counts = [1, 2, 2, 3, 4, 5, 5, 6]
        let scale = CalendarHeatmapScale(counts: counts)
        XCTAssertEqual(counts.map(scale.level), [1, 1, 1, 2, 3, 4, 4, 4])
        XCTAssertEqual(CalendarHeatmapScale(counts: [1, 2]).level(for: 1), 1)
        XCTAssertEqual(CalendarHeatmapScale(counts: [1, 2]).level(for: 2), 4)
    }

    func testEmptyAndUniformDataDoNotImplyPeakActivity() {
        let empty = CalendarHeatmapScale(counts: [0, -2, 0])
        XCTAssertEqual(empty.totalCount, 0)
        XCTAssertEqual(empty.activeDays, 0)
        XCTAssertEqual(empty.level(for: 0), 0)
        for counts in [[45], [0, 45, 45, 0, 45]] {
            XCTAssertEqual(CalendarHeatmapScale(counts: counts).level(for: 45), 2)
        }
    }

    func testRollingYearAdvancesOneDayAtLocalNewYear() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let midnight = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-31T16:00:00Z"))
        let counts = ["2026-01-01": 1, "2026-01-02": 2, "2026-12-31": 3, "2027-01-01": 4]
        let before = CalendarHeatmapData(counts: counts, now: midnight.addingTimeInterval(-1), timeZone: zone)
        let after = CalendarHeatmapData(counts: counts, now: midnight, timeZone: zone)
        XCTAssertEqual(before.days.first?.dateKey, "2026-01-01")
        XCTAssertEqual(before.days.last?.dateKey, "2026-12-31")
        XCTAssertEqual(before.years, [2026])
        XCTAssertEqual(after.days.count, 365)
        XCTAssertEqual(after.firstWeekday, 4)
        XCTAssertEqual(after.weekCount, 53)
        XCTAssertEqual(after.days.first?.dateKey, "2026-01-02")
        XCTAssertEqual(after.days.suffix(2).map(\.count), [3, 4])
        XCTAssertEqual(after.days.filter(\.isToday).map(\.dateKey), ["2027-01-01"])
        XCTAssertEqual(after.years, [2027, 2026])
    }

    func testSelectedYearUsesItsOwnTotalsAndColorScale() throws {
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-01T09:00:00Z"))
        let counts = [
            "2025-12-31": 100, "2026-01-01": 1, "2026-01-02": 2, "2026-07-06": 4,
            "2026-12-31": 8, "2027-01-01": 16, "2027-01-02": 100
        ]
        let rolling = CalendarHeatmapData(counts: counts, now: now, timeZone: zone)
        let past = CalendarHeatmapData(counts: counts, period: .year(2026), now: now, timeZone: zone)
        let current = CalendarHeatmapData(counts: counts, period: .year(2027), now: now, timeZone: zone)
        XCTAssertEqual(past.days.first?.dateKey, "2026-01-01")
        XCTAssertEqual(past.days.last?.dateKey, "2026-12-31")
        XCTAssertFalse(past.days.contains { $0.isToday || $0.isFuture })
        let pastScale = CalendarHeatmapScale(counts: past.days.map(\.count))
        let rollingScale = CalendarHeatmapScale(counts: rolling.days.map(\.count))
        XCTAssertEqual(pastScale.totalCount, 15)
        XCTAssertEqual(rollingScale.totalCount, 30)
        XCTAssertEqual(pastScale.level(for: 4), 3)
        XCTAssertEqual(rollingScale.level(for: 4), 2)
        XCTAssertEqual(current.days.first?.isToday, true)
        XCTAssertEqual(current.days.last?.dateKey, "2027-12-31")
        XCTAssertTrue(current.days.dropFirst().allSatisfy { $0.isFuture && $0.count == 0 })
        XCTAssertEqual(CalendarHeatmapScale(counts: current.days.map(\.count)).totalCount, 16)
    }

    func testRefreshingCalendarPreservesPeriodButUpdatesDaysAndColorScale() throws {
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-01-01T12:00:00Z"))
        let counts = ["2026-01-01": 10, "2026-01-02": 20]
        let data = CalendarHeatmapData(counts: counts, period: .year(2026), now: now, timeZone: zone)
        XCTAssertTrue(data.isCurrent(now: now.addingTimeInterval(60), timeZone: zone))
        XCTAssertFalse(data.isCurrent(now: now.addingTimeInterval(86_400), timeZone: zone))
        XCTAssertFalse(data.isCurrent(now: now, timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 3600))))
        XCTAssertEqual(data.refreshed(counts: counts, now: now, timeZone: zone), data)
        XCTAssertEqual(data.scale.totalCount, 10)
        let changed = data.refreshed(counts: ["2026-01-01": 15], now: now, timeZone: zone)
        XCTAssertEqual(changed.scale.totalCount, 15)
        let next = data.refreshed(counts: counts, now: now.addingTimeInterval(86_400), timeZone: zone)
        XCTAssertEqual(next.period, data.period)
        XCTAssertEqual(next.elapsedDays, 2)
        XCTAssertEqual(next.scale.totalCount, 30)
        XCTAssertEqual(next.scale.level(for: 20), 4)
    }

    func testYearMenuIncludesCurrentYearAndOnlyPastYearsWithActivity() throws {
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-01T00:00:00Z"))
        let history = CalendarHeatmapData(counts: [
            "2022-05-01": 1, "2024-02-29": 0, "2025-01-01": 2, "2025-12-31": 3, "2028-01-01": 4
        ], now: now, timeZone: zone)
        XCTAssertEqual(history.years, [2027, 2025, 2022])
        XCTAssertEqual(CalendarHeatmapData(counts: [:], now: now, timeZone: zone).years, [2027])
    }

    func testRollingYearIncludesLeapDayUntilMarchFirst() throws {
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2025-02-28T00:00:00Z"))
        let counts = ["2024-02-28": 1, "2024-02-29": 2, "2024-03-01": 3]
        let february = CalendarHeatmapData(counts: counts, now: now, timeZone: zone)
        let march = CalendarHeatmapData(counts: counts, now: now.addingTimeInterval(86_400), timeZone: zone)
        XCTAssertEqual(february.days.count, 366)
        XCTAssertEqual(february.days.first?.dateKey, "2024-02-29")
        let leapDay = try XCTUnwrap(february.days.first?.date)
        let onLeapDay = CalendarHeatmapData(counts: counts, now: leapDay, timeZone: zone)
        XCTAssertEqual(onLeapDay.days.first?.dateKey, "2023-03-01")
        XCTAssertEqual(onLeapDay.days.last?.dateKey, "2024-02-29")
        XCTAssertEqual(onLeapDay.days.count, 366)
        XCTAssertEqual(march.days.count, 365)
        XCTAssertEqual(march.days.first?.dateKey, "2024-03-02")
    }

    func testLeapYearBeginningOnSundayNeedsA54thColumn() throws {
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-01T00:00:00Z"))
        let year = CalendarHeatmapData(counts: ["2012-12-31": 42], period: .year(2012), now: now, timeZone: zone)
        XCTAssertEqual(year.days.count, 366)
        XCTAssertEqual(year.firstWeekday, 6)
        XCTAssertEqual(year.weekCount, 54)
        XCTAssertEqual(year.days.last?.count, 42)
    }

    func testDaysStayAlignedAcrossDaylightSaving() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-09T09:00:00Z"))
        let history = CalendarHeatmapData(counts: [
            "2026-03-07": 1, "2026-03-08": 2, "2026-03-09": 3
        ], now: now, timeZone: zone)
        XCTAssertEqual(history.days.suffix(3).map(\.count), [1, 2, 3])
        XCTAssertEqual(history.days.first?.dateKey, "2025-03-10")
        XCTAssertEqual(history.days.count, 365)
    }

    func testNewYearSelectionAlignsWeekdaysAndExcludesPaddingAndFutureDays() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-01T10:00:00Z"))
        let rolling = CalendarHeatmapData(counts: ["2026-12-31": 3], now: now,
                                          timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 0)))
        let current = rolling.selecting(.year(2027))
        XCTAssertEqual(current.elapsedDays, 1)
        XCTAssertEqual(current.monthStarts.map(\.month), Array(1...12))
        XCTAssertEqual(current.monthStarts.first?.column, 0)
        XCTAssertEqual(current.firstWeekday, 4)
        let layout = CalendarHeatmapLayout(width: 848, weeks: current.weekCount)
        func hit(_ cell: Int) -> Int? {
            layout.index(at: layout.center(for: cell), dayCount: current.elapsedDays,
                         firstWeekday: current.firstWeekday)
        }
        XCTAssertNil(hit(3)) // Thursday belongs to the previous year.
        XCTAssertEqual(hit(4), 0)
        XCTAssertNil(hit(5)) // Saturday has not arrived.
        let past = current.selecting(.year(2026))
        XCTAssertEqual(past.elapsedDays, 365)
        XCTAssertEqual(past.selecting(.rollingYear), rolling)
    }

    func testSelectedDayOutsideRollingWindowReopensItsLocalYear() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2024-12-31T16:00:00Z"))
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-04T09:00:00Z"))
        let data = CalendarHeatmapData(counts: ["2025-05-01": 12], now: now, timeZone: zone)
        XCTAssertEqual(data.periodForOpening(selectedDay: start), .year(2025))
        XCTAssertEqual(data.periodForOpening(selectedDay: data.days.first?.date), .rollingYear)
        XCTAssertEqual(data.periodForOpening(selectedDay: nil), .rollingYear)
    }

    func testArrowSelectionIncludesEmptyCellsAndSkipsFutureDatesAndPadding() throws {
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-09T09:00:00Z"))
        let data = CalendarHeatmapData(counts: [:], period: .year(2027), now: now, timeZone: zone)
        let first = data.days[0].date, last = data.days[8].date
        XCTAssertEqual(data.movedDay(from: nil, by: -1), last)
        XCTAssertEqual(data.movedDay(from: last, by: -7), data.days[1].date)
        XCTAssertEqual(data.movedDay(from: first, by: 1), data.days[1].date)
        XCTAssertEqual(data.movedDay(from: first, by: -1), first)
        XCTAssertEqual(data.movedDay(from: last, by: 1), last)
        XCTAssertEqual(data.movedDay(from: last, by: 7), last)
    }

    func testTooltipAndHitTestingStayWithinWideAndNarrowGrids() {
        for weeks in [53, 54] {
            for width: CGFloat in [530, 595, 690, 910, 990] {
                let layout = CalendarHeatmapLayout(width: width, weeks: weeks)
                let grid = CGRect(x: 0, y: 0, width: width, height: width / CGFloat(weeks) * 7)
                let dayCount = weeks * 7 - 3
                for index in 0..<dayCount {
                    let center = layout.center(for: index)
                    XCTAssertEqual(layout.index(at: center, dayCount: dayCount), index)
                    let tooltip = layout.tooltipFrame(for: index)
                    XCTAssertTrue(grid.contains(tooltip))
                    let cell = CGRect(origin: center, size: .zero).insetBy(dx: -layout.size / 2, dy: -layout.size / 2)
                    XCTAssertFalse(cell.intersects(tooltip))
                }
                XCTAssertNil(layout.index(at: layout.center(for: dayCount), dayCount: dayCount))
                XCTAssertNil(layout.index(at: CGPoint(x: width, y: 0), dayCount: dayCount))
            }
        }
    }
}

@MainActor
final class CalendarHeatmapInteractionTests: XCTestCase {
    func testFirstClickSelectsAnEmptyDayButDraggingAndFutureDaysDoNotSelect() async throws {
        _ = NSApplication.shared
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-04-02T10:00:00Z"))
        let data = CalendarHeatmapData(counts: [:], period: .year(2026), now: now)
        var picked: [Date] = []
        let layout = CalendarHeatmapLayout(width: CGFloat(data.weekCount) * 13, weeks: data.weekCount)
        let grid = CalendarHeatmapGrid(isActive: true, data: data,
            colors: Array(repeating: .gray, count: 5), language: .simplifiedChinese, selectedDay: nil, keyboardDay: .constant(nil),
            onSelectDay: { picked.append($0) })
        let host = NSHostingView(rootView: grid)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: layout.width + 30, height: 13 * 7 + 16),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(nanoseconds: 150_000_000)
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)

        func send(_ type: NSEvent.EventType, day: Int) throws {
            let center = layout.center(for: day + data.firstWeekday)
            let y = center.y + 16
            let point = NSPoint(x: center.x + 30, y: host.isFlipped ? y : host.bounds.height - y)
            let location = host.convert(point, to: nil)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: type == .leftMouseDown ? 1 : 2, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            if type == .leftMouseDown {
                let hit = try XCTUnwrap(host.hitTest(host.convert(point, to: host.superview)))
                XCTAssertTrue(hit.acceptsFirstMouse(for: event))
            }
            window.sendEvent(event)
        }

        try send(.leftMouseDown, day: 23)
        try send(.leftMouseUp, day: 23)
        try send(.leftMouseDown, day: 24)
        try send(.leftMouseUp, day: 25)
        try send(.leftMouseDown, day: data.elapsedDays)
        try send(.leftMouseUp, day: data.elapsedDays)
        XCTAssertEqual(picked, [data.days[23].date])
    }
}
