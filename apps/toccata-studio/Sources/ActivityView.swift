import Combine
import SwiftUI

struct ActivityDashboardSelection: Equatable {
    var range: ActivityRange
    var timeline: ActivityTimelineSelection = .followRange
    private(set) var returnRange: ActivityRange?

    init(range: ActivityRange) { self.range = range }

    var timelineRange: ActivityRange {
        if case .range(let override) = timeline { return override }
        return range
    }

    mutating func select(_ range: ActivityRange) {
        self = Self(range: range)
    }

    mutating func inspect(_ day: Date) {
        // Browsing several days should still return to the original period in one click.
        if returnRange == nil { returnRange = range }
        range = .custom(CalendarDateRange(start: day, end: day))
        timeline = .followRange
    }

    mutating func restore() {
        if let returnRange { select(returnRange) }
    }
}

@MainActor
struct ActivityView: View {
    @ObservedObject private var interfaceLanguage = LanguageSettings.shared
    let refresher: LiveRefresher
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Environment(\.workspacePageActive) private var isActive
    @State private var selection: ActivityDashboardSelection
    @State private var displayed: ActivityDashboardSelection
    @State private var snapshot = ActivitySnapshot()
    @State private var timelineSnapshot = ActivitySnapshot()
    @State private var distribution = AppUsageDistribution(apps: [])
    @State private var identities: [String: ApplicationIdentityCache.Identity] = [:]
    @State private var loadedDay = Calendar.current.startOfDay(for: Date())
    @State private var hasLoaded = false
    @State private var loadedGeneration: Int?
    @State private var reloadTask: Task<Void, Never>?
    @State private var refreshPending = false
    @State private var showProgress = false
    @State private var showsRangeCalendar = false
    @State private var showsCalculation = false
    @State private var showsShare = false
    @State private var shareReferenceDate = Date()

    init(initialRange: ActivityRange = .today, refresher: LiveRefresher) {
        self.refresher = refresher
        let initial = ActivityDashboardSelection(range: initialRange)
        _selection = State(initialValue: initial)
        _displayed = State(initialValue: initial)
    }

    private var interval: DateInterval { displayed.range.interval(now: loadedDay, calendar: .current) }

    private var dates: CalendarDateRange {
        CalendarDateRange(start: interval.start, end: interval.end.addingTimeInterval(-1))
    }

    private var updating: Bool { !hasLoaded || selection != displayed }

