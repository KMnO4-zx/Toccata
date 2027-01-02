import SwiftUI

@MainActor
struct AIActivityView: View {
    @ObservedObject var store: AIActivityStore = .shared
    var isActive: Bool = true
    @ObservedObject private var language = LanguageSettings.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showSettings = false

    var body: some View {
        let _ = language.language
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(L10n.tr("AI 活动")).font(.system(size: 28, weight: .bold))
                        if store.enabled.isEmpty {
                            Text(L10n.tr("对照键盘输入与 AI 用量，回顾工作节奏。"))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if !store.enabled.isEmpty {
                        AIUsageRefreshControl(store: store, isActive: isActive)
                        Button { showSettings.toggle() } label: {
                            Label(L10n.tr("管理工具"), systemImage: "slider.horizontal.3")
                        }
                        .popover(isPresented: $showSettings) {
                            AISourceSettingsView(store: store).padding(18).frame(width: 370)
                        }
                        .accessibilityIdentifier("ai-activity-manage")
                    }
                }
                if store.cleanupFailed {
                    Text(L10n.tr("部分本地统计未能清除，请检查数据目录的写入权限。"))
                        .foregroundStyle(.secondary)
                }
                if store.enabled.isEmpty {
                    AIConsentView(store: store, isActive: isActive)
                        .padding(.top, 12)
                        .transition(WorkspaceMotion.detailTransition)
                } else {
                    AIActivityDashboard(store: store, showSettings: $showSettings, isActive: isActive)
                        .transition(WorkspaceMotion.detailTransition)
                }
            }
            .padding(28)
            .frame(maxWidth: 1120, alignment: .leading)
            .frame(maxWidth: .infinity)
            .animation(reduceMotion ? nil : WorkspaceMotion.pageChange, value: store.enabled.isEmpty)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .background(TaskScrollerStyle())
        .onChange(of: store.enabled.isEmpty) { if $0 { showSettings = false } }
        .onChange(of: isActive) { if !$0 { showSettings = false } }
        // The workspace keeps visited pages mounted. Refresh on each entry,
        // independently of the slower polling loop and its keyboard snapshot.
        .task(id: isActive) {
            guard isActive, !Task.isCancelled else { return }
            store.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { event in
            guard isActive, event.object is WorkbenchWindow else { return }
            if store.enabled.isEmpty { store.detect() }
            else { store.refresh() }
        }
    }
}

@MainActor
private struct AIUsageRefreshControl: View {
    @ObservedObject var store: AIActivityStore
    let isActive: Bool
    @ObservedObject private var language = LanguageSettings.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showProgress = false
    @State private var feedback: Feedback = .idle

    private enum Feedback { case idle, requested, complete }

    private var busy: Bool {
        isActive && store.importing != nil && (showProgress || feedback == .requested || store.lastChecked == nil)
    }

    private var needsRetry: Bool {
        store.summaries.values.contains { $0.unavailable || $0.cacheFailure }
    }

    private var title: String {
        if busy { return L10n.tr("刷新中") }
        if needsRetry { return L10n.tr("重试") }
        return feedback == .complete ? L10n.tr("已刷新") : L10n.tr("刷新")
    }

