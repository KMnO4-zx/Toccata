import Foundation

/// Inclusive local calendar dates selected in a range calendar.
struct CalendarDateRange: Hashable {
    let start: Date
    let end: Date

    init(start: Date, end: Date, calendar: Calendar = .current) {
        let first = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: end)
        self.start = min(first, last)
        self.end = max(first, last)
    }

    static let maximumCustomDays = 14

    func dayCount(calendar: Calendar = .current) -> Int {
        (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1
    }

    /// Keep an older or programmatically supplied custom range anchored at
    /// its end. Presets and other uses of CalendarDateRange remain unrestricted.
    func limitedCustomRange(calendar: Calendar = .current) -> Self {
        let range = Self(start: start, end: end, calendar: calendar)
        guard range.dayCount(calendar: calendar) > Self.maximumCustomDays else { return range }
        let first = calendar.date(byAdding: .day, value: 1 - Self.maximumCustomDays, to: range.end) ?? range.end
        return Self(start: first, end: range.end, calendar: calendar)
    }

    /// Bounds include the selected first day and exclude midnight after the last.
    /// Compare with `< interval.end`; DateInterval.contains also includes its end.
    func interval(calendar: Calendar = .current) -> DateInterval {
        let first = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: end)
        let nextDay = calendar.date(byAdding: .day, value: 1, to: last) ?? last
        return DateInterval(start: first, end: nextDay)
    }
}
