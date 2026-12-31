import Foundation

enum CalendarHeatmapPeriod: Hashable {
    case rollingYear
    case year(Int)
}

/// Local Gregorian days use the same keys as StatsRepository.dailyCounts().
struct CalendarHeatmapData: Equatable {
    struct Day: Equatable {
        let date: Date
        let dateKey: String
        let month: Int
        let count: Int
        let isToday: Bool
        let isFuture: Bool
    }

    let period: CalendarHeatmapPeriod
    let years: [Int]
    let days: [Day]
    let firstWeekday: Int
    let weekCount: Int
    let elapsedDays: Int
    let scale: CalendarHeatmapScale
    private let counts: [String: Int]
    private let today: Date
    private let timeZone: TimeZone

    init(counts: [String: Int], period: CalendarHeatmapPeriod = .rollingYear,
         now: Date = Date(), timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.startOfDay(for: now)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"

        self.counts = counts
        self.today = today
        self.timeZone = timeZone
        self.period = period
        let todayKey = formatter.string(from: today)
        var years: Set<Int> = [calendar.component(.year, from: today)]
        for (key, count) in counts where count > 0 && key <= todayKey {
            if let year = Int(key.prefix(4)), year > 0 { years.insert(year) }
        }
        self.years = years.sorted(by: >)

        let start: Date
        let end: Date
        switch period {
        case .rollingYear:
            // Include today and exclude the anniversary a year ago, even
            // across leap years. Week alignment must not change the totals.
            let anniversary = calendar.date(byAdding: .year, value: -1, to: today)!
            start = calendar.date(byAdding: .day, value: 1, to: anniversary)!
            end = calendar.date(byAdding: .day, value: 1, to: today)!
        case .year(let year):
            start = calendar.date(from: DateComponents(year: year, month: 1, day: 1))!
            end = calendar.date(byAdding: .year, value: 1, to: start)!
        }

        let dayCount = calendar.dateComponents([.day], from: start, to: end).day!
        firstWeekday = (calendar.component(.weekday, from: start) + 5) % 7
        weekCount = (firstWeekday + dayCount + 6) / 7
        days = (0..<dayCount).map { offset in
            let date = calendar.date(byAdding: .day, value: offset, to: start)!
            let key = formatter.string(from: date)
            return Day(date: date, dateKey: key, month: calendar.component(.month, from: date),
                       count: date > today ? 0 : max(0, counts[key] ?? 0),
                       isToday: date == today, isFuture: date > today)
        }
        elapsedDays = days.firstIndex(where: \.isFuture) ?? dayCount
        scale = CalendarHeatmapScale(counts: days.map(\.count))
    }

    func isCurrent(now: Date = Date(), timeZone: TimeZone = .current) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return timeZone == self.timeZone && calendar.isDate(now, inSameDayAs: today)
    }

    /// Most live notifications do not change the per-day totals. Keep the
    /// existing dates and quartiles unless the local calendar also changed.
    func refreshed(counts: [String: Int], now: Date = Date(), timeZone: TimeZone = .current) -> Self {
        if isCurrent(now: now, timeZone: timeZone), counts == self.counts { return self }
        return Self(counts: counts, period: period, now: now, timeZone: timeZone)
    }

    /// Reuse the daily totals when switching years, without a database round trip.
    func selecting(_ period: CalendarHeatmapPeriod) -> Self {
        guard period != self.period else { return self }
        return Self(counts: counts, period: period, now: today, timeZone: timeZone)
    }

    /// Reopen on the selected day when a historical date is outside the rolling window.
    func periodForOpening(selectedDay: Date?) -> CalendarHeatmapPeriod {
        guard let selectedDay, let start = days.first?.date, selectedDay < start else { return .rollingYear }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let year = calendar.component(.year, from: selectedDay)
        return years.contains(year) ? .year(year) : .rollingYear
    }

    /// Arrow keys follow the heatmap geometry. Never land in padding or a future cell.
    func movedDay(from date: Date?, by step: Int) -> Date? {
        guard elapsedDays > 0 else { return nil }
        guard let index = days.firstIndex(where: { $0.date == date }), index < elapsedDays else {
            return days[elapsedDays - 1].date
        }
        let next = index + step
        return days[(0..<elapsedDays).contains(next) ? next : index].date
    }

    /// A partial week can contain the start of two displayed months. Prefer
    /// the new one and allow enough room for a short label at either edge.
    var monthStarts: [(column: Int, month: Int)] {
        var labels: [(column: Int, month: Int)] = []
        for index in days.indices where index == 0 || days[index].month != days[index - 1].month {
            let column = (firstWeekday + index) / 7
            if column >= weekCount - 1 { break }
            if column < 2 { labels.removeAll() }
            labels.append((column, days[index].month))
        }
        return labels
    }
}

/// Zero is reserved for empty days. Rank only active days so long gaps and
/// exceptionally busy days cannot compress the rest of the scale.
struct CalendarHeatmapScale: Equatable {
    let activeDays: Int
    let totalCount: Int
    private let levels: [Int: Int]

    init(counts: [Int]) {
        let sorted = counts.filter { $0 > 0 }.sorted()
        activeDays = sorted.count
        totalCount = sorted.reduce(0, +)
        var levels: [Int: Int] = [:]
        var start = 0
        while start < sorted.count {
            let count = sorted[start]
            var end = start + 1
            while end < sorted.count && sorted[end] == count { end += 1 }
            // Use the middle rank of a tie, keeping equal counts the same
            // color even when the group straddles a quartile boundary.
            let midpoint = Double(start + end - 1) / 2
            let rank = midpoint / Double(max(1, sorted.count - 1))
            levels[count] = start == 0 && end == sorted.count ? 2 : min(4, 1 + Int(rank * 4))
            start = end
        }
        self.levels = levels
    }

    func level(for count: Int) -> Int {
        levels[count] ?? 0
    }
}
