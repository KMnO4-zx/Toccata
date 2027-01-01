import SwiftUI

/// This score always describes the complete range, even while inspecting a point.
struct AIRhythmBadge: View {
    let score: Int?
    let usesFallback: Bool
    let smooth: Bool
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
                Text(L10n.tr("节奏重合度")).fontWeight(.medium)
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
        .help(L10n.tr("查看整个时段的重合度算法"))
        .accessibilityIdentifier("ai-rhythm-score")
        .accessibilityLabel(L10n.tr("节奏重合度"))
        .accessibilityValue(score.map { "\($0) / 100" } ?? L10n.tr("数据不足"))
        .onValueChange(of: pageActive) { if !pageActive { presented = false; hovered = false } }
        .popover(isPresented: $presented) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.tr("节奏重合度")).font(.headline)
                Text(L10n.tr("分数越高，全机按键与总 Token 的活跃节奏越接近。它只反映所选时段的重合程度，不能衡量工作效率。"))
                if score == nil {
                    Text(L10n.tr("需要按键和 Token 各有至少 3 个活跃时段，并且两项数据均可用。"))
                        .fontWeight(.medium)
                }
                Divider()
                Text(L10n.tr("按键和 Token 分别以过去 28 个完整日中同粒度非零值的第 90 百分位为上限，换算为相对强度。"))
                if usesFallback {
                    Text(L10n.tr("缺少历史参考的曲线使用当前时段的非零数据作为参考。"))
                }
                if smooth {
                    Text(L10n.tr("每 5 分钟取一次样，前后各取一格加权平滑，当前格的权重加倍。"))
                }
                Text(L10n.tr("逐格取两项强度的较小值与较大值，分别求和后相除，再乘以 100。共同空闲或数据缺失的时段不计分。"))
            }
            .font(.callout)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 304, alignment: .leading)
            .padding(17)
        }
    }
}
