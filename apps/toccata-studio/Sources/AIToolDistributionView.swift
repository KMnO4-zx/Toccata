import SwiftUI

struct AIToolDistributionView: View {
    let byTool: [AIHarness: AIUsage]
    @Binding var selection: AIHarness?

    @ObservedObject private var language = LanguageSettings.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.workspacePageActive) private var pageActive
    @State private var hoveredTool: AIHarness?

    private typealias Segment = AIUsageDistribution<AIHarness>.Segment

    var body: some View {
        let _ = language.language
        let segments = AIUsageDistribution(byTool: byTool).segments
        let tools = segments.map(\.id)
        let highlighted = hoveredTool ?? selection
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L10n.tr("各工具 Token 占比")).font(.system(size: 15, weight: .semibold))
                Spacer()
                if let tool = highlighted, let usage = byTool[tool] {
                    HStack(spacing: 6) {
                        marker(tool)
                        Text(tool.title).fontWeight(.medium)
                        Text(details(usage)).foregroundStyle(.secondary)
                    }
                    .font(.callout.monospacedDigit())
                } else if !segments.isEmpty {
                    Label(L10n.tr("悬停查看用量，点击筛选工具"), systemImage: "cursorarrow")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(height: 20)
            if segments.isEmpty {
                Text(byTool.isEmpty ? L10n.tr("暂无可用数据") : L10n.tr("这段时间没有 Token 用量"))
                    .foregroundStyle(.secondary)
            } else {
                UsageShareBar(segments: segments, highlighted: highlighted,
                              tint: { $0.activityTint(in: scheme) }, onSelect: toggle, onHover: hover)
                ViewThatFits(in: .horizontal) {
                    legend(segments)
                    VStack(alignment: .leading, spacing: 4) {
                        legend(Array(segments.prefix(3)))
                        legend(Array(segments.dropFirst(3)))
                    }
                }
            }
        }
        .animation(reduceMotion ? nil : WorkspaceMotion.detailChange, value: tools)
        .animation(reduceMotion ? nil : WorkspaceMotion.editPress, value: highlighted)
        .onValueChange(of: pageActive) { if !pageActive { hoveredTool = nil } }
        .onChange(of: tools) { _ in hoveredTool = nil }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            hoveredTool = nil
        }
        .aiActivityCard()
    }

    private func legend(_ segments: [Segment]) -> some View {
        HStack(spacing: 6) {
            ForEach(segments) { segment in
                let tool = segment.id
                let selected = selection == tool
                Button { toggle(tool) } label: {
                    HStack(spacing: 6) {
                        marker(tool)
                        Text(tool.title).fontWeight(.medium)
                        Text(segment.percentage).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.system(size: 12))
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .background(tool.activityTint(in: scheme).opacity(selected ? 0.16 : hoveredTool == tool ? 0.09 : 0),
                                in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hover($0, tool) }
                .accessibilityIdentifier("ai-activity-tool-" + tool.id)
                .accessibilityLabel(tool.title)
                .accessibilityValue(segment.percentage + ", " + details(segment.usage))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func marker(_ tool: AIHarness) -> some View {
        Circle().fill(tool.activityTint(in: scheme)).frame(width: 9, height: 9)
    }

    private func toggle(_ tool: AIHarness) {
        selection = selection == tool ? nil : tool
    }

    private func hover(_ inside: Bool, _ tool: AIHarness) {
        guard pageActive else { return }
        if inside { hoveredTool = tool }
        else if hoveredTool == tool { hoveredTool = nil }
    }

    private func details(_ usage: AIUsage) -> String {
        L10n.tr("\(usage.totalTokens.formatted()) Token · \(usage.calls.formatted()) 次请求")
    }
}

extension AIHarness {
    // Use the same brand accent in the bar, legend and filtered trend.
    func activityTint(in scheme: ColorScheme) -> Color {
        switch self {
        case .claude:
            return Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255)
        case .codex:
            return scheme == .dark
                ? Color(red: 0xA7 / 255, green: 0x98 / 255, blue: 0xF8 / 255)
                : Color(red: 0x46 / 255, green: 0x4D / 255, blue: 0xF5 / 255)
        case .openCode:
            return Color(white: scheme == .dark ? 0xAE / 255 : 0x62 / 255)
        case .kimiCode:
            return Color(red: 0x17 / 255, green: 0x83 / 255, blue: 1)
        case .zCode:
            return scheme == .dark ? .white : Color(red: 0x14 / 255, green: 0x16 / 255, blue: 0x17 / 255)
        }
    }
}
