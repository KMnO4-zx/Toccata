import Foundation

/// A frozen, local-only report. Keyboard and apps share one committed database
/// read. The AI series uses the same bounds and the authorized local summaries.
struct ActivityShareSnapshot {
    let dates: CalendarDateRange
    let calendar: Calendar
    let activity: ActivitySnapshot
    let apps: [AppRank]
    let series: AIActivitySeries

    var distribution: AppUsageDistribution {
        AppUsageDistribution(apps: apps, capacity: 4)
    }

    /// Clock ticks sit at hour boundaries. Dates sit below their daily bars.
    var axisTicks: [(position: Double, label: String)] {
        if series.granularity != .day {
            let interval = series.interval
            return stride(from: 0, through: 24, by: 6).map { hour in
                // Position clock ticks by elapsed time on 23- and 25-hour days.
                let date = hour == 24 ? interval.end :
                    calendar.date(bySettingHour: hour, minute: 0, second: 0, of: interval.start) ?? interval.start
                return (date.timeIntervalSince(interval.start) / interval.duration, String(format: "%02d:00", hour))
            }
        }
        let count = series.points.count
        guard count > 1 else { return [] }
        let labels = count <= 7 ? count : 5
        return (0..<labels).map { tick in
            let i = Int((Double(tick * (count - 1)) / Double(labels - 1)).rounded())
            let date = calendar.dateComponents([.month, .day], from: series.points[i].start)
            return ((Double(i) + 0.5) / Double(count), "\(date.month ?? 0)/\(date.day ?? 0)")
        }
    }

    var dateLabel: String {
        let first = dateText(dates.start)
        return dates.start == dates.end ? first : "\(first) — \(dateText(dates.end))"
    }

    var filename: String {
        let first = dateText(dates.start)
        let suffix = dates.start == dates.end ? first : "\(first)_\(dateText(dates.end))"
        return L10n.tr("Toccata-活动-\(suffix).png")
    }

    private func dateText(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func load(range: ActivityRange, now: Date = Date(), calendar: Calendar = .current,
                     url: URL = Database.defaultURL, policy: ActivityPolicy = .load(),
                     summaries: [AIHarness: AISourceSummary] = [:]) throws -> Self {
        let interval = range.interval(now: now, calendar: calendar)
        let last = calendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.start
        let dates = CalendarDateRange(start: interval.start, end: last, calendar: calendar)
        let database = try Database(url: url)
        let (activity, apps) = try database.readSnapshot {
            let activity = ActivityRepository(url: url, policy: policy, calendar: calendar)
                .snapshot(range: range, now: now, database: database)
            if let message = activity.errorMessage { throw ActivityShareError.readFailed(message) }
            let apps = try StatsRepository(url: url, policy: policy)
                .topApps(interval: interval, limit: Int.max, now: now, calendar: calendar, database: database)
            return (activity, apps)
        }
        let series = AIActivitySeries(interval: interval, now: now, calendar: calendar,
                                      keyboard: activity, captureAvailable: true,
                                      summaries: summaries, tool: nil,
                                      granularity: dates.start == dates.end ? .quarterHour : .day)
        return Self(dates: dates, calendar: calendar, activity: activity, apps: apps, series: series)
    }
}

enum ActivityShareError: LocalizedError {
    case readFailed(String)
    case renderFailed
    case rangeTooLarge
    case copyFailed

    var errorDescription: String? {
        switch self {
        case .readFailed: return L10n.tr("暂时无法读取活动记录，请稍后重试。")
        case .renderFailed: return L10n.tr("图片生成失败，请重试。")
        case .rangeTooLarge: return L10n.tr("所选时段过长，请缩短范围后再生成图片。")
        case .copyFailed: return L10n.tr("无法写入剪贴板，请重试。")
        }
    }
}
