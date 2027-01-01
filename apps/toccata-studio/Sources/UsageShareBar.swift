import SwiftUI

protocol UsageShareSegment: Identifiable {
    var start: Double { get }
    var fraction: Double { get }
}

extension AIUsageDistribution.Segment: UsageShareSegment {}
extension AppUsageDistribution.Segment: UsageShareSegment {}

extension UsageShareSegment {
    var percentage: String { UsageShareFormat.percentage(fraction) }
}

enum UsageShareFormat {
    static func percentage(_ fraction: Double) -> String {
        let style = FloatingPointFormatStyle<Double>.Percent(locale: L10n.locale)
            .precision(.fractionLength(0...1))
        if fraction > 0 && fraction < 0.001 { return "<" + 0.001.formatted(style) }
        if fraction > 0.999 && fraction < 1 { return ">" + 0.999.formatted(style) }
        return fraction.formatted(style)
    }
}

/// Keep even subpixel shares proportional. Callers provide full-size
/// keyboard-accessible legend buttons for the same actions.
struct UsageShareBar<Segment: UsageShareSegment>: View {
    let segments: [Segment]
    let highlighted: Segment.ID?
    let tint: (Segment.ID) -> Color
    let onSelect: (Segment.ID) -> Void
    let onHover: (Bool, Segment.ID) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let ids = segments.map(\.id)
        let active = highlighted.flatMap { ids.contains($0) ? $0 : nil }
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.06))
                ForEach(segments) { segment in
                    if segment.fraction > 0 {
                        Button { onSelect(segment.id) } label: {
                            Rectangle()
                                .fill(tint(segment.id))
                                .opacity(active == nil || active == segment.id ? 1 : 0.38)
                                .frame(width: proxy.size.width * segment.fraction)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .focusable(false)
                        .onHover { onHover($0, segment.id) }
                        .offset(x: proxy.size.width * segment.start)
                    }
                }
            }
            .clipShape(Capsule())
            .animation(reduceMotion ? nil : WorkspaceMotion.branchChange, value: segments.map(\.fraction))
        }
        .frame(height: 16)
        .id(ids)
        .transition(.opacity)
        .accessibilityHidden(true)
    }
}

/// Wrap whole name/percentage pairs, including the poster’s larger labels.
struct UsageLegendLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 4
    var trailing = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let frames = frames(for: subviews, width: width)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.last?.maxY ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = frames(for: subviews, width: bounds.width)
        // The last item in each row determines its inset on the share card.
        var inset: CGFloat = 0
        for index in frames.indices.reversed() {
            let frame = frames[index]
            if trailing && (index + 1 == frames.count || frames[index + 1].minY != frame.minY) {
                inset = bounds.width - frame.maxX
            }
            subviews[index].place(at: CGPoint(x: bounds.minX + inset + frame.minX, y: bounds.minY + frame.minY),
                                  proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(for subviews: Subviews, width: CGFloat) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, bottom: CGFloat = 0
        return subviews.map { item in
            var size = item.sizeThatFits(.unspecified)
            size.width = min(size.width, width, 320)
            if x > 0 && x + size.width > width {
                x = 0
                y = bottom + verticalSpacing
            }
            let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
            x = frame.maxX + horizontalSpacing
            bottom = max(bottom, frame.maxY)
            return frame
        }
    }
}
