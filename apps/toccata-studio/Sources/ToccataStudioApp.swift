import SwiftUI
import AppKit

#if !TOCCATA_DEMO
@main
@MainActor
struct ToccataStudioApp: App {
    @ObservedObject private var interfaceLanguage = LanguageSettings.shared
    @NSApplicationDelegateAdaptor(ToccataApplicationDelegate.self) private var application

    var body: some Scene {
        let _ = interfaceLanguage.language
        Settings {
            GeneralSettingsView(openAbout: application.openAbout)
                .environmentObject(application.appearance)
                .environmentObject(application.loginItems)
                .environmentObject(application.dockIcon)
                .environmentObject(application.hydrationReminders)
                .frame(width: 700, height: 740)
                .languageChangeTransition()
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button(L10n.tr("关于 Toccata")) { application.openAbout() }
            }
            CommandGroup(replacing: .newItem) {
                Button(L10n.tr("打开工作台")) {
                    application.openWorkbench()
                }
                .keyboardShortcut("1", modifiers: .command)
            }
        }
    }
}
#endif

// Only controls that handle focus or live feedback need to observe this.
// Changing isEnabled for the whole page also invalidates every keycap and bar.
private enum WorkspacePageActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var workspacePageActive: Bool {
        get { self[WorkspacePageActiveKey.self] }
        set { self[WorkspacePageActiveKey.self] = newValue }
    }
}

/// Load each dashboard on first use. Keep its scroll position and filters for
/// this window, and animate the page as a whole without animating its charts.
struct WorkspaceActivityPage<Content: View>: View {
    let isActive: Bool
    @ViewBuilder let content: () -> Content
    @State private var visited = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if isActive || visited {
            content()
                .environment(\.workspacePageActive, isActive)
                .allowsHitTesting(isActive)
                .accessibilityHidden(!isActive)
                .animation(nil, value: isActive)
                .opacity(isActive ? 1 : 0)
                .animation(reduceMotion ? nil : WorkspaceMotion.detailChange, value: isActive)
                .transition(.opacity)
                .onAppear { visited = true }
        }
    }
}

// Forward the live event source by reference. Publishing a new batch doesn't
// have to rebuild either page or the keyboard's transient feedback overlay.
private struct WorkspaceDashboards: View, Equatable {
    @EnvironmentObject private var refresher: LiveRefresher
    let section: WorkspaceSection
    let initialRange: ActivityRange

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.section == rhs.section && lhs.initialRange == rhs.initialRange
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            WorkspaceActivityPage(isActive: section == .activity) {
                ActivityView(initialRange: initialRange, refresher: refresher)
            }
            WorkspaceActivityPage(isActive: section == .aiActivity) {
                AIActivityView(isActive: section == .aiActivity)
            }
        }
    }
}

@MainActor
struct ContentView: View {
    @ObservedObject private var interfaceLanguage = LanguageSettings.shared
    @EnvironmentObject private var tasks: TaskStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selection: WorkspaceSection? = .tasks
    @State private var taskPeriod: TaskReviewPeriod = .thisWeek
    @State private var selectedTaskID: String?
    @State private var isOpeningTasks = false
    @State private var homeNavigationFailed = false
    @Binding var requestedSection: String?
    private let openAbout: () -> Void
    private let initialActivityRange: ActivityRange

    init(requestedSection: Binding<String?> = .constant(nil),
         initialSection: WorkspaceSection = .tasks, initialTaskID: String? = nil,
         initialActivityRange: ActivityRange = .today, openAbout: @escaping () -> Void) {
        _requestedSection = requestedSection
        _selection = State(initialValue: initialSection)
        _selectedTaskID = State(initialValue: initialTaskID)
        self.initialActivityRange = initialActivityRange
        self.openAbout = openAbout
    }

    private var section: WorkspaceSection { selection ?? .tasks }
    private var openCount: Int { tasks.tasks.filter { $0.parentID == nil && !$0.isCompleted }.count }
    private var showsTaskWorkspace: Bool {
        switch section {
        case .tasks, .inbox, .taskCalendar, .review: return true
        case .activity, .aiActivity, .generalSettings: return false
        }
    }

    var body: some View {
        let _ = interfaceLanguage.language
        workspaceContainer
        .font(.system(size: 13))
        .tint(.accentColor)
        .background(TaskScrollerStyle())
        .background(ActivityKeyboardInputScope(isActive: section == .activity))
        .languageChangeTransition()
        .onAppear(perform: openRequestedSection)
        .onChange(of: requestedSection) { _ in openRequestedSection() }
        .onChange(of: tasks.tasks.map(\.id)) { ids in
            if let selectedTaskID, !ids.contains(selectedTaskID) { self.selectedTaskID = nil }
        }
        .alert(L10n.tr("任务修改尚未保存"), isPresented: $homeNavigationFailed) {
            Button(L10n.tr("好"), role: .cancel) {}
        } message: {
            Text(L10n.tr("请先重试保存，再返回任务页面。"))
        }
    }