    var body: some View {
        let _ = interfaceLanguage.language
        StableWidthScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header.unredacted()
                summary
                AppUsageDistributionView(distribution: distribution, identities: identities, interval: interval)
                    .dashboardCard()
                CalendarHeatmapView(refresher: refresher, isActive: isActive, selectedDay: dates.start == dates.end ? dates.start : nil) { day in
                    selection.inspect(day)
                }
                .dashboardCard()
                .unredacted()
                if hasLoaded {
                    ActivityTimelineView(snapshot: timelineSnapshot, range: displayed.timelineRange,
                                         selection: $selection.timeline, referenceDate: loadedDay)
                        .dashboardCard()
                        .zIndex(1)
                    keyboardSection.dashboardCard()
                } else {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(Color.primary.opacity(0.04))
                        .frame(height: 104)
                        .accessibilityHidden(true)
                }
            }
            .redacted(reason: hasLoaded ? [] : .placeholder)
            .padding(28)
            .frame(maxWidth: 1120, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: isActive) {
            guard isActive else {
                stopRefreshing()
                showsShare = false
                showsCalculation = false
                showsRangeCalendar = false
                return
            }
            if updating || loadedGeneration != refresher.generation || needsClockRefresh { reload() }
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
                if needsClockRefresh { reload() }
            }
        }
        .onDisappear(perform: stopRefreshing)
        .onValueChange(of: selection) { reload() }
        .onReceive(refresher.$generation.dropFirst()) { reload(generation: $0) }
        .task(id: isActive && updating) {
            guard isActive && updating else { showProgress = false; return }
            do { try await Task.sleep(nanoseconds: 180_000_000) } catch { return }
            if !Task.isCancelled { showProgress = true }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Text(L10n.tr("键盘与应用")).font(.system(size: 28, weight: .bold))
                Spacer(minLength: 4)
                if showProgress {
                    ProgressView().controlSize(.small).accessibilityLabel(L10n.tr("正在更新所选时段"))
                }
                shareButton
            }
            HStack(spacing: 14) {
                rangeSelector
                Text(dateLabel).foregroundStyle(.secondary).font(.callout.monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
                if displayed.returnRange != nil {
                    Button { selection.restore() } label: {
                        ViewThatFits(in: .horizontal) {
                            Label(L10n.tr("返回原时段"), systemImage: "arrow.uturn.backward").fixedSize()
                            Image(systemName: "arrow.uturn.backward").frame(width: 24, height: 24)
                        }
                    }
                    .accessibilityLabel(L10n.tr("返回原时段"))
                    .buttonStyle(.plain).font(.callout).foregroundStyle(Color.accentColor)
                    .help(L10n.tr("返回原时段"))
                    .transition(.opacity)
                }
            }
        }
        .unredacted()
    }

    private var shareButton: some View {
        Button {
            shareReferenceDate = Date()
            showsShare = true
        } label: {
            Label(L10n.tr("分享"), systemImage: "square.and.arrow.up")
                .font(.callout.weight(.medium))
                .padding(.horizontal, 12).frame(height: 30)
                .foregroundStyle(Color.accentColor)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .disabled(updating)
        .accessibilityIdentifier("activity-share")
        .help(L10n.tr("分享所选时段的键盘、应用和已启用的 AI 活动"))
        .popover(isPresented: $showsShare, arrowEdge: .bottom) {
            ActivitySharePopover(range: displayed.range, referenceDate: shareReferenceDate,
                                 onClose: { showsShare = false })
        }
    }

    private var rangeSelector: some View {
        let draft = dates.limitedCustomRange()
        let custom = ActivityRange.custom(draft)
        let binding = Binding<ActivityRange>(
            get: { if case .custom = selection.range { return custom }; return selection.range },
            set: { option in
                if case .custom = option { showsRangeCalendar = true }
                else { selection.select(option) }
            })
        return WorkspaceSegmentedControl(title: L10n.tr("时间范围"), selection: binding,
                                         options: ActivityRange.keyboardPresets + [custom],
                                         optionTitle: { $0 == .lastSevenDays ? L10n.tr("近 7 天") : $0.rawValue })
            .popover(isPresented: $showsRangeCalendar, arrowEdge: .bottom) {
                CalendarDateRangePicker(initialRange: draft, referenceDate: Date(),
                    onCancel: { showsRangeCalendar = false },
                    onApply: { dates in
                        selection.select(.custom(dates.limitedCustomRange()))
                        showsRangeCalendar = false
                    })
            }
    }

    private var dateLabel: String {
        if dates.start == dates.end {
            return dates.start.formatted(.dateTime.year().month().day().weekday().locale(L10n.locale))
        }
        return (dates.start..<dates.end).formatted(.interval.year().month().day().locale(L10n.locale))
    }

    private var summary: some View {
        HStack(spacing: 24) {
            metric(L10n.tr("键盘活跃时间"), value: Formatters.duration(ms: snapshot.activeMs),
                   hint: L10n.tr("合并连续输入与按住区间"), showsInfo: true)
            Divider()
            metric(L10n.tr("按键次数"), value: snapshot.keyCount.formatted(),
                   hint: L10n.tr("包含修饰键，过滤长按重复"))
            Divider()
            metric(L10n.tr("语音输出估算 · Fn"), value: Formatters.duration(ms: snapshot.fnMs),
                   hint: L10n.tr("按 Fn 累计按住时间估算"))
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 20).padding(.vertical, 14)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
    }

    private func metric(_ title: String, value: String, hint: String, showsInfo: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(title)
                if showsInfo {
                    Button { showsCalculation.toggle() } label: {
                        Image(systemName: "info.circle")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.tr("关于这些数字"))
                    .popover(isPresented: $showsCalculation) { calculationNote.frame(width: 320).padding(16) }
                }
            }
            .font(.callout.weight(.medium)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 25, weight: .semibold).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(hint)
    }

    private var keyboardSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            KeyboardActivityHeader(title: L10n.tr("键盘热力图"), totalCount: snapshot.keyCount, counts: snapshot.keyCounts)
            LiveKeyboardHeatmapView(refresher: refresher, counts: snapshot.keyCounts, totalCount: snapshot.keyCount,
                                    fnMs: snapshot.fnMs, periodDescription: keyboardPeriodDescription)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 4)
            if snapshot.keyCounts.isEmpty {
                Text(snapshot.errorMessage == nil ? L10n.tr("\(keyboardPeriodDescription)没有按键记录。") : L10n.tr("暂无可读取的键盘记录。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var calculationNote: some View {
        let policy = ActivityPolicy.load()
        return VStack(alignment: .leading, spacing: 8) {
            Label(L10n.tr("关于这些数字"), systemImage: "info.circle")
                .font(.callout.weight(.medium))
            Text(L10n.tr("每次有效按下覆盖后续 \(policy.activityWindowMs / 1000) 秒，持续按住按键的时间也计入；重叠区间只计算一次，未被覆盖的停顿不计入。Fn 只统计实际按住时长。"))
            Text(L10n.tr("键盘活跃时间是一种使用时间估算，阅读、看视频或仅用鼠标时可能没有记录。Fn 时长用于估算你的语音输出，也可能包含快捷键操作；Toccata 不检测录音。"))
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 3)
    }

    private var keyboardPeriodDescription: String {
        switch displayed.range {
        case .today: return L10n.tr("今天")
        case .yesterday: return L10n.tr("昨天")
        default: return L10n.tr("所选时段")
        }
    }

    private var needsClockRefresh: Bool {
        !Calendar.current.isDateInToday(loadedDay) ||
            (refresher.isConnected && !ActivityCalculator.openLiveKeys(refresher.liveEvents).isEmpty)
    }

    private func stopRefreshing() {
        reloadTask?.cancel()
        reloadTask = nil
        refreshPending = false
    }

    private func reload(generation: Int? = nil) {
        guard isActive else { return }
        guard reloadTask == nil else {
            refreshPending = true
            return
        }
        let generation = generation ?? refresher.generation
        let request = selection
        let events = refresher.liveEvents
        let connected = refresher.isConnected
        let now = Date()
        reloadTask = Task {
            let (activity, timeline, apps) = await Task.detached(priority: .userInitiated) {
                let repository = ActivityRepository()
                let result = repository.dashboard(range: request.range, now: now, liveEvents: events,
                                                  liveConnected: connected)
                let timeline = request.timelineRange == request.range ? result.activity : repository.snapshot(
                    range: request.timelineRange, now: now, liveEvents: events, liveConnected: connected
                )
                return (result.activity, timeline, AppUsageDistribution(apps: result.apps))
            }.value
            guard !Task.isCancelled else { return }
            // Coalesce live refreshes. A late result must never relabel another period's data.
            if request == selection {
                var visible: [String: ApplicationIdentityCache.Identity] = [:]
                for segment in apps.segments {
                    if case .app(let bundleID) = segment.id {
                        visible[bundleID] = ApplicationIdentityCache.shared.identity(for: bundleID)
                    }
                }
                let animate = hasLoaded && displayed != request && !reduceMotion
                withAnimation(animate ? WorkspaceMotion.branchChange : nil) {
                    displayed = request
                    snapshot = activity
                    timelineSnapshot = timeline
                    distribution = apps
                    identities = visible
                    loadedDay = Calendar.current.startOfDay(for: now)
                    loadedGeneration = generation
                    hasLoaded = true
                }
            }
            reloadTask = nil
            if refreshPending {
                refreshPending = false
                reload()
            }
        }
    }
}

private extension View {
    func dashboardCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return padding(.horizontal, 20).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.07)))
    }
}
