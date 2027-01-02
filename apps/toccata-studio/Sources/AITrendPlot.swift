import SwiftUI

/// One drawing surface for both tracks. Moving the cursor only updates the overlay and detail.
struct AITrendPlot: View, Equatable, Animatable {
    let series: AIActivitySeries
    let tokenColor: Color
    let now: Date
    let rhythm: AIRhythm?
    var blend: CGFloat
    // Negative emphasizes the keyboard, positive emphasizes tokens.
    var emphasis: CGFloat
    var smoothing: CGFloat
    let differentiate: Bool

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(blend, .init(emphasis, smoothing)) }
        set {
            blend = newValue.first
            emphasis = newValue.second.first
            smoothing = newValue.second.second
        }
    }

    static let trackHeight: CGFloat = 72
    static let spacing: CGFloat = 10
    static let tickHeight: CGFloat = 20
    static let height = 2 * (trackHeight + spacing) + tickHeight
    static let baseline = 2 * trackHeight + spacing
    static let curveHeight = baseline - 10

    var body: some View {
        Canvas { context, size in
            guard !series.points.isEmpty else { return }
            let pitch = size.width / CGFloat(series.points.count)
            let bottom = Self.baseline
            if series.span == .week && series.granularity != .day {
                var boundaries = Path()
                for columns in series.dayColumns.dropFirst() {
                    let x = CGFloat(columns.lowerBound) * pitch
                    boundaries.move(to: CGPoint(x: x, y: 0))
                    boundaries.addLine(to: CGPoint(x: x, y: bottom))
                }
                context.stroke(boundaries, with: .color(.primary.opacity(0.08)), lineWidth: 1)
            }
            // Collapse the two baselines onto one without moving the time axis.
            let progress = rhythm == nil ? 0 : min(1, max(0, blend))
            let keyBottom = Self.trackHeight + (bottom - Self.trackHeight) * progress
            if progress < 1 {
                var bars = context
                bars.opacity = 1 - progress
                track(&bars, bottom: keyBottom, pitch: pitch, peak: series.keyPeak,
                      color: .blue, value: { $0.keys })
                track(&bars, bottom: bottom, pitch: pitch, peak: series.tokenPeak,
                      color: tokenColor, value: { $0.usage?.totalTokens })
            }
            if let rhythm, progress > 0 {
                var curves = context
                curves.opacity = progress
                drawCurves(&curves, rhythm: rhythm, pitch: pitch, keyBottom: keyBottom, progress: progress)
            }
            axis(&context, width: size.width, pitch: pitch)
        }
    }

    private func track(_ context: inout GraphicsContext, bottom: CGFloat, pitch: CGFloat,
                       peak: Int?, color: Color, value: (AIActivitySeries.Point) -> Int?) {
        for y in [bottom - Self.trackHeight / 2, bottom] {
            var line = Path()
            line.move(to: CGPoint(x: 0, y: y))
            line.addLine(to: CGPoint(x: pitch * CGFloat(series.points.count), y: y))
            context.stroke(line, with: .color(.primary.opacity(0.085)),
                           style: StrokeStyle(lineWidth: 1, dash: y == bottom ? [] : [3, 4]))
        }
        guard let peak, peak > 0 else { return }
        let width = min(32, pitch * (pitch < 12 ? 0.72 : 0.52))
        var bars = Path()
        for (index, point) in series.points.enumerated() {
            guard let count = value(point), count > 0 else { continue }
            let height = max(1.5, (Self.trackHeight - 6) * CGFloat(count) / CGFloat(peak))
            let x = (CGFloat(index) + 0.5) * pitch - width / 2
            let rect = CGRect(x: x, y: bottom - height, width: width, height: height)
            bars.addRoundedRect(in: rect, cornerSize: CGSize(width: min(4, width / 3), height: min(4, width / 3)))
        }
        context.fill(bars, with: .linearGradient(Gradient(colors: [color.opacity(0.78), color]),
            startPoint: CGPoint(x: 0, y: bottom - Self.trackHeight), endPoint: CGPoint(x: 0, y: bottom)))
    }

    private func axis(_ context: inout GraphicsContext, width: CGFloat, pitch: CGFloat) {
        let calendar = Calendar.current
        func label(_ text: String, future: Bool = false) -> Text {
            Text(text).font(.system(size: 11).monospacedDigit()).foregroundColor(.secondary.opacity(future ? 0.5 : 1))
        }
        let y = Self.height - Self.tickHeight / 2
        if series.span == .singleDay {
            // Place ticks at actual clock boundaries, independently of each bar's width.
            for hour in stride(from: 0, through: 24, by: width < 520 ? 6 : 3) {
                let interval = series.interval
                let date = hour == 24 ? interval.end :
                    calendar.date(bySettingHour: hour, minute: 0, second: 0, of: interval.start) ?? interval.start
                let x = width * date.timeIntervalSince(interval.start) / interval.duration
                let anchor: UnitPoint = hour == 0 ? .leading : hour == 24 ? .trailing : .center
                context.draw(label(String(format: "%02d:00", hour), future: date > now),
                             at: CGPoint(x: x, y: y), anchor: anchor)
            }
        } else {
            for (i, columns) in series.dayColumns.enumerated() {
                let space = CGFloat(columns.count) * pitch
                let short = series.dayColumns.count > 14 || space < 41
                if space < 20 && !i.isMultiple(of: 2) { continue }
                let date = series.points[columns.lowerBound].start
                let parts = calendar.dateComponents([.month, .day], from: date)
                let text = short ? String(parts.day ?? 0) : "\(parts.month ?? 0)/\(parts.day ?? 0)"
                let x = CGFloat(columns.lowerBound) * pitch + space / 2
                context.draw(label(text), at: CGPoint(x: x, y: y))
            }
        }
    }
}