    @ViewBuilder
    private var workspaceContainer: some View {
#if TOCCATA_DEMO
        // AppKit's vibrant sidebar cannot be cached offscreen. Reuse its exact
        // SwiftUI content in an opaque container for the demo image exporter.
        HStack(spacing: 0) {
            sidebar.frame(width: 205)
                .background(Color(nsColor: .windowBackgroundColor))
            Divider()
            mainPage
        }
#else
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 190, ideal: 205, max: 240)
        } detail: {
            mainPage
        }
#endif
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: openTasks) {
                HStack(spacing: 10) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.title2)
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Toccata").font(.title3.weight(.semibold))
                        Text(L10n.tr("记下想法，看见投入")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(20)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.tr("回到任务"))
            .accessibilityLabel(L10n.tr("Toccata，回到任务"))
            WorkspaceSidebar(selection: $selection, openCount: openCount)
            SidebarFooterView(openAbout: openAbout)
        }
    }

    private var mainPage: some View {
        ZStack(alignment: .topLeading) {
            if showsTaskWorkspace {
                WorkspaceSplitView {
                    workspacePage
                        .id(section)
                        .transition(WorkspaceMotion.pageTransition)
                } detail: {
                    workspaceDetail
                        .id(section)
                        .transition(WorkspaceMotion.pageTransition)
                }
                .transition(.opacity)
            } else if section == .generalSettings {
                GeneralSettingsView(openAbout: openAbout)
                    .transition(WorkspaceMotion.pageTransition)
            }
            WorkspaceDashboards(section: section, initialRange: initialActivityRange)
                .equatable()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .animation(reduceMotion ? nil : WorkspaceMotion.pageChange, value: section)
    }

    @ViewBuilder
    private var workspacePage: some View {
        switch section {
        case .tasks: TasksView(mode: .tasks, selection: $selectedTaskID, taskPeriod: $taskPeriod)
        case .inbox: TasksView(mode: .inbox, selection: $selectedTaskID)
        case .taskCalendar: TaskCalendarView(selection: $selectedTaskID)
        case .review: TasksView(mode: .review, selection: $selectedTaskID)
        case .activity, .aiActivity, .generalSettings: EmptyView()
        }
    }

    private var workspaceDetail: some View {
        ZStack(alignment: .topLeading) {
            workspaceDetailContent
                .id(selectedTaskID)
                .transition(reduceMotion ? .identity : WorkspaceMotion.detailTransition)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Scope the animation to task selection, not draft edits or completion.
        .animation(reduceMotion ? nil : WorkspaceMotion.detailChange, value: selectedTaskID)
    }

    @ViewBuilder
    private var workspaceDetailContent: some View {
        if let selectedTaskID, let task = tasks.task(id: selectedTaskID) {
            TaskDetailView(task: task, onSelect: { self.selectedTaskID = $0 })
        } else if section == .taskCalendar {
            TaskPlaceholder(
                symbol: "calendar.badge.clock",
                title: L10n.tr("把任务放回时间里"),
                message: L10n.tr("选择日期查看当天的记录，\n点击任务即可编辑详情与子任务。")
            )
        } else {
            TaskPlaceholder(
                symbol: "text.alignleft",
                title: L10n.tr("留一点空间给思路"),
                message: L10n.tr("选择任务，补充详情、拆分子任务，\n或用 Markdown 整理背景与想法。")
            )
        }
    }

    private func openRequestedSection() {
        guard let name = requestedSection else { return }
        // Keep earlier navigation requests working after consolidating the pages.
        let destination: WorkspaceSection?
        switch name {
        case "本周任务", "本周":
            taskPeriod = .thisWeek
            destination = .tasks
        case "最近 7 天", "最近7天":
            taskPeriod = .lastSevenDays
            destination = .tasks
        default:
            destination = WorkspaceSection.destination(named: name)
        }
        guard let destination else { return }
        selection = destination
        requestedSection = nil
    }

    private func openTasks() {
        guard section != .tasks, !isOpeningTasks else { return }
        let originalSection = section
        isOpeningTasks = true
        NSApp.keyWindow?.makeFirstResponder(nil)
        Task { @MainActor in
            defer { isOpeningTasks = false }
            guard await PendingEdits.shared.flushAll() else {
                homeNavigationFailed = true
                return
            }
            // A later sidebar choice takes precedence over an in-flight save.
            guard section == originalSection else { return }
            withAnimation(reduceMotion ? nil : WorkspaceMotion.pageChange) {
                selection = .tasks
            }
        }
    }

}

extension View {
    @ViewBuilder
    func onValueChange<V: Equatable>(of value: V, perform action: @escaping () -> Void) -> some View {
        if #available(macOS 14.0, *) {
            onChange(of: value, action)
        } else {
            onChange(of: value) { _ in action() }
        }
    }
}
