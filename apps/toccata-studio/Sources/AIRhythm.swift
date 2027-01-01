/// Relative activity on the existing time axis. A missing observation is a
/// break in the corresponding curve, distinct from a measured zero.
struct AIRhythm: Equatable {
    struct Sample: Equatable {
        let keys: Double?
        let tokens: Double?
    }

    struct Scale: Equatable {
        let keys: Int?
        let tokens: Int?

        init(_ points: [AIActivitySeries.Point]) {
            keys = p90(points) { $0.keys }
            tokens = p90(points) { $0.usage?.totalTokens }
        }
    }

    let samples: [Sample]
    let score: Int?
    let usesFallback: Bool
    let keyLimit: Int?
    let tokenLimit: Int?

    init(series: AIActivitySeries, reference: [AIActivitySeries.Point]) {
        self.init(series: series, scale: Scale(reference))
    }

    init(series: AIActivitySeries, scale: Scale) {
        let points = series.points
        usesFallback = scale.keys == nil || scale.tokens == nil
        keyLimit = scale.keys ?? Self.p90(points) { $0.keys }
        tokenLimit = scale.tokens ?? Self.p90(points) { $0.usage?.totalTokens }
        let keyScale = Double(keyLimit ?? 1)
        let tokenScale = Double(tokenLimit ?? 1)
        let raw = points.map { point in
            Sample(keys: point.keys.map { min(1, Double(max(0, $0)) / keyScale) },
                   tokens: point.usage.map { min(1, Double(max(0, $0.totalTokens)) / tokenScale) })
        }
        let smooth = series.span == .singleDay && series.granularity == .fiveMinutes
        var output = [Sample]()
        output.reserveCapacity(raw.count)
        var keyBins = 0, tokenBins = 0
        var overlap = 0.0, union = 0.0
        for (i, point) in raw.enumerated() {
            guard var keys = point.keys, var tokens = point.tokens, keys > 0 || tokens > 0 else {
                // Never fill a gap or create overlap during shared idle time.
                output.append(point)
                continue
            }
            // Count observed activity, not positive values created by smoothing.
            if keys > 0 { keyBins += 1 }
            if tokens > 0 { tokenBins += 1 }
            if smooth {
                // 1:2:1 with the same available neighbours for both tracks.
                var weight = 2.0
                keys *= weight
                tokens *= weight
                for j in [i - 1, i + 1] where raw.indices.contains(j) {
                    guard let k = raw[j].keys, let t = raw[j].tokens else { continue }
                    keys += k
                    tokens += t
                    weight += 1
                }
                keys /= weight
                tokens /= weight
            }
            output.append(Sample(keys: keys, tokens: tokens))
            overlap += min(keys, tokens)
            union += max(keys, tokens)
        }
        samples = output
        score = keyBins >= 3 && tokenBins >= 3 && union > 0
            ? Int((100 * overlap / union).rounded()) : nil
    }

    private static func p90(_ points: [AIActivitySeries.Point],
                            value: (AIActivitySeries.Point) -> Int?) -> Int? {
        let positive = points.compactMap(value).filter { $0 > 0 }.sorted()
        guard !positive.isEmpty else { return nil }
        // Nearest rank, converted to a zero-based index.
        return positive[(9 * positive.count - 1) / 10]
    }
}
