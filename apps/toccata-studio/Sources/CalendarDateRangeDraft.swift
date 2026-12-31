import Foundation

enum CalendarDateSelectionMode: Equatable {
    case range
    case singleDay
}

/// Local-only editing state. Callers commit the selected range only on Apply.
struct CalendarDateRangeDraft: Equatable {
    private(set) var start: Date?
    private(set) var end: Date?
    let selectionMode: CalendarDateSelectionMode

    init(initialRange: CalendarDateRange, referenceDate: Date,
         selectionMode: CalendarDateSelectionMode = .range, calendar: Calendar = .current) {
        self.selectionMode = selectionMode
        let latest = calendar.startOfDay(for: referenceDate)
        let dates = CalendarDateRange(start: min(initialRange.start, latest), end: min(initialRange.end, latest),
                                      calendar: calendar)
        self.start = selectionMode == .singleDay ? dates.end : dates.limitedCustomRange(calendar: calendar).start
        self.end = dates.end
    }

    func selectedRange(calendar: Calendar = .current) -> CalendarDateRange? {
        guard let start, let end else { return nil }
        let range = CalendarDateRange(start: start, end: end, calendar: calendar)
        return range.dayCount(calendar: calendar) <= CalendarDateRange.maximumCustomDays ? range : nil
    }

    var choosingEnd: Bool { start != nil && end == nil }

    mutating func clearSelection() {
        start = nil
        end = nil
    }

    func canSelect(_ date: Date, through referenceDate: Date, calendar: Calendar = .current) -> Bool {
        let day = calendar.startOfDay(for: date)
        guard day <= calendar.startOfDay(for: referenceDate) else { return false }
        guard choosingEnd, let start else { return true }
        // Both endpoints count, including when the second click is earlier.
        let proposed = CalendarDateRange(start: start, end: day, calendar: calendar)
        return proposed.dayCount(calendar: calendar) <= CalendarDateRange.maximumCustomDays
    }

    @discardableResult
    mutating func select(_ date: Date, through referenceDate: Date, calendar: Calendar = .current) -> Bool {
        guard canSelect(date, through: referenceDate, calendar: calendar) else { return false }
        let day = calendar.startOfDay(for: date)

        if selectionMode == .singleDay {
            start = day
            end = day
        } else if choosingEnd, let start {
            let range = CalendarDateRange(start: start, end: day, calendar: calendar)
            self.start = range.start
            end = range.end
        } else {
            start = day
            end = nil
        }
        return true
    }
}
