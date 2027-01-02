/// Two time distributions on the same axis. A sample of 0.05 is 5% of that
/// track's total, regardless of the count units or the user's history.
struct AIRhythm: Equatable {
    struct Sample: Equatable {
        let keys: Double?
        let tokens: Double?
    }

    let samples: [Sample]
    let smoothed: [Sample]
    let changes: [Change?]
    let score: Int?
    /// Upper tick on the shared linear axis, expressed as a fraction.
    let ceiling: Double

    init(series: AIActivitySeries) {
        let keys = Double(max(1, series.keyCount ?? 0))
        let tokens = Double(max(1, series.totals?.totalTokens ?? 0))
        let shares = series.points.map { point in
            Sample(keys: point.keys.map { Double($0) / keys },
                   tokens: point.usage.map { Double($0.totalTokens) / tokens })
        }
        samples = shares
        smoothed = Self.smooth(shares, days: series.dayColumns)
        let peak = shares.reduce(0.0) { max($0, $1.keys ?? 0, $1.tokens ?? 0) }
        // Keep the top tick above the largest observation, without clipping it.
        let step = peak <= 0.1 ? 0.01 : (peak <= 0.4 ? 0.02 : 0.1)
        ceiling = peak > 0 ? min(1, (peak / step).rounded(.up) * step) : 1
        (changes, score) = Self.compare(series)
    }

    /// Each change belongs to its right endpoint. A gap has no change, while
    /// movement in only one signal is evidence of *different* rhythms.
    struct Change: Equatable {
        let keys: Double
        let tokens: Double
        let similarity: Double

        var magnitude: Double { max(abs(keys), abs(tokens)) }
        var isSynchronous: Bool { similarity >= 0.6 }

        init(keys: Double, tokens: Double, keyThreshold: Double, tokenThreshold: Double) {
            self.keys = keys
            self.tokens = tokens
            guard keys * tokens > 0, keyThreshold > 0, tokenThreshold > 0 else {
                similarity = 0
                return
            }
            // Direction gets 70% when both signals move appreciably. As either
            // falls into its noise band, fade back to slope agreement alone.
            let confidence = min(1, abs(keys) / keyThreshold, abs(tokens) / tokenThreshold)
            let directionWeight = 0.7 * confidence
            let slope = 2 * keys * tokens / (keys * keys + tokens * tokens)
            similarity = directionWeight + (1 - directionWeight) * slope
        }
    }

    enum Movement {
        case peak, valley, rising, falling, opposite, mostlyKeys, mostlyTokens
    }

    func movement(at index: Int) -> Movement? {
        guard changes.indices.contains(index), let change = changes[index] else { return nil }
        if change.isSynchronous {
            if index + 1 < changes.count, let next = changes[index + 1],
               next.isSynchronous, change.keys * next.keys < 0 {
                return change.keys > 0 ? .peak : .valley
            }
            return change.keys > 0 ? .rising : .falling
        }
        if change.keys * change.tokens < 0 { return .opposite }
        return abs(change.keys) > abs(change.tokens) ? .mostlyKeys : .mostlyTokens
    }

    private static func nonzeroP90(_ magnitudes: [Double]) -> Double {
        let sizes = magnitudes.filter { $0 > 0 }.sorted()
        return sizes.isEmpty ? 0 : sizes[(9 * sizes.count - 1) / 10]
    }

    private static func compare(_ series: AIActivitySeries) -> ([Change?], Int?) {
        let points = series.points
        // Compare only complete, paired observations. In particular, the
        // current partial hour must not look like a synchronized drop.
        var comparable = Set<Int>()
        var deltas = [(index: Int, keys: Int, tokens: Int)]()
        for day in series.dayColumns {
            for i in day.dropFirst() where i < series.completedCount {
                let a = points[i - 1], b = points[i]
                guard let k0 = a.keys, let k1 = b.keys,
                      let t0 = a.usage?.totalTokens, let t1 = b.usage?.totalTokens else { continue }
                comparable.insert(i - 1)
                comparable.insert(i)
                if k0 != k1 || t0 != t1 { deltas.append((i, k1 - k0, t1 - t0)) }
            }
        }
        // An isolated reading cannot supply a slope. It must not rescale
        // every other slope or satisfy the minimum sample count either.
        let keys = comparable.compactMap { points[$0].keys }.filter { $0 > 0 }
        let tokens = comparable.compactMap { points[$0].usage?.totalTokens }.filter { $0 > 0 }
        let keyTotal = Double(max(1, keys.reduce(0, +)))
        let tokenTotal = Double(max(1, tokens.reduce(0, +)))
        // Measure weak movement against each track's own nonzero changes.
        let keyThreshold = 0.1 * nonzeroP90(deltas.map { abs(Double($0.keys)) / keyTotal })
        let tokenThreshold = 0.1 * nonzeroP90(deltas.map { abs(Double($0.tokens)) / tokenTotal })
        var changes = [Change?](repeating: nil, count: points.count)
        for delta in deltas {
            changes[delta.index] = Change(keys: Double(delta.keys) / keyTotal, tokens: Double(delta.tokens) / tokenTotal,
                                          keyThreshold: keyThreshold, tokenThreshold: tokenThreshold)
        }
        guard keys.count >= 3, tokens.count >= 3, deltas.count >= 2 else { return (changes, nil) }

        // A weighted RMS gives clear matches more influence, while opposite
        // and one-sided steps still count in the denominator. Keep the same
        // outlier cap and interval scores used by the chart.
        let cap = nonzeroP90(changes.compactMap { $0?.magnitude })
        var total = 0.0, weightedSquares = 0.0
        var perfect = true
        for case let change? in changes {
            let weight = min(change.magnitude, cap)
            total += weight
            weightedSquares += weight * change.similarity * change.similarity
            if change.keys != change.tokens { perfect = false }
        }
        // Rounding a near-match up to 100 would hide a real discrepancy.
        let score = Int((100 * (weightedSquares / total).squareRoot()).rounded())
        return (changes, perfect ? 100 : min(99, score))
    }

    /// A 1:2:1 kernel only within runs of positive observations on the same day.
    /// At a boundary the center retains the missing neighbor's weight, keeping
    /// the total unchanged and never moving activity into a zero or a gap.
    private static func smooth(_ shares: [Sample], days: [Range<Int>]) -> [Sample] {
        var result = shares
        for day in days {
            for i in day {
                func filtered(_ track: KeyPath<Sample, Double?>) -> Double? {
                    guard let x = shares[i][keyPath: track], x > 0 else { return shares[i][keyPath: track] }
                    func neighbor(_ j: Int) -> Double {
                        guard day.contains(j), let y = shares[j][keyPath: track], y > 0 else { return x }
                        return y
                    }
                    return (neighbor(i - 1) + 2 * x + neighbor(i + 1)) / 4
                }
                result[i] = Sample(keys: filtered(\.keys), tokens: filtered(\.tokens))
            }
        }
        return result
    }
}
