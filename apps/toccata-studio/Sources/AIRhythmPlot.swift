import SwiftUI

extension AITrendPlot {
    static func hatching(width: CGFloat, height: CGFloat) -> Path {
        Path { stripes in
            for x in stride(from: -height, through: width, by: 5) {
                stripes.move(to: CGPoint(x: x, y: height))
                stripes.addLine(to: CGPoint(x: x + height, y: 0))
            }
        }
    }

    func drawCurves(_ context: inout GraphicsContext, rhythm: AIRhythm, pitch: CGFloat,
                    keyBottom: CGFloat, progress: CGFloat) {
        let bottom = Self.baseline
        let width = CGFloat(rhythm.samples.count) * pitch
        let height = Self.trackHeight - 6 + (Self.curveHeight - Self.trackHeight + 6) * progress
        for level in [CGFloat(0), 0.5, 1] {
            let y = bottom - Self.curveHeight * level
            var rule = Path()
            rule.move(to: CGPoint(x: 0, y: y))
            rule.addLine(to: CGPoint(x: width, y: y))
            context.stroke(rule, with: .color(.primary.opacity(level == 0 ? 0.12 : 0.08)),
                style: StrokeStyle(lineWidth: 1, dash: level == 0 ? [] : [3, 4]))
        }

        let keys = RhythmTrace(rhythm.samples.map(\.keys), pitch: pitch, bottom: keyBottom, height: height)
        let tokens = RhythmTrace(rhythm.samples.map(\.tokens), pitch: pitch, bottom: bottom, height: height)
        for (trace, color) in [(keys, Color.blue), (tokens, Color.indigo)] {
            context.fill(trace.area, with: .linearGradient(
                Gradient(colors: [color.opacity(0.19), color.opacity(0.025)]),
                startPoint: CGPoint(x: 0, y: bottom - height), endPoint: CGPoint(x: 0, y: bottom)))
        }

        // Keep adjacent, non-overlapping bursts from creating a striped
        // patch solely because the interpolated curves cross between bins.
        if progress > 0.5 {
            let overlap = RhythmTrace(rhythm.samples.map { sample -> Double? in
                guard let k = sample.keys, let t = sample.tokens else { return nil }
                return min(k, t)
            }, pitch: pitch, bottom: bottom, height: height)
            var shared = context
            shared.opacity *= 2 * progress - 1
            shared.clip(to: overlap.area)
            shared.clip(to: keys.area)
            shared.clip(to: tokens.area)
            shared.stroke(Self.hatching(width: width, height: bottom), with: .color(.indigo.opacity(0.28)), lineWidth: 1)
        }
        let weight: CGFloat = pitch < 2.4 ? 1.55 : 2
        context.stroke(keys.line, with: .color(.blue),
                       style: StrokeStyle(lineWidth: weight, lineCap: .round, lineJoin: .round))
        context.stroke(tokens.line, with: .color(.indigo),
                       style: StrokeStyle(lineWidth: weight, lineCap: .round, lineJoin: .round, dash: [5, 3]))
        context.fill(keys.dots, with: .color(.blue))
        context.fill(tokens.dots, with: .color(.indigo))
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
