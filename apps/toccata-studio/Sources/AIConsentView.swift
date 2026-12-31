import SwiftUI

/// Discovery only checks for local sources. The checkboxes edit a draft until
/// the user explicitly starts the import.
@MainActor
struct AIConsentView: View {
    @ObservedObject var store: AIActivityStore
    var isActive: Bool = true
    @ObservedObject private var language = LanguageSettings.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft: Set<AIHarness>?

    private var selected: Set<AIHarness> {
        (draft ?? store.detected).intersection(store.detected)
    }

    private var introduction: String {
        if !store.hasDetected { return L10n.tr("正在检测本机工具…") }
        if store.detected.isEmpty {
            return L10n.tr("暂未找到会话记录。使用下方任一工具完成一次对话后，请重新检测。")
        }
        return L10n.tr("开启后会导入所选工具的历史用量，并自动更新。")
    }

    var body: some View {
        let _ = language.language
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(L10n.tr("选择要统计的工具"))
                    .font(.system(size: 16, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                AISourceRescan(store: store)
            }
            Text(introduction)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            AISourceRows(store: store, selection: Binding(
                get: { selected }, set: { draft = $0 }
            ))
            .toggleStyle(.checkbox)
            AIPrivacyNote()
            HStack {
                Spacer()
                Button(L10n.tr("开启 AI 活动统计")) {
                    guard !selected.isEmpty else { return }
                    store.setEnabled(selected)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .disabled(!store.hasDetected || selected.isEmpty)
                .accessibilityIdentifier("ai-activity-enable")
            }
        }
        .padding(24)
        .frame(maxWidth: 640, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.07)))
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : WorkspaceMotion.detailChange, value: store.detected)
        .task(id: isActive) {
            guard isActive, !Task.isCancelled else { return }
            store.detect()
        }
    }
}

/// Shared by General Settings and the source popover in AI Activity.
@MainActor
struct AISourceSettingsView: View {
    @ObservedObject var store: AIActivityStore
    @ObservedObject private var language = LanguageSettings.shared

    var body: some View {
        let _ = language.language
        VStack(alignment: .leading, spacing: 12) {
            AIPrivacyNote()
            AISourceRows(store: store, selection: Binding(
                get: { store.enabled }, set: { store.setEnabled($0) }
            ))
            .toggleStyle(.switch)
            Text(L10n.tr("关闭后会停止读取并清除该工具在 Toccata 中的统计，原始记录不受影响。"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            AISourceRescan(store: store)
        }
        .onAppear { store.detect() }
    }
}

private struct AIPrivacyNote: View {
    @ObservedObject private var language = LanguageSettings.shared

    var body: some View {
        let _ = language.language
        Label(L10n.tr("Toccata 在本机解析会话文件，只保存模型名和用量统计，不保存对话正文或密钥。"),
              systemImage: "lock.shield")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

@MainActor
private struct AISourceRows: View {
    @ObservedObject var store: AIActivityStore
    @ObservedObject private var language = LanguageSettings.shared
    @Binding var selection: Set<AIHarness>
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.workspacePageActive) private var pageActive
    @State private var hovered: AIHarness?

    var body: some View {
        let _ = language.language
        VStack(spacing: 0) {
            ForEach(AIHarness.allCases) { tool in
                if tool != AIHarness.allCases.first { Divider() }
                let detected = store.detected.contains(tool)
                // A missing source may still have a grant that can be revoked.
                let available = detected || selection.contains(tool)
                Toggle(isOn: Binding(
                    get: { selection.contains(tool) },
                    set: { on in
                        if on && store.detected.contains(tool) { selection.insert(tool) }
                        if !on { selection.remove(tool) }
                    }
                )) {
                    HStack(spacing: 8) {
                        Text(tool.title).font(.system(size: 13, weight: .medium))
                        Spacer(minLength: 0)
                        if store.hasDetected {
                            Text(detected ? L10n.tr("已检测到") : L10n.tr("未检测到"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(minHeight: 24)
                    .contentShape(Rectangle())
                }
                .disabled(!available)
                .padding(.vertical, 7)
                .padding(.horizontal, 8)
                .background(Color.primary.opacity(available && hovered == tool ? 0.045 : 0),
                            in: RoundedRectangle(cornerRadius: 7))
                .onHover { inside in
                    hovered = inside && pageActive ? tool : (hovered == tool ? nil : hovered)
                }
                .accessibilityIdentifier("ai-source-\(tool.id)")
            }
        }
        .animation(reduceMotion ? nil : WorkspaceMotion.editFocus, value: hovered)
        .onChange(of: pageActive) { if !$0 { hovered = nil } }
    }
}

@MainActor
private struct AISourceRescan: View {
    @ObservedObject var store: AIActivityStore
    @ObservedObject private var language = LanguageSettings.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turns = 0

    var body: some View {
        let _ = language.language
        Button {
            if !reduceMotion { turns += 1 }
            store.detect()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.clockwise")
                    .rotationEffect(.degrees(Double(turns) * 360))
                    .animation(.easeInOut(duration: 0.38), value: turns)
                    .accessibilityHidden(true)
                Text(L10n.tr("重新检测"))
            }
        }
        .buttonStyle(.borderless)
        .disabled(!store.hasDetected)
        .accessibilityIdentifier("ai-source-rescan")
    }
}
