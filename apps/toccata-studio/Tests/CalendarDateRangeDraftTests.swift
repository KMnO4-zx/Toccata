import Foundation
import XCTest
@testable import toccata_studio

final class CalendarDateRangeDraftTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    private func date(_ day: Int, month: Int = 10, year: Int = 2026, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func range(_ start: Date, _ end: Date) -> CalendarDateRange {
        CalendarDateRange(start: start, end: end, calendar: calendar)
    }

    func testRangeCannotBeAppliedUntilTheSecondClickAndCanSelectOneDay() {
        var draft = CalendarDateRangeDraft(initialRange: range(date(19), date(25)),
                                          referenceDate: date(26), calendar: calendar)
        XCTAssertNotNil(draft.selectedRange(calendar: calendar))
        XCTAssertTrue(draft.select(date(20, hour: 18), through: date(26), calendar: calendar))
        XCTAssertEqual(draft.start, date(20, hour: 0))
        XCTAssertNil(draft.end)
        XCTAssertNil(draft.selectedRange(calendar: calendar))

        XCTAssertTrue(draft.select(date(20), through: date(26), calendar: calendar))
        XCTAssertEqual(draft.selectedRange(calendar: calendar), range(date(20), date(20)))

        draft.select(date(22), through: date(26), calendar: calendar)
        XCTAssertEqual(draft.start, date(22, hour: 0))
        XCTAssertNil(draft.end, "A new click after a complete range starts a fresh selection")
    }

    func testEarlierSecondClickNormalizesRangeAcrossMonthAndYear() {
        let reference = date(20, month: 1, year: 2027)
        var draft = CalendarDateRangeDraft(initialRange: range(reference, reference),
                                          referenceDate: reference, calendar: calendar)
        draft.select(date(5, month: 1, year: 2027), through: reference, calendar: calendar)
        draft.select(date(28, month: 12), through: reference, calendar: calendar)
        XCTAssertEqual(draft.selectedRange(calendar: calendar),
                       range(date(28, month: 12), date(5, month: 1, year: 2027)))
    }

    func testSingleDayIsImmediatelyCompleteAfterEachClick() {
        var draft = CalendarDateRangeDraft(initialRange: range(date(19), date(25)),
                                          referenceDate: date(26), selectionMode: .singleDay, calendar: calendar)
        XCTAssertEqual(draft.selectedRange(calendar: calendar), range(date(25), date(25)))
        draft.select(date(15), through: date(26), calendar: calendar)
        XCTAssertEqual(draft.selectedRange(calendar: calendar), range(date(15), date(15)))
        draft.select(date(26, hour: 23), through: date(26), calendar: calendar)
        XCTAssertEqual(draft.selectedRange(calendar: calendar), range(date(26), date(26)))
    }

    func testFutureDayLeavesCompleteAndPartialSelectionsUnchanged() {
        for mode in [CalendarDateSelectionMode.range, .singleDay] {
            var draft = CalendarDateRangeDraft(initialRange: range(date(19), date(25)),
                                              referenceDate: date(26), selectionMode: mode, calendar: calendar)
            let complete = draft
            XCTAssertFalse(draft.select(date(27), through: date(26), calendar: calendar))
            XCTAssertEqual(draft, complete)

            draft.select(date(20), through: date(26), calendar: calendar)
            let selected = draft
            XCTAssertFalse(draft.select(date(27), through: date(26), calendar: calendar))
            XCTAssertEqual(draft, selected)
        }
    }

    func testInitialRangeClampsFutureEndpointsToTheCurrentLocalDay() {
        let reference = date(26, hour: 1)
        let partlyFuture = CalendarDateRangeDraft(initialRange: range(date(20), date(30)),
                                                 referenceDate: reference, calendar: calendar)
        XCTAssertEqual(partlyFuture.selectedRange(calendar: calendar), range(date(20), date(26)))
        let entirelyFuture = CalendarDateRangeDraft(initialRange: range(date(29), date(30)),
                                                   referenceDate: reference, calendar: calendar)
        XCTAssertEqual(entirelyFuture.selectedRange(calendar: calendar), range(date(26), date(26)))
    }

    func testFreshDraftRestoresCommittedRangeAfterAnAbandonedSelection() {
        let committed = range(date(19), date(25))
        var abandoned = CalendarDateRangeDraft(initialRange: committed,
                                              referenceDate: date(26), calendar: calendar)
        abandoned.select(date(3), through: date(26), calendar: calendar)
        XCTAssertNil(abandoned.selectedRange(calendar: calendar))
        let reopened = CalendarDateRangeDraft(initialRange: committed,
                                             referenceDate: date(26), calendar: calendar)
        XCTAssertEqual(reopened.selectedRange(calendar: calendar), committed)
    }

    func testFourteenDaysInclusiveInEitherDirectionAcrossNewYear() {
        let reference = date(31, month: 1, year: 2027)
        let first = date(25, month: 12, hour: 23)
        let last = date(7, month: 1, year: 2027, hour: 1)
        for (anchor, valid, tooFar) in [(first, last, date(8, month: 1, year: 2027)),
                                        (last, first, date(24, month: 12))] {
            var draft = CalendarDateRangeDraft(initialRange: range(reference, reference),
                                               referenceDate: reference, calendar: calendar)
            XCTAssertTrue(draft.select(anchor, through: reference, calendar: calendar))
            let pending = draft
            XCTAssertFalse(draft.canSelect(tooFar, through: reference, calendar: calendar))
            XCTAssertFalse(draft.select(tooFar, through: reference, calendar: calendar))
            XCTAssertEqual(draft, pending)
            XCTAssertNil(draft.selectedRange(calendar: calendar))
            XCTAssertTrue(draft.canSelect(valid, through: reference, calendar: calendar))
            XCTAssertTrue(draft.select(valid, through: reference, calendar: calendar))
            XCTAssertEqual(draft.selectedRange(calendar: calendar), range(first, last))
            XCTAssertTrue(draft.canSelect(reference, through: reference, calendar: calendar))
        }
    }

    func testResetAllowsAnUnrelatedStartDateWithoutApplyingAPartialRange() {
        let reference = date(30)
        var draft = CalendarDateRangeDraft(initialRange: range(date(24), reference),
                                           referenceDate: reference, calendar: calendar)
        XCTAssertTrue(draft.select(date(1), through: reference, calendar: calendar))
        XCTAssertFalse(draft.canSelect(date(30), through: reference, calendar: calendar))
        draft.clearSelection()
        XCTAssertFalse(draft.choosingEnd)
        XCTAssertNil(draft.selectedRange(calendar: calendar))
        XCTAssertTrue(draft.select(date(30), through: reference, calendar: calendar))
        XCTAssertTrue(draft.choosingEnd)
        XCTAssertTrue(draft.select(date(17), through: reference, calendar: calendar))
        XCTAssertEqual(draft.selectedRange(calendar: calendar), range(date(17), date(30)))
    }

    func testDayLimitUsesLocalDatesAcrossBothDaylightSavingChanges() throws {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        for (month, hours) in [(3, 335), (11, 337)] {
            func day(_ number: Int) throws -> Date {
                try XCTUnwrap(local.date(from: DateComponents(year: 2026, month: month, day: number)))
            }
            let first = try day(1)
            let reference = try day(20)
            var draft = CalendarDateRangeDraft(
                initialRange: CalendarDateRange(start: first, end: first, calendar: local),
                referenceDate: reference, calendar: local
            )
            XCTAssertTrue(draft.select(first, through: reference, calendar: local))
            XCTAssertFalse(draft.select(try day(15), through: reference, calendar: local))
            XCTAssertTrue(draft.select(try day(14), through: reference, calendar: local))
            let selected = try XCTUnwrap(draft.selectedRange(calendar: local))
            XCTAssertEqual(selected.interval(calendar: local).duration, Double(hours * 3600))
        }
    }

    func testOversizedInitialRangeKeepsFourteenDaysEndingOnLastAvailableDate() {
        let reference = date(26)
        for (end, expected) in [(date(24), range(date(11), date(24))),
                                (date(31), range(date(13), reference))] {
            let draft = CalendarDateRangeDraft(initialRange: range(date(1), end),
                                               referenceDate: reference, calendar: calendar)
            XCTAssertEqual(draft.selectedRange(calendar: calendar), expected)
        }
    }

    func testActivityAndReviewAlsoLimitProgrammaticallySuppliedCustomDates() {
        let input = range(date(1), date(24))
        let expected = range(date(11), date(24))
        XCTAssertEqual(ActivityRange.custom(input).interval(now: date(26), calendar: calendar),
                       expected.interval(calendar: calendar))
        XCTAssertEqual(TaskReviewRange.custom(input).dateRange(relativeTo: date(26), calendar: calendar),
                       expected)
    }

    func testSingleDayPickerAndThirtyDayPresetKeepTheirOriginalBounds() {
        let reference = date(30)
        var draft = CalendarDateRangeDraft(initialRange: range(date(1), reference),
                                           referenceDate: reference, selectionMode: .singleDay, calendar: calendar)
        XCTAssertEqual(draft.selectedRange(calendar: calendar), range(reference, reference))
        XCTAssertTrue(draft.select(date(1), through: reference, calendar: calendar))
        XCTAssertEqual(draft.selectedRange(calendar: calendar), range(date(1), date(1)))
        XCTAssertEqual(TimeRange.month.interval(now: reference, calendar: calendar),
                       DateInterval(start: date(1, hour: 0), end: date(31, hour: 0)))
    }
}
