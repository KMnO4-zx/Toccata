import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct ActivitySharePopover: View {
    @ObservedObject private var interfaceLanguage = LanguageSettings.shared
    @ObservedObject var ai: AIActivityStore = .shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let range: ActivityRange
    let referenceDate: Date
    let onClose: () -> Void
    @State private var report: ActivityShareSnapshot?
    @State private var rendered: ActivityShareImage?
    @State private var errorMessage: String?
    @State private var feedback: String?
    @State private var isLoading = true
    @State private var isSaving = false
    @State private var retry = 0

    private struct Request: Equatable {
        let language: AppLanguage
        let enabled: Set<AIHarness>
        let retry: Int
    }

    private var preview: ActivityShareImage? {
        guard report?.series.isAuthorized(by: ai.enabled) == true else { return nil }
        return rendered
    }

    private var note: String {
        if let report, !ai.enabled.isEmpty {
            if report.series.totals == nil { return L10n.tr("暂无已同步的 AI 用量，图片仅包含键盘和应用") }
            if report.series.byTool.count < ai.enabled.count { return L10n.tr("仅包含已同步的 AI 工具") }
            return L10n.tr("PNG 图片 · 含 AI 用量 · 仅在本机生成")
        }
        return L10n.tr("PNG 图片 · 已保存记录 · 仅在本机生成")
    }

    var body: some View {
        let _ = interfaceLanguage.language
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.tr("分享键盘足迹")).font(.system(size: 17, weight: .semibold))
                    Text(report?.dateLabel ?? L10n.tr("正在准备所选时段…"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: onClose) { Image(systemName: "xmark").frame(width: 22, height: 22) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help(L10n.tr("关闭分享预览"))
                    .accessibilityLabel(L10n.tr("关闭分享预览")).disabled(isSaving)
            }
            Group {
                if let preview {
                    ScrollView {
                        Image(nsImage: preview.image).resizable().interpolation(.high).scaledToFit()
                            .accessibilityLabel(L10n.tr("所选时段的活动时间线、键盘热力图和应用分布"))
                    }
                    .transition(reduceMotion ? .identity : WorkspaceMotion.detailTransition)
                } else if isLoading {
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.small)
                        Text(L10n.tr("正在生成图片…")).font(.callout).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "photo.badge.exclamationmark").font(.title).foregroundStyle(.secondary)
                        Text(errorMessage ?? L10n.tr("暂时无法生成图片")).font(.callout).multilineTextAlignment(.center)
                        Button(L10n.tr("重试")) { retry += 1 }
                    }
                    .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity).frame(height: 410)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.07)))

            if rendered != nil, let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Text(feedback ?? note)
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button {
                    do {
                        guard let preview else { return }
                        try preview.copy()
                        errorMessage = nil
                        feedback = L10n.tr("已复制图片")
                    } catch { errorMessage = error.localizedDescription }
                } label: { Label(L10n.tr("复制"), systemImage: "doc.on.doc") }
                .accessibilityIdentifier("activity-share-copy")
                Button(action: download) { Label(L10n.tr("下载"), systemImage: "arrow.down.to.line") }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("activity-share-download")
            }
            .disabled(preview == nil || isSaving)
        }
        .padding(18).frame(width: 540)
        .background(Color(nsColor: .windowBackgroundColor))
        .interactiveDismissDisabled(isSaving)
        .task(id: Request(language: interfaceLanguage.language, enabled: ai.enabled, retry: retry)) {
            await generate()
        }
    }

    private func generate() async {
        isLoading = true
        rendered = nil
        errorMessage = nil
        feedback = nil
        defer { if !Task.isCancelled { isLoading = false } }
        do {
            let selected = range
            let now = referenceDate
            let summaries = ai.shareSummaries
            let result: ActivityShareSnapshot
            if let report, Set(report.series.byTool.keys) == Set(summaries.keys) {
                result = report
            } else {
                result = try await Task.detached(priority: .userInitiated) {
                    try ActivityShareSnapshot.load(range: selected, now: now, summaries: summaries)
                }.value
            }
            try Task.checkCancellation()
            var identities: [String: ApplicationIdentityCache.Identity] = [:]
            for segment in result.distribution.segments {
                if case .app(let id) = segment.id {
                    identities[id] = ApplicationIdentityCache.shared.identity(for: id)
                }
            }
            let picture = try await ActivityShareImage.render(report: result, identities: identities)
            try Task.checkCancellation()
            guard result.series.isAuthorized(by: ai.enabled) else { return }
            report = result
            withAnimation(reduceMotion ? nil : WorkspaceMotion.detailChange) { rendered = picture }
        } catch is CancellationError {
            // Dismissing the popover must not publish a late preview.
        } catch { errorMessage = error.localizedDescription }
    }

    private func download() {
        guard let rendered = preview, let report, !isSaving else { return }
        let panel = NSSavePanel()
        panel.title = L10n.tr("保存键盘足迹")
        panel.prompt = L10n.tr("保存")
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = report.filename
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        isSaving = true
        let completion: (NSApplication.ModalResponse) -> Void = { response in
            isSaving = false
            guard response == .OK, let url = panel.url, report.series.isAuthorized(by: ai.enabled) else { return }
            do {
                try rendered.save(to: url)
                errorMessage = nil
                feedback = L10n.tr("图片已保存")
            } catch { errorMessage = L10n.tr("保存失败：\(error.localizedDescription)") }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: completion) }
        else { panel.begin(completionHandler: completion) }
    }
}