    var body: some View {
        let _ = language.language
        HStack(spacing: 12) {
            Group {
                if busy, let tool = store.importing {
                    Text(L10n.tr("正在同步 \(tool.title)…"))
                } else if let date = store.lastChecked {
                    Text(L10n.tr("上次检查 \(date.formatted(date: .omitted, time: .shortened))"))
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            Button {
                store.refresh()
                if store.importing != nil { feedback = .requested }
            } label: {
                // Reserve space for the longest label, so adjacent buttons stay put.
                ZStack {
                    Label(L10n.tr("刷新中"), systemImage: "arrow.clockwise").hidden().accessibilityHidden(true)
                    HStack(spacing: 5) {
                        icon.frame(width: 14, height: 14)
                        Text(title)
                    }
                }
                .fixedSize()
            }
            .disabled(busy)
            .help(L10n.tr("打开 AI 活动时会自动刷新，也可点击立即检查已开启的工具。"))
            .accessibilityIdentifier("ai-activity-refresh")
            .accessibilityLabel(busy || needsRetry ? title : L10n.tr("刷新用量"))
            .animation(reduceMotion ? nil : WorkspaceMotion.editFocus, value: feedback)
        }
        .onChange(of: isActive) { if !$0 { feedback = .idle } }
        .onChange(of: store.enabled) { _ in feedback = .idle }
        .onChange(of: store.lastChecked) { date in
            if date != nil, feedback == .requested { feedback = .complete }
        }
        .task(id: feedback) {
            guard feedback == .complete else { return }
            do { try await Task.sleep(for: .seconds(1.4)) } catch { return }
            feedback = .idle
        }
        .task(id: isActive && store.importing != nil) {
            // Keep short automatic checks quiet, while clicks respond immediately.
            showProgress = false
            guard isActive, store.importing != nil else { return }
            do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
            showProgress = true
        }
    }

    @ViewBuilder private var icon: some View {
        if busy {
            if reduceMotion { Image(systemName: "hourglass") }
            else { ProgressView().controlSize(.small) }
        } else if needsRetry {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
        } else if feedback == .complete {
            Image(systemName: "checkmark").foregroundStyle(.green)
        } else {
            Image(systemName: "arrow.clockwise")
        }
    }
}

@MainActor
private struct AIActivityDashboard: View {
    let store: AIActivityStore
    @Binding var showSettings: Bool
    let isActive: Bool
    @EnvironmentObject private var refresher: LiveRefresher

    // Only forward permission changes. The chart reads the live event buffer
    // on its own schedule, not whenever the keyboard publishes another batch.
    var body: some View {
        AIActivityContent(store: store, showSettings: $showSettings, isActive: isActive,
                          refresher: refresher, captureEnabled: refresher.captureEnabled,
                          permissionRequired: refresher.permissionRequired)
    }
}

@MainActor
private struct AIActivityContent: View {
    @ObservedObject var store: AIActivityStore
    @Binding var showSettings: Bool
    let isActive: Bool
    let refresher: LiveRefresher
    let captureEnabled: Bool
    let permissionRequired: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("aiActivity.showRhythmCurves") private var prefersCurves = true
    @State private var range: ActivityRange = .lastSevenDays
    @State private var tool: AIHarness?
    @State private var calendarOpen = false
    @State private var now = Date()
    @State private var keyboard: ActivitySnapshot?
    @State private var keyboardInterval: DateInterval?
    @State private var keyboardGeneration: Int?
    @State private var visibleRange: ActivityRange?
    @State private var loadingRange = false
    @State private var plotted: ChartResult?
    @State private var granularities: [AITrendSpan: AITrendGranularity] = [:]

    private struct ChartResult: Equatable {
        let series: AIActivitySeries
        let rhythm: AIRhythm?
        let optionsSpan: AITrendSpan
    }

    // Publish the time axis, raw counts and rhythm from the same snapshot.
    private struct ChartRequest: Equatable {
        let interval: DateInterval
        let optionsSpan: AITrendSpan
        let granularity: AITrendGranularity
        let showsRhythm: Bool
        let now: Date
        let captureAvailable: Bool
        let summaries: [AIHarness: AISourceSummary]
        let tool: AIHarness?
    }

    private var available: [AIHarness] { AIHarness.allCases.filter(store.enabled.contains) }
    private var requested: DateInterval { range.interval(now: now, calendar: .current) }

    var body: some View {
        let presented = visibleRange ?? range
        let interval = presented.interval(now: now, calendar: .current)
        let span = presented.trendSpan(for: interval)
        let step = granularities[span] ?? presented.rhythmGranularity ?? span.defaultGranularity
        let request = isActive && keyboard != nil ? ChartRequest(interval: interval, optionsSpan: span,
            granularity: step, showsRhythm: presented.rhythmGranularity == step, now: now,
            captureAvailable: captureEnabled && !permissionRequired,
            summaries: store.summaries, tool: tool) : nil
        VStack(alignment: .leading, spacing: 16) {
            filters
            status
            if let plotted, plotted.series.isAuthorized(by: store.enabled) {
                let series = plotted.series
                AIComparisonView(series: series, rhythm: plotted.rhythm, optionsSpan: plotted.optionsSpan,
                                 tool: series.tool, now: now, loadingRange: loadingRange,
                                 prefersCurves: $prefersCurves) {
                    granularities[plotted.optionsSpan] = $0
                }
                if series.byModel.values.contains(where: { $0.totalTokens > 0 }) {
                    AIModelDistributionView(byModel: series.byModel)
                }
                AIToolDistributionView(byTool: series.byTool, selection: $tool)
            } else {
                // Reserve the cards while the first aggregation runs. Never flash
                // zero usage or a chart from a source whose access was revoked.
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.primary.opacity(0.04))
                    .frame(height: 403)
                    .accessibilityHidden(true)
                ForEach(0..<2, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 14)
                        .fill(Color.primary.opacity(0.04))
                        .frame(height: 124)
                        .accessibilityHidden(true)
                }
            }
            Label(L10n.tr("全机按键包含所有应用。总 Token 包含未缓存输入、输出（含推理）、缓存读取和缓存写入，仅统计本机有记录的调用。"),
                  systemImage: "info.circle")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        // The curve legend changes the trend card's height. Move both share
        // cards and the footer in the same transaction as the plot.
        .animation(reduceMotion ? nil : AIComparisonView.styleAnimation, value: prefersCurves)
        .onChange(of: store.enabled) { enabled in
            if let tool, !enabled.contains(tool) { self.tool = nil }
            if let plotted, !plotted.series.isAuthorized(by: enabled) {
                self.plotted = nil
            }
        }
        .onChange(of: isActive) { if !$0 { calendarOpen = false } }
        .task(id: request) {
            guard let request, !Task.isCancelled else { return }
            let snapshot = keyboard
            let calendar = Calendar.current
            let result = await Task.detached(priority: .userInitiated) {
                let series = AIActivitySeries(interval: request.interval, now: request.now, calendar: calendar,
                    keyboard: snapshot, captureAvailable: request.captureAvailable, summaries: request.summaries,
                    tool: request.tool, granularity: request.granularity)
                return ChartResult(series: series, rhythm: request.showsRhythm ? AIRhythm(series: series) : nil,
                                   optionsSpan: request.optionsSpan)
            }.value
            guard !Task.isCancelled, result.series.isAuthorized(by: store.enabled) else { return }
            if plotted != result { plotted = result }
        }
        .task(id: isActive ? range : nil) {
            guard isActive else { return }
            let selected = range
            // Reuse the existing per-day buckets immediately when zooming in.
            // Otherwise keep both tracks and their date label together until ready.
            if let loaded = keyboardInterval {
                if keyboard?.errorMessage == nil, loaded.start <= requested.start, loaded.end >= requested.end {
                    visibleRange = selected
                }
                // Switching back within the polling interval shouldn't start
                // another database read unless the local day or input changed.
                let current = Date()
                let fresh = loaded == selected.interval(now: current, calendar: .current)
                    && keyboardGeneration == refresher.generation && keyboard?.errorMessage == nil
                let remaining = min(5, max(0, 5 - current.timeIntervalSince(now)))
                do { try await Task.sleep(for: .seconds(fresh ? remaining : 0.09)) }
                catch { return }
            }
            while !Task.isCancelled {
                let reference = Date()
                let generation = refresher.generation
                let events = refresher.liveEvents
                let connected = refresher.isConnected
                let calendar = Calendar.current
                let bounds = selected.interval(now: reference, calendar: calendar)
                store.refresh(after: 12)
                let result = await Task.detached(priority: .utility) {
                    ActivityRepository(calendar: calendar).snapshot(range: selected, now: reference,
                        liveEvents: events, liveConnected: connected)
                }.value
                guard !Task.isCancelled, selected == range else { return }
                now = reference
                keyboard = result
                keyboardInterval = bounds
                keyboardGeneration = generation
                visibleRange = selected
                do { try await Task.sleep(nanoseconds: 5_000_000_000) }
                catch { return }
            }
        }
        .task(id: isActive && (keyboard == nil || interval != requested)) {
            guard isActive, keyboard == nil || interval != requested else { loadingRange = false; return }
            do { try await Task.sleep(nanoseconds: 200_000_000) }
            catch { return }
            if !Task.isCancelled { loadingRange = true }
        }
    }

    private var filters: some View {
        let draft = CalendarDateRange(start: requested.start, end: requested.end.addingTimeInterval(-1))
        let custom = ActivityRange.custom(draft)
        let selection = Binding<ActivityRange>(
            get: { if case .custom = range { return custom }; return range },
            set: { option in
                if case .custom = option { calendarOpen = true }
                else { range = option }
            })
        return HStack(spacing: 10) {
            WorkspaceSegmentedControl(title: L10n.tr("时间范围"), selection: selection,
                                      options: ActivityRange.aiPresets + [custom], optionTitle: { $0.rawValue })
                .popover(isPresented: $calendarOpen, arrowEdge: .bottom) {
                    CalendarDateRangePicker(initialRange: draft, referenceDate: Date(),
                        onCancel: { calendarOpen = false },
                        onApply: { range = .custom($0.limitedCustomRange()); calendarOpen = false })
                }
            Spacer(minLength: 0)
            SettingsPopoverPicker(title: L10n.tr("AI 工具"), options: [nil] + available.map { Optional($0) },
                                  selection: $tool, optionTitle: { $0?.title ?? L10n.tr("全部工具") },
                                  popoverWidth: 210)
                .accessibilityIdentifier("ai-activity-filter")
        }
    }

    @ViewBuilder private var status: some View {
        let unavailable = available.filter { store.summaries[$0]?.unavailable == true }
        let newTools = store.newSources
        let cacheFailure = store.summaries.values.contains(where: \.cacheFailure)
        let keyboardUnavailable = keyboard?.errorMessage != nil || permissionRequired
        if !newTools.isEmpty || !unavailable.isEmpty || cacheFailure || keyboardUnavailable {
            VStack(alignment: .leading, spacing: 8) {
                if !newTools.isEmpty {
                    HStack {
                        Label(L10n.tr("发现新工具 \(newTools.map(\.title).joined(separator: ", "))"), systemImage: "sparkles")
                        Button(L10n.tr("管理工具")) { showSettings = true }
                    }
                }
                if !unavailable.isEmpty {
                    let names = unavailable.map(\.title).joined(separator: ", ")
                    Label(L10n.tr("\(names) 的记录暂时无法完整读取，已保留可用数据。"), systemImage: "exclamationmark.triangle")
                }
                if cacheFailure {
                    Label(L10n.tr("本地统计未能保存，下次启动时将重新导入。"), systemImage: "externaldrive.badge.exclamationmark")
                }
                if keyboardUnavailable {
                    Label(L10n.tr("键盘记录不可用时，仍可查看 AI 用量。"), systemImage: "keyboard")
                }
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

extension View {
    func aiActivityCard() -> some View {
        padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.07)))
    }
}
