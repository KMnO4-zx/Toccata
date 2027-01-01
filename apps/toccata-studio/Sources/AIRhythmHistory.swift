import Foundation

extension ActivityRange {
    // Use the selected preset, not just the number of days. On the first
    // Monday of a month Today, This week and This month can all span one day.
    var rhythmGranularity: AITrendGranularity? {
        switch self {
        case .today, .yesterday: return .fiveMinutes
        case .custom(let dates) where dates.start == dates.end: return .fiveMinutes
        case .thisWeek, .lastSevenDays: return .hour
        default: return nil
        }
    }

    func trendSpan(for interval: DateInterval) -> AITrendSpan {
        self == .thisWeek ? .week : AITrendSpan(interval)
    }
}

/// Reuse complete keyboard days across polls and tool changes. AI references
/// always come from the current authorized summaries, never a second log scan.
actor AIRhythmHistory {
    private struct ReferenceKey: Equatable {
        let granularity: AITrendGranularity
        let tool: AIHarness?
        let updates: [AIHarness: Date]
    }

    private var days: [ActivityDay] = []
    private var cachedInterval: DateInterval?
    private var cachedCalendar: Calendar?
    private var cachedReference: (key: ReferenceKey, scale: AIRhythm.Scale)?

    func rhythm(for series: AIActivitySeries, now: Date, calendar: Calendar,
                summaries: [AIHarness: AISourceSummary]) -> AIRhythm {
        let end = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -28, to: end) ?? end
        let interval = DateInterval(start: start, end: end)
        if interval != cachedInterval || calendar != cachedCalendar {
            // The built-in month snapshot uses the daily cache. Custom date
            // ranges are intentionally limited to two weeks in the UI.
            let snapshot = ActivityRepository(calendar: calendar).snapshot(range: .lastThirtyDays, now: now)
            days = snapshot.errorMessage == nil ? snapshot.days.filter { $0.date >= start && $0.date < end } : []
            cachedInterval = snapshot.errorMessage == nil ? interval : nil
            cachedCalendar = calendar
            cachedReference = nil
        }
        let sources = summaries.filter { series.tool == nil || $0.key == series.tool }
        let key = ReferenceKey(granularity: series.granularity, tool: series.tool,
                               updates: sources.compactMapValues(\.updated))
        // An incomplete import can change a source without advancing its timestamp.
        let reusable = sources.values.allSatisfy { !$0.unavailable && $0.updated != nil }
        if reusable, let cachedReference, cachedReference.key == key {
            return AIRhythm(series: series, scale: cachedReference.scale)
        }
        let reference = AIActivitySeries(interval: interval, now: now, calendar: calendar,
            keyboard: ActivitySnapshot(days: days), captureAvailable: true, summaries: sources,
            tool: series.tool, granularity: series.granularity)
        let scale = AIRhythm.Scale(reference.points)
        cachedReference = reusable ? (key, scale) : nil
        return AIRhythm(series: series, scale: scale)
    }
}
