import SwiftUI

extension AITrendPlot {
    static let keyLine = Color.blue
    static let tokenLine = Color(red: 0.55, green: 0.34, blue: 0.95)
    static let syncTint = Color(red: 0.05, green: 0.68, blue: 0.60)

    func drawCurves(_ context: inout GraphicsContext, rhythm: AIRhythm, pitch: CGFloat,
                    keyBottom: CGFloat, progress: CGFloat) {
        let bottom = Self.baseline
        let samples = rhythm.interpolatedSamples(smoothing)
        let width = CGFloat(samples.count) * pitch
        let height = Self.trackHeight - 6 + (Self.curveHeight - Self.trackHeight + 6) * progress
        for level in [CGFloat(0), 0.5, 1] {
            let y = bottom - Self.curveHeight * level
            var rule = Path()
            rule.move(to: CGPoint(x: 0, y: y))
            rule.addLine(to: CGPoint(x: width, y: y))
            context.stroke(rule, with: .color(.primary.opacity(level == 0 ? 0.12 : 0.08)),
                style: StrokeStyle(lineWidth: 1, dash: level == 0 ? [] : [3, 4]))
        }

        let scale = height / CGFloat(rhythm.ceiling)
        let keys = RhythmTrace(samples.map(\.keys), pitch: pitch, bottom: keyBottom, height: scale)
        let tokens = RhythmTrace(samples.map(\.tokens), pitch: pitch, bottom: bottom, height: scale)
        let keyOpacity = 1 - max(0, emphasis) * 0.84
        let tokenOpacity = 1 - max(0, -emphasis) * 0.84
        func fill(_ trace: RhythmTrace, _ color: Color, _ opacity: CGFloat) {
            context.fill(trace.area, with: .linearGradient(
                Gradient(colors: [color.opacity(0.12 * opacity), color.opacity(0.012 * opacity)]),
                startPoint: CGPoint(x: 0, y: bottom - height), endPoint: CGPoint(x: 0, y: bottom)))
        }
        fill(keys, Self.keyLine, keyOpacity)
        fill(tokens, Self.tokenLine, tokenOpacity)
        // Position each mark between the two measurements it compares.
        // Use the raw changes even while the display is being smoothed.
        if progress > 0.5 && abs(emphasis) < 1 {
            var strip = context
            strip.opacity *= (2 * progress - 1) * (1 - abs(emphasis))
            for (i, change) in rhythm.changes.enumerated() {
                guard let change, change.similarity > 0 else { continue }
                let rect = CGRect(x: (CGFloat(i) - 0.5) * pitch, y: bottom + 5, width: pitch, height: 4)
                strip.fill(Path(rect), with: .color(Self.syncTint.opacity(change.similarity)))
            }
        }
        func stroke(_ trace: RhythmTrace, _ color: Color, _ opacity: CGFloat, dashed: Bool = false) {
            let paint = GraphicsContext.Shading.color(color.opacity(opacity))
            let weight: CGFloat = pitch < 3.5 ? 1.35 : 1.7
            context.stroke(trace.line, with: paint, style: StrokeStyle(
                lineWidth: weight, lineCap: .round, lineJoin: .round, dash: dashed ? [5, 4] : []))
            context.fill(trace.dots, with: paint)
        }
        stroke(keys, Self.keyLine, keyOpacity)
        stroke(tokens, Self.tokenLine, tokenOpacity, dashed: differentiate)
    }
}

private extension AIRhythm {
    // Only allocate intermediate samples while the smoothing switch animates.
    func interpolatedSamples(_ amount: Double) -> [Sample] {
        if amount <= 0 { return samples }
        if amount >= 1 { return smoothed }
        func blend(_ a: Double?, _ b: Double?) -> Double? {
            guard let a, let b else { return nil }
            return a + amount * (b - a)
        }
        return zip(samples, smoothed).map { a, b in
            Sample(keys: blend(a.keys, b.keys), tokens: blend(a.tokens, b.tokens))
        }
    }
}

/// Shape-preserving interpolation through the measured centers. Do not
/// interpolate through missing observations or paint a line across idle hours.
private struct RhythmTrace {
    var area = Path()
    var line = Path()
    var dots = Path()

    init(_ samples: [Double?], pitch: CGFloat, bottom: CGFloat, height: CGFloat) {
        func point(_ i: Int, _ value: Double) -> CGPoint {
            CGPoint(x: (CGFloat(i) + 0.5) * pitch, y: bottom - CGFloat(value) * height)
        }
        func slope(_ i: Int) -> CGFloat {
            guard i > 0, i + 1 < samples.count, let a = samples[i - 1],
                  let b = samples[i], let c = samples[i + 1] else { return 0 }
            let left = b - a, right = c - b
            guard left * right > 0 else { return 0 }
            return -height * CGFloat(2 * left * right / (left + right))
        }
        for (i, value) in samples.enumerated() {
            guard let value else { continue }
            let p = point(i, value)
            let next = i + 1 < samples.count ? samples[i + 1] : nil
            let previous = i > 0 ? samples[i - 1] : nil
            if previous == nil {
                area.move(to: CGPoint(x: p.x, y: bottom))
                area.addLine(to: p)
                line.move(to: p)
                if next == nil && value > 0 {
                    dots.addEllipse(in: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4))
                }
            }
            guard let next else {
                area.addLine(to: CGPoint(x: p.x, y: bottom))
                area.closeSubpath()
                continue
            }
            let end = point(i + 1, next)
            if value == 0 && next == 0 {
                area.addLine(to: end)
                line.move(to: end)
                continue
            }
            let c1 = CGPoint(x: p.x + pitch / 3, y: p.y + slope(i) / 3)
            let c2 = CGPoint(x: end.x - pitch / 3, y: end.y - slope(i + 1) / 3)
            area.addCurve(to: end, control1: c1, control2: c2)
            line.addCurve(to: end, control1: c1, control2: c2)
        }
    }
}
