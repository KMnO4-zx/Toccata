import CryptoKit
import SwiftUI

/// Store the display preference independently of the usage index. Never copy
/// the model names into defaults, even when a tool's cache is later removed.
struct AIModelBlurSelection: RawRepresentable, Equatable {
    private var fingerprints: Set<String>

    init(rawValue: String = "") {
        fingerprints = Set(rawValue.split(separator: ",").map(String.init))
    }

    var rawValue: String { fingerprints.sorted().joined(separator: ",") }

    func contains(_ name: String) -> Bool { fingerprints.contains(Self.key(name)) }

    mutating func toggle(_ name: String) {
        let key = Self.key(name)
        if !fingerprints.insert(key).inserted { fingerprints.remove(key) }
    }

    private static func key(_ name: String) -> String {
        let bytes = Data(name.precomposedStringWithCanonicalMapping.utf8)
        return Data(SHA256.hash(data: bytes)).base64EncodedString()
    }
}

struct AIModelDistributionView: View {
    let byModel: [AIModel: AIUsage]

    @ObservedObject private var language = LanguageSettings.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.workspacePageActive) private var pageActive
    @AppStorage("aiActivity.blurredModels") private var blurred = AIModelBlurSelection()
    @State private var hovered: AIModel?

    private typealias Segment = AIUsageDistribution<AIModel>.Segment

    var body: some View {
        let _ = language.language
        let segments = AIUsageDistribution(byModel: byModel).segments
        let models = segments.map(\.id)
        let colors = palette(for: models)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L10n.tr("各模型 Token 占比")).font(.system(size: 15, weight: .semibold))
                Spacer()
                if let hovered, let usage = byModel[hovered] {
                    HStack(spacing: 6) {
                        Circle().fill(colors[hovered] ?? .gray).frame(width: 9, height: 9)
                        Text(details(usage)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        if case .named(let name) = hovered {
                            let hidden = blurred.contains(name)
                            Label(hidden ? L10n.tr("点击显示模型名") : L10n.tr("点击模糊模型名"),
                                  systemImage: hidden ? "eye" : "eye.slash")
                                .font(.caption).foregroundStyle(.secondary)
                                .padding(.leading, 6)
                        }
                    }
                } else if models.contains(where: { $0 != .unknown }) {
                    Label(L10n.tr("点击模糊模型名，再次点击恢复"), systemImage: "eye.slash")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(height: 20)
            if segments.isEmpty {
                Text(L10n.tr("这段时间没有 Token 用量")).foregroundStyle(.secondary)
            } else {
                UsageShareBar(segments: segments, highlighted: hovered,
                              tint: { colors[$0] ?? .gray }, onSelect: toggle, onHover: hover)
                ModelLegendLayout {
                    ForEach(segments) { segment in
                        legendItem(segment, color: colors[segment.id] ?? .gray)
                    }
                }
            }
        }
        .animation(reduceMotion ? nil : WorkspaceMotion.detailChange, value: models)
        .animation(reduceMotion ? nil : WorkspaceMotion.editPress, value: hovered)
        .onValueChange(of: pageActive) { if !pageActive { hovered = nil } }
        .onChange(of: models) { _ in hovered = nil }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            hovered = nil
        }
        .aiActivityCard()
    }

    @ViewBuilder private func legendItem(_ segment: Segment, color: Color) -> some View {
        let model = segment.id
        let active = hovered == model
        switch model {
        case .named(let name):
            let hidden = blurred.contains(name)
            let action = hidden ? L10n.tr("显示模型名") : L10n.tr("模糊模型名")
            Button { toggle(model) } label: {
                chip(segment, name: name, color: color, hidden: hidden, active: active)
            }
            .buttonStyle(ModelLegendButtonStyle())
            .onHover { hover($0, model) }
            .help(hidden ? action : name + " · " + action)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(hidden ? L10n.tr("已模糊的模型") : name)
            .accessibilityValue(segment.percentage + ", " + details(segment.usage))
            .accessibilityHint(action)
        case .unknown:
            chip(segment, name: L10n.tr("未标明模型"), color: color, hidden: false, active: active)
                .onHover { hover($0, model) }
                .accessibilityElement(children: .combine)
                .accessibilityValue(segment.percentage + ", " + details(segment.usage))
        }
    }

    private func chip(_ segment: Segment, name: String, color: Color, hidden: Bool, active: Bool) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 9, height: 9)
                .scaleEffect(active && !reduceMotion ? 1.16 : 1)
            if segment.id == .unknown {
                Text(name).fontWeight(.medium)
            } else {
                ModelLegendName(name: name, tint: color, concealed: hidden,
                                amount: hidden ? 1 : 0, emphasis: active ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.32), value: hidden)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: active)
                    .accessibilityHidden(true)
            }
            Text(segment.percentage).monospacedDigit().foregroundStyle(.secondary).fixedSize()
            if segment.id != .unknown {
                let reveal = hidden && active
                ZStack {
                    Image(systemName: "eye.slash")
                        .opacity(reveal ? 0 : 1)
                        .scaleEffect(reveal && !reduceMotion ? 0.55 : 1)
                    Image(systemName: "eye")
                        .opacity(reveal ? 1 : 0)
                        .scaleEffect(reveal || reduceMotion ? 1 : 0.55)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(active ? color : Color.secondary)
                .frame(width: 14).opacity(hidden || active ? 1 : 0)
                .scaleEffect(hidden || active || reduceMotion ? 1 : 0.7)
                .accessibilityHidden(true)
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(color.opacity(active ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 8))
        .animation(reduceMotion ? nil : WorkspaceMotion.sidebarSelection, value: active)
        .animation(reduceMotion ? nil : WorkspaceMotion.sidebarSelection, value: hidden)
        .contentShape(Rectangle())
    }

    private func toggle(_ model: AIModel) {
        guard case .named(let name) = model else { return }
        var next = blurred
        next.toggle(name)
        blurred = next
    }

    private func hover(_ inside: Bool, _ model: AIModel) {
        guard pageActive else { return }
        if inside { hovered = model }
        else if hovered == model { hovered = nil }
    }

    private func details(_ usage: AIUsage) -> String {
        L10n.tr("\(usage.totalTokens.formatted()) Token · \(usage.calls.formatted()) 次请求")
    }

    private func palette(for models: [AIModel]) -> [AIModel: Color] {
        // Resolve by identifier so a change in rank doesn't swap the colors.
        var accents: [Color] = [AIHarness.codex.activityTint(in: scheme), AIHarness.claude.activityTint(in: scheme),
                                .teal, .pink, .blue, .orange, .purple, .green]
        var colors: [AIModel: Color] = [:]
        let names = models.sorted().filter { $0 != .unknown }
        for case .named(let name) in names {
            let identifier = name.lowercased().split(separator: "/").last ?? ""
            let preferred: Color
            if identifier.hasPrefix("gpt-") || identifier.hasPrefix("codex") { preferred = AIHarness.codex.activityTint(in: scheme) }
            else if identifier.hasPrefix("claude-") { preferred = AIHarness.claude.activityTint(in: scheme) }
            else if identifier.hasPrefix("kimi-") { preferred = .teal }
            else { continue }
            if let index = accents.firstIndex(of: preferred) {
                colors[.named(name)] = accents.remove(at: index)
            }
        }
        for model in names where colors[model] == nil {
            colors[model] = accents.isEmpty
                ? Color(hue: (Double(colors.count) * 0.618).truncatingRemainder(dividingBy: 1),
                        saturation: 0.67, brightness: scheme == .dark ? 0.96 : 0.78)
                : accents.removeFirst()
        }
        return colors
    }
}

