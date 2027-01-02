import SwiftUI

/// This score always describes the complete range, even while inspecting a point.
struct AIRhythmBadge: View {
    let score: Int?
    @State private var presented = false
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.workspacePageActive) private var pageActive
    @ObservedObject private var language = LanguageSettings.shared

    var body: some View {
        let _ = language.language
        Button { presented.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: "waveform.path")
                Text(L10n.tr("节奏同步度")).fontWeight(.medium)
                if let score {
                    Text(String(score))
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                        .contentTransition(.numericText())
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.28), value: score)
                    Text("/ 100").font(.caption).foregroundStyle(Color.secondary)
                } else {
                    Text(L10n.tr("数据不足")).foregroundStyle(Color.secondary)
                }
                Image(systemName: "info.circle").font(.caption)
            }
            .font(.system(size: 12))
            .foregroundStyle(.indigo)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(.indigo.opacity(hovered || presented ? 0.14 : 0.075), in: Capsule())
            .contentShape(Capsule())
            .animation(reduceMotion ? nil : WorkspaceMotion.editFocus, value: hovered)
        }
        .fixedSize()
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(L10n.tr("查看整个时段的同步度算法"))
        .accessibilityIdentifier("ai-rhythm-score")
        .accessibilityLabel(L10n.tr("节奏同步度"))
        .accessibilityValue(score.map { "\($0) / 100" } ?? L10n.tr("数据不足"))
        .onValueChange(of: pageActive) { if !pageActive { presented = false; hovered = false } }
        .popover(isPresented: $presented) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.tr("节奏同步度")).font(.headline)
                Text(L10n.tr("比较相邻两格的按键占比和 Token 占比。两条线一起上升或回落时，方向占 70%，斜率相似度占 30%。"))
                if score == nil {
                    Text(L10n.tr("两项各需至少 3 个有活动的完整时段，还需要至少两段可比较的变化。"))
                        .fontWeight(.medium)
                }
                Divider()
                Text(L10n.tr("一条线变化很小时，方向的权重会逐渐降低。两条线方向相反或只有一条线变化时，这段得 0 分。"))
                Text(L10n.tr("总分按变化幅度加权，取各段得分的均方根。只有每段的两项占比变化完全一致，才得 100 分。"))
                Text(L10n.tr("例如，两段权重相同，一段完全同步，另一段方向相反，总分为 71。"))
                    .foregroundStyle(.secondary)
                Text(L10n.tr("跳过跨日、数据缺失、尚未结束或两项都持平的时段。平滑显示不影响分数。"))
                Text(L10n.tr("同步只描述时间上的关系，无法判断按键用途或工作效率。"))
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 304, alignment: .leading)
            .padding(17)
        }
    }
}
