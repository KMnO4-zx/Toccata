/// App activity windows can overlap, so the denominator is the sum of per-app durations.
struct AppUsageDistribution {
    enum ID: Hashable {
        case app(String)
        case other
    }

    struct Segment: Identifiable, Equatable {
        let id: AppUsageDistribution.ID
        let usageMs: Int64
        let keyCount: Int64
        let start: Double
        let fraction: Double
    }

    let totalMs: Int64
    let totalKeys: Int64
    let segments: [Segment]
    let others: [AppRank]

    /// Use the duration order for both bars, including the same grouped tail.
    /// Some keyboard events have no application, so only attributed presses count here.
    func keyFraction(for segment: Segment) -> Double {
        totalKeys > 0 ? Double(segment.keyCount) / Double(totalKeys) : 0
    }

    init(apps: [AppRank], capacity: Int = 6) {
        precondition(capacity > 0)
        let ranked = apps.sorted {
            $0.usageMs == $1.usageMs ? $0.app < $1.app : $0.usageMs > $1.usageMs
        }
        let visible = ranked.count > capacity ? capacity - 1 : ranked.count
        others = Array(ranked.dropFirst(visible))
        totalMs = ranked.reduce(0) { $0 + $1.usageMs }
        totalKeys = ranked.reduce(0) { $0 + $1.keyCount }

        // Key presses can be recorded before any duration has elapsed.
        let denominator = Double(max(totalMs, 1))
        var offset: Int64 = 0
        var result = ranked.prefix(visible).map { app in
            let start = Double(offset) / denominator
            offset += app.usageMs
            return Segment(id: .app(app.app), usageMs: app.usageMs, keyCount: app.keyCount,
                           start: start, fraction: Double(app.usageMs) / denominator)
        }
        if !others.isEmpty {
            let remaining = totalMs - offset
            result.append(Segment(id: .other, usageMs: remaining, keyCount: others.reduce(0) { $0 + $1.keyCount },
                                  start: Double(offset) / denominator, fraction: Double(remaining) / denominator))
        }
        segments = result
    }
}