private struct ModelLegendButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.76 : 1)
            .animation(reduceMotion ? nil : configuration.isPressed ? WorkspaceMotion.editPress
                       : WorkspaceMotion.sidebarSelection, value: configuration.isPressed)
    }
}

/// The real label only participates in sizing while concealed. Drawing anonymous
/// shapes also protects snapshots made by renderers that omit blur filters.
private struct ModelLegendName: View, Animatable {
    let name: String
    let tint: Color
    let concealed: Bool
    var amount: CGFloat
    var emphasis: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pointerX: CGFloat?

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(amount, emphasis) }
        set { amount = newValue.first; emphasis = newValue.second }
    }

    var body: some View {
        let title = Text(verbatim: name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
        title.hidden().overlay {
            if !concealed {
                title.blur(radius: amount * 4).opacity(1 - amount)
            }
            if concealed || amount > 0 {
                Canvas { context, size in
                    let bounds = CGRect(origin: .zero, size: size).insetBy(dx: 5, dy: 6)
                    let bloom = sin(.pi * amount)
                    var silhouette = Path()
                    // Uneven groups soften into one continuous, feathered shape.
                    var x = bounds.minX
                    let groups: [CGFloat] = [11, 7, 15, 9, 13, 6, 10]
                    var i = 0
                    while x < bounds.maxX {
                        let width = min(groups[i % groups.count], bounds.maxX - x)
                        let height = 7 + CGFloat(i * 3 % 5) + 6 * bloom
                        let y = bounds.midY + CGFloat(i % 3) - 1
                        silhouette.addEllipse(in: CGRect(x: x, y: y - height / 2, width: width, height: height))
                        x += width + 1
                        i += 1
                    }
                    let center = bounds.minX + (pointerX ?? bounds.width / 2)
                    let reach = min(36, bounds.width * 0.55)
                    let base = tint.opacity(0.44 + 0.24 * emphasis)
                    let highlight = GraphicsContext.Shading.linearGradient(
                        Gradient(colors: [base, tint.opacity(0.44 + 0.54 * emphasis), base]),
                        startPoint: CGPoint(x: center - reach, y: 0),
                        endPoint: CGPoint(x: center + reach, y: 0))
                    context.addFilter(.blur(radius: 2.8 + 1.2 * amount))
                    context.drawLayer { layer in
                        layer.fill(silhouette, with: .color(.primary.opacity(0.28 - 0.15 * emphasis)))
                        layer.fill(silhouette, with: highlight)
                        if emphasis > 0 {
                            let spot = CGRect(x: center - 9, y: bounds.midY - 3, width: 18, height: 6)
                            layer.fill(Path(ellipseIn: spot), with: .color(.white.opacity(0.74 * emphasis)))
                        }
                    }
                }
                .padding(.horizontal, -5).padding(.vertical, -6)
                .opacity(concealed ? 1 : amount)
            }
        }
        .transaction { $0.animation = nil }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if concealed, !reduceMotion, case .active(let point) = phase {
                pointerX = point.x
            } else if pointerX != nil {
                pointerX = nil
            }
        }
    }
}

/// Keep a model and its percentage together even for long provider/model IDs.
private struct ModelLegendLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let frames = frames(for: subviews, width: width)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.last?.maxY ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (item, frame) in zip(subviews, frames(for: subviews, width: bounds.width)) {
            item.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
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
                y = bottom + 4
            }
            let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
            x = frame.maxX + 6
            bottom = max(bottom, frame.maxY)
            return frame
        }
    }
}
