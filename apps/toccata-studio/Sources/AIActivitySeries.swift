import Foundation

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
    let hourly: Bool
    let points: [Point]
    let byTool: [AIHarness: AIUsage]
    let totals: AIUsage?
    let keyCount: Int?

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
         summaries: [AIHarness: AISourceSummary], tool: AIHarness?) {
        self.interval = interval
        self.tool = tool
        let single = calendar.isDate(interval.start, inSameDayAs: interval.end.addingTimeInterval(-1))
        hourly = single
        let sources = summaries.filter { $0.value.updated != nil || !$0.value.quarters.isEmpty }
        let canShow = tool.map { sources[$0] != nil } ?? !sources.isEmpty
        var tools = sources.mapValues { _ in AIUsage() }
        let keys = keyboard?.errorMessage == nil ? keyboard?.days ?? [] : []
        let nowMs = ActivityCalculator.milliseconds(now)
        var list: [Point] = []
        var start = interval.start
        while start < interval.end {
            // Advance by elapsed hours to keep both instances of a repeated DST hour.
            let next = single ? start.addingTimeInterval(3600) :
                calendar.date(byAdding: .day, value: 1, to: start) ?? interval.end
            let end = min(next, interval.end)
            let from = ActivityCalculator.milliseconds(start)
            let to = ActivityCalculator.milliseconds(end)
            let day = keys.first { calendar.isDate($0.date, inSameDayAs: start) }
            var keyCount = day.map { day in
                single ? day.buckets.reduce(0) { count, bucket in
                    count + (bucket.startMs >= from && bucket.startMs < to ? bucket.keyCount : 0)
                } : day.keyCount
            }
            if start > now || (!captureAvailable && keyCount == 0) { keyCount = nil }
            var usage = AIUsage()
            if start <= now {
                for (source, summary) in sources {
                    var subtotal = AIUsage()
                    for ms in stride(from: from, to: to, by: 900_000) {
                        if ms > nowMs { break }
                        if let row = summary.quarters[ms] { subtotal += row }
                    }
                    tools[source, default: AIUsage()] += subtotal
                    if tool == nil || source == tool { usage += subtotal }
                }
            }
            list.append(Point(start: start, end: end, keys: keyCount,
                              usage: canShow && start <= now ? usage : nil))
            start = end
        }
        points = list
        byTool = tools
        totals = canShow ? list.compactMap(\.usage).reduce(AIUsage(), +) : nil
        let known = points.compactMap(\.keys)
        keyCount = known.isEmpty ? nil : known.reduce(0, +)
    }
}

/// Shares always use the full interval across all tools, even when the trend is filtered.
struct AIUsageDistribution: Equatable {
    struct Segment: Identifiable, Equatable {
        let tool: AIHarness
        let usage: AIUsage
        let fraction: Double
        let start: Double
        var id: AIHarness { tool }
    }

    let totalTokens: Int
    let segments: [Segment]

    init(byTool: [AIHarness: AIUsage]) {
        // Swift's stable sort keeps enumeration order for ties.
        let ranked = AIHarness.allCases.compactMap { tool -> (tool: AIHarness, usage: AIUsage)? in
            guard let usage = byTool[tool], usage.totalTokens > 0 else { return nil }
            return (tool, usage)
        }.sorted { $0.usage.totalTokens > $1.usage.totalTokens }
        let total = ranked.reduce(0) { $0 + $1.usage.totalTokens }
        totalTokens = total
        var offset = 0
        segments = ranked.map { item in
            let start = Double(offset) / Double(total)
            offset += item.usage.totalTokens
            return Segment(tool: item.tool, usage: item.usage,
                           fraction: Double(item.usage.totalTokens) / Double(total), start: start)
        }
    }
}
