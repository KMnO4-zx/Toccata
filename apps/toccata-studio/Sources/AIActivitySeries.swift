import Foundation

enum AITrendGranularity: Int {
    case fiveMinutes = 5, quarterHour = 15, hour = 60, threeHours = 180, day = 1440
}

enum AITrendSpan {
    case singleDay, week, longer

    init(_ interval: DateInterval, calendar: Calendar = .current) {
        let days = calendar.dateComponents([.day], from: interval.start, to: interval.end).day ?? 0
        self = days <= 1 ? .singleDay : days <= 7 ? .week : .longer
    }

    var defaultGranularity: AITrendGranularity {
        switch self {
        case .singleDay: return .quarterHour
        case .week: return .hour
        case .longer: return .day
        }
    }

    var options: [AITrendGranularity] {
        switch self {
        case .singleDay: return [.fiveMinutes, .quarterHour, .hour]
        case .week: return [.hour, .threeHours, .day]
        case .longer: return [.day]
        }
    }
}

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

/// Both tracks use the same local time boundaries. A tool filter narrows AI calls only.
struct AIActivitySeries: Equatable {
    struct Point: Identifiable, Equatable {
        let start: Date
        let end: Date
        let keys: Int?
        let usage: AIUsage?
        var id: Date { start }
    }

    let interval: DateInterval
    let tool: AIHarness?
    let span: AITrendSpan
    let granularity: AITrendGranularity
    let points: [Point]
    let completedCount: Int
    /// Column ranges for the local dates on the axis, including short and long DST days.
    let dayColumns: [Range<Int>]
    let byTool: [AIHarness: AIUsage]
    /// Shares within the selected tool (or across all tools) over the entire plotted interval.
    let byModel: [AIModel: AIUsage]
    let totals: AIUsage?
    let keyCount: Int?
    let keyPeak: Int?
    let tokenPeak: Int?

    // The distribution includes all sources even when the trend is filtered.
    func isAuthorized(by enabled: Set<AIHarness>) -> Bool {
        (tool.map(enabled.contains) ?? true) && byTool.keys.allSatisfy(enabled.contains)
    }

    func detail(at selection: Date?, now: Date) -> Point {
        if let selection, selection <= now, let point = points.first(where: { $0.id == selection }) {
            return point
        }
        return Point(start: interval.start, end: interval.end, keys: keyCount, usage: totals)
    }

    init(interval: DateInterval, now: Date, calendar: Calendar = .current,
         keyboard: ActivitySnapshot?, captureAvailable: Bool,
         summaries: [AIHarness: AISourceSummary], tool: AIHarness?,
         granularity requested: AITrendGranularity? = nil) {
        self.interval = interval
        self.tool = tool
        span = AITrendSpan(interval, calendar: calendar)
        let step = requested ?? span.defaultGranularity
        granularity = step
        let sources = summaries.filter { $0.value.updated != nil || !$0.value.fiveMinuteBuckets.isEmpty }
        let canShow = tool.map { sources[$0] != nil } ?? !sources.isEmpty
        var tools = sources.mapValues { _ in AIUsage() }
        var models: [AIModel: AIUsage] = [:]
        let keys = keyboard?.errorMessage == nil ? keyboard?.days ?? [] : []
        let nowMs = ActivityCalculator.milliseconds(now)
        var list: [Point] = []
        var columns: [Range<Int>] = []
        var start = interval.start
        while start < interval.end {
            let dayEnd = min(calendar.dateInterval(of: .day, for: start)?.end ?? interval.end, interval.end)
            let day = keys.first { calendar.isDate($0.date, inSameDayAs: start) }
            let firstColumn = list.count
            var bucket = 0
            while start < dayEnd {
                // Advance by elapsed minutes, then restart at each local midnight.
                let end = step == .day ? dayEnd : min(start.addingTimeInterval(Double(step.rawValue * 60)), dayEnd)
                let from = ActivityCalculator.milliseconds(start)
                let to = ActivityCalculator.milliseconds(end)
                var keyCount: Int?
                if let day, start <= now {
                    switch step {
                    case .day:
                        keyCount = day.keyCount
                    case .fiveMinutes:
                        let index = list.count - firstColumn
                        if let counts = day.fiveMinuteKeyCounts, counts.indices.contains(index) {
                            keyCount = counts[index]
                        }
                    default:
                        var count = 0
                        while bucket < day.buckets.count, day.buckets[bucket].startMs < to {
                            if day.buckets[bucket].startMs >= from { count += day.buckets[bucket].keyCount }
                            bucket += 1
                        }
                        keyCount = count
                    }
                    if !captureAvailable && keyCount == 0 { keyCount = nil }
                }
                var usage = AIUsage()
                if start <= now {
                    for (source, summary) in sources {
                        let selected = tool == nil || source == tool
                        var subtotal = AIUsage()
                        for ms in stride(from: from, to: to, by: Int(AISourceSummary.bucketMs)) {
                            if ms > nowMs { break }
                            guard let rows = summary.fiveMinuteBuckets[ms] else { continue }
                            for (model, row) in rows {
                                subtotal += row
                                if selected { models[model, default: AIUsage()] += row }
                            }
                        }
                        tools[source, default: AIUsage()] += subtotal
                        if selected { usage += subtotal }
                    }
                }
                list.append(Point(start: start, end: end, keys: keyCount,
                                  usage: canShow && start <= now ? usage : nil))
                start = end
            }
            columns.append(firstColumn..<list.count)
        }
        points = list
        completedCount = list.prefix { $0.end <= now }.count
        dayColumns = columns
        byTool = tools
        byModel = models
        totals = canShow ? list.compactMap(\.usage).reduce(AIUsage(), +) : nil
        let known = points.compactMap(\.keys)
        keyCount = known.isEmpty ? nil : known.reduce(0, +)
        keyPeak = known.max()
        tokenPeak = points.compactMap { $0.usage?.totalTokens }.max()
    }
}

/// Token shares use the same denominator and rounding for models and tools.
struct AIUsageDistribution<Key: Hashable>: Equatable {
    struct Segment: Identifiable, Equatable {
        let id: Key
        let usage: AIUsage
        let fraction: Double
        let start: Double
    }

    let totalTokens: Int
    let segments: [Segment]

    init(byTool: [AIHarness: AIUsage]) where Key == AIHarness {
        self.init(byTool, order: AIHarness.allCases)
    }

    init(byModel: [AIModel: AIUsage]) where Key == AIModel {
        self.init(byModel, order: byModel.keys.sorted())
    }

    private init(_ values: [Key: AIUsage], order: [Key]) {
        // Swift's stable sort preserves the supplied order for tied shares.
        let ranked = order.compactMap { key -> (id: Key, usage: AIUsage)? in
            guard let usage = values[key], usage.totalTokens > 0 else { return nil }
            return (key, usage)
        }.sorted { $0.usage.totalTokens > $1.usage.totalTokens }
        let total = ranked.reduce(0) { $0 + $1.usage.totalTokens }
        totalTokens = total
        var offset = 0
        segments = ranked.map { item in
            let start = Double(offset) / Double(total)
            offset += item.usage.totalTokens
            return Segment(id: item.id, usage: item.usage,
                           fraction: Double(item.usage.totalTokens) / Double(total), start: start)
        }
    }
}
