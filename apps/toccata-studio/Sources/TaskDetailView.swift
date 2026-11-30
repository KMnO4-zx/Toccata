import SwiftUI
import AppKit

struct TaskDetailFocusRequest: Equatable {
    enum Field { case details, child }
    let field: Field
    let token = UUID()
}

@MainActor
struct TaskDetailView: View {
    @ObservedObject private var interfaceLanguage = LanguageSettings.shared
    @EnvironmentObject private var store: TaskStore
    let task: TodoTask
    let onSelect: (String) -> Void
    let focusRequest: TaskDetailFocusRequest?

    @State private var draft: TaskDetailDraft
    @State private var baseline: TaskDetailDraft
    @State private var childTitle = ""
    @State private var confirmsDeletion = false
    @State private var saveFailed = false
    @State private var detailsFocused = false
    @FocusState private var focusedField: Field?

    private enum Field: Hashable { case title, child }

    init(task: TodoTask, onSelect: @escaping (String) -> Void,
         focusRequest: TaskDetailFocusRequest? = nil) {
        self.task = task
        self.onSelect = onSelect
        self.focusRequest = focusRequest
        _draft = State(initialValue: TaskDraftBuffer.shared.restoredDraft(for: task) ?? TaskDetailDraft(task: task))
        _baseline = State(initialValue: TaskDetailDraft(task: task))
    }

    private var children: [TodoTask] { store.children(of: task.id) }
    private var canAddChild: Bool { !childTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var validTitle: Bool { !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var hasChanges: Bool {
        draft.title != baseline.title || draft.details != baseline.details || draft.optionalDate != baseline.optionalDate
    }

    var body: some View {
        let _ = interfaceLanguage.language
        VStack(spacing: 0) {
            topBar
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 25) {
                        taskHeading
                        planDateSection
                        detailsSection.id("task-details-editor")
                        subtasksSection.id("task-child-editor")
                        metadata
                    }
                    .padding(25)
                }
                .onAppear { scrollToRequestedEditor(focusRequest, using: proxy) }
                .onChange(of: focusRequest) { request in scrollToRequestedEditor(request, using: proxy) }
            }
        }
        .background(Color(nsColor: .textBackgroundColor).opacity(0.45))
        .background(TaskScrollerStyle())
        .onAppear { applyFocusRequest(focusRequest) }
        .onChange(of: focusRequest) { request in applyFocusRequest(request) }
        .onChange(of: focusedField) { field in
            if field != nil { detailsFocused = false }
        }
        .task(id: draft) {
            do {
                try await Task.sleep(nanoseconds: 450_000_000)
                guard !Task.isCancelled else { return }
                saveDraft()
            } catch { /* The next edit replaces this pending save. */ }
        }
        .onChange(of: draft) { value in
            if hasChanges {
                TaskDraftBuffer.shared.remember(taskID: task.id, draft: value, baseline: baseline, store: store)
            } else {
                TaskDraftBuffer.shared.discard(task.id)
            }
        }
        .onChange(of: task) { updatedTask in
            synchronizeUneditedFields(from: updatedTask)
        }
        .onReceive(NotificationCenter.default.publisher(for: .toccataSavePendingEdits)) { notification in
            saveDraft(preservingValidTitle: true)
            if saveFailed { (notification.object as? PendingEditSaveRequest)?.failed = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            // Application shutdown may happen before SwiftUI removes this view.
            saveDraft(preservingValidTitle: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
            saveDraft(preservingValidTitle: true)
        }
        .onDisappear {
            // Selection changes must not lose a final keystroke before the debounce fires.
            if store.task(id: task.id) != nil {
                if hasChanges {
                    TaskDraftBuffer.shared.remember(taskID: task.id, draft: draft, baseline: baseline, store: store)
                } else {
                    TaskDraftBuffer.shared.discard(task.id)
                }
            } else {
                TaskDraftBuffer.shared.discard(task.id)
            }
            saveDraft(preservingValidTitle: true)
        }
        .alert(L10n.tr("删除这个任务？"), isPresented: $confirmsDeletion) {
            Button(L10n.tr("取消"), role: .cancel) {}
            Button(L10n.tr("删除任务"), role: .destructive) { _ = store.deleteTask(id: task.id) }
        } message: {
            Text(children.isEmpty ? L10n.tr("任务详情也会删除。此操作无法撤销。") : L10n.tr("任务、所有子任务及其详情都会删除。此操作无法撤销。"))
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            if let parentID = task.parentID, let parent = store.task(id: parentID) {
                Button {
                    saveDraft(preservingValidTitle: true)
                    onSelect(parentID)
                } label: {
                    Label(parent.displayTitle, systemImage: "chevron.left")
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(L10n.tr("返回父任务"))
            } else {
                Label(L10n.tr("任务详情"), systemImage: "text.alignleft")
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 5)
            Text(hasChanges ? (validTitle ? (saveFailed ? L10n.tr("保存失败，请重试") : L10n.tr("正在保存…")) : L10n.tr("标题不能为空")) : L10n.tr("已保存"))
                .font(.system(size: 11))
                .foregroundStyle(validTitle && !saveFailed ? Color.secondary : Color.orange)
            Button {
                saveDraft()
            } label: {
                Image(systemName: "square.and.arrow.down")
            }
            .help(L10n.tr("保存修改（⌘S）；修改也会自动保存"))
            .keyboardShortcut("s", modifiers: .command)
            .disabled(!hasChanges || !validTitle)
            pinButton
            Button(role: .destructive) { confirmsDeletion = true } label: {
                Image(systemName: "trash")
            }
            .help(L10n.tr("删除任务"))
        }
        .font(.system(size: 12))
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var pinButton: some View {
        let pinned = store.isPinned(id: task.id)
        let title = task.parentID == nil
            ? (pinned ? L10n.tr("取消置顶") : L10n.tr("置顶任务"))
            : (pinned ? L10n.tr("取消主任务置顶") : L10n.tr("置顶主任务"))
        return Button {
            _ = store.setPinned(id: task.id, pinned: !pinned)
        } label: {
            Image(systemName: pinned ? "pin.fill" : "pin")
                .foregroundStyle(pinned ? Color.accentColor : Color.secondary)
        }
        .accessibilityLabel(title)
        .accessibilityIdentifier("workspace-task-pin")
        .help(title)
    }

    private var taskHeading: some View {
        let inProgress = task.status == .inProgress
        let reopenTitle = task.isMarkedInProgress ? L10n.tr("已完成 · 点击恢复进行中") : L10n.tr("已完成 · 点击恢复待办")
        let progressAction = task.isMarkedInProgress ? L10n.tr("恢复为待办") : L10n.tr("标记进行中")
        return VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 7) {
                Button {
                    saveDraft(preservingValidTitle: true)
                    _ = store.setCompleted(id: task.id, completed: !task.isCompleted)
                } label: {
                    Label(task.isCompleted ? reopenTitle : L10n.tr("标记完成"), systemImage: task.isCompleted ? "checkmark.circle.fill" : "circle")
                }
                .foregroundStyle(task.isCompleted ? Color.accentColor : Color.secondary)
                Text(verbatim: "|")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                Button {
                    saveDraft(preservingValidTitle: true)
                    store.setInProgress(id: task.id, inProgress: !task.isMarkedInProgress)
                } label: {
                    Label(inProgress ? task.status.title : progressAction,
                          systemImage: inProgress ? "circle.lefthalf.filled" : "circle")
                }
                .foregroundStyle(inProgress ? Color.accentColor : Color.secondary)
                .help(progressAction)
                .accessibilityAddTraits(inProgress ? .isSelected : [])
                if let completedAt = task.completedAt {
                    Spacer(minLength: 0)
                    Text(completedAt.formatted(.dateTime.month().day().hour().minute().locale(L10n.locale)))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.borderless)
            .font(.system(size: 12))

            TextField(L10n.tr("任务名称"), text: $draft.title, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 22, weight: .semibold))
                .lineLimit(1...5)
                .focused($focusedField, equals: .title)
                .accessibilityLabel(L10n.tr("任务名称"))
        }
    }

    private var planDateSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.tr("计划日期"))
                .font(.system(size: 13, weight: .medium))
            TaskPlannedDateField(date: draft.optionalDate) { date in
                draft.hasDate = date != nil
                if let date { draft.date = date }
                saveDraft(preservingValidTitle: true)
            }
        }
    }

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            sectionHeading(L10n.tr("详情"), symbol: "text.alignleft")
            MarkdownTextEditor(
                text: $draft.details,
                placeholder: L10n.tr("补充背景、链接，或写下你打算怎么做…"),
                isFocused: Binding(
                    get: { detailsFocused },
                    set: { focused in
                        if focused { focusedField = nil }
                        detailsFocused = focused
                    }
                ),
                fontSize: 13
            )
            .frame(minHeight: 120)
            .accessibilityLabel(L10n.tr("任务详情"))
            .editableSurface(isFocused: detailsFocused, cornerRadius: 9,
                             fill: Color(nsColor: .controlBackgroundColor).opacity(0.65))
        }
    }

    private var subtasksSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionHeading(L10n.tr("子任务"), symbol: "checklist")
                Spacer()
                if !children.isEmpty {
                    Text("\(children.filter(\.isCompleted).count) / \(children.count)")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            if !children.isEmpty {
                VStack(spacing: 0) {
                    ForEach(children) { child in
                        HStack(alignment: .top, spacing: 9) {
                            Button {
                                _ = store.setCompleted(id: child.id, completed: !child.isCompleted)
                            } label: {
                                Image(systemName: child.isCompleted ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 16))
                                    .foregroundStyle(child.isCompleted ? Color.accentColor : Color.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(child.isCompleted ? L10n.tr("恢复子任务\(child.title)") : L10n.tr("完成子任务\(child.title)"))
                            Button {
                                saveDraft(preservingValidTitle: true)
                                onSelect(child.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(child.displayTitle)
                                        .strikethrough(child.isCompleted)
                                        .foregroundStyle(child.isCompleted ? .secondary : .primary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    if !child.details.isEmpty {
                                        Text(child.details)
                                            .foregroundStyle(.secondary)
                                            .font(.system(size: 11))
                                            .lineLimit(1)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(L10n.tr("编辑子任务详情"))
                            SubtaskDragHandle(task: child)
                        }
                        .font(.system(size: 13))
                        .padding(.vertical, 10)
                        .padding(.horizontal, 11)
                        .contextMenu { TaskStatusActions(task: child) }
                        .subtaskReordering(task: child)
                        if child.id != children.last?.id { Divider().padding(.leading, 35) }
                    }
                }
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.65), in: RoundedRectangle(cornerRadius: 9))
            }

            // Only top-level tasks can create subtasks.
            if task.parentID == nil {
                HStack(spacing: 8) {
                    Button(action: addChild) {
                        Image(systemName: "plus")
                            .foregroundStyle(canAddChild ? Color.accentColor : .secondary)
                            .frame(width: 18, height: 22)
                    }
                    .buttonStyle(EditActionButtonStyle())
                    .disabled(!canAddChild)
                    .help(L10n.tr("添加子任务"))
                    .accessibilityLabel(L10n.tr("添加子任务"))
                    TextField(L10n.tr("添加子任务，按回车确认"), text: $childTitle)
                        .textFieldStyle(.plain)
                        .focused($focusedField, equals: .child)
                        .onSubmit(addChild)
                    Button(action: addChild) { Image(systemName: "return") }
                        .buttonStyle(EditActionButtonStyle())
                        .foregroundStyle(canAddChild ? Color.accentColor : .secondary)
                        .disabled(!canAddChild)
                        .help(L10n.tr("添加子任务"))
                }
                .font(.system(size: 13))
                .padding(11)
                .editableSurface(isFocused: focusedField == .child, cornerRadius: 9,
                                 fill: Color(nsColor: .controlBackgroundColor).opacity(0.65))
            } else if children.isEmpty {
                Text(L10n.tr("这是一个子任务，可在这里独立编辑详情。"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider().padding(.bottom, 7)
            Text(L10n.tr("创建于 \(task.createdAt.formatted(.dateTime.year().month().day().hour().minute().locale(L10n.locale)))"))
            if let completedAt = task.completedAt {
                Text(L10n.tr("完成于 \(completedAt.formatted(.dateTime.year().month().day().hour().minute().locale(L10n.locale)))"))
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.tertiary)
    }

    private func sectionHeading(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 13, weight: .semibold))
    }

    private func saveDraft(preservingValidTitle: Bool = false) {
        guard let existing = store.task(id: task.id) else {
            TaskDraftBuffer.shared.discard(task.id)
            saveFailed = false
            return
        }
        guard hasChanges else {
            TaskDraftBuffer.shared.discard(task.id)
            saveFailed = false
            return
        }
        guard validTitle || preservingValidTitle else { return }
        let saved = store.updateTask(
            id: task.id,
            title: validTitle && draft.title != baseline.title ? draft.title : existing.title,
            details: draft.details != baseline.details ? draft.details : existing.details,
            plannedDate: draft.optionalDate != baseline.optionalDate ? draft.optionalDate : existing.plannedDate
        )
        saveFailed = !saved
        if saved {
            if let current = store.task(id: task.id) {
                let savedDraft = TaskDetailDraft(task: current)
                if validTitle { draft.title = savedDraft.title }
                draft.details = savedDraft.details
                draft.hasDate = savedDraft.hasDate
                draft.date = savedDraft.date
                baseline = savedDraft
            }
            if hasChanges {
                // An empty title remains an unsaved draft; valid content is still safe.
                TaskDraftBuffer.shared.remember(taskID: task.id, draft: draft, baseline: baseline, store: store)
            } else {
                TaskDraftBuffer.shared.discard(task.id)
            }
        } else {
            // Keep failed writes available after the user moves to a different task or sidebar page.
            TaskDraftBuffer.shared.remember(taskID: task.id, draft: draft, baseline: baseline, store: store)
        }
    }

    private func synchronizeUneditedFields(from updatedTask: TodoTask) {
        let remote = TaskDetailDraft(task: updatedTask)
        // Another window may edit this task. Only preserve fields edited here;
        // completion changes must never reset an in-flight draft.
        if draft.title == baseline.title { draft.title = remote.title }
        if draft.details == baseline.details { draft.details = remote.details }
        if draft.optionalDate == baseline.optionalDate {
            draft.hasDate = remote.hasDate
            draft.date = remote.date
        }
        baseline = remote
    }

    private func scrollToRequestedEditor(_ request: TaskDetailFocusRequest?, using proxy: ScrollViewProxy) {
        guard let focusRequest = request else { return }
        let target = focusRequest.field == .details ? "task-details-editor" : "task-child-editor"
        proxy.scrollTo(target, anchor: .top)
    }

    private func applyFocusRequest(_ request: TaskDetailFocusRequest?) {
        // The task list takes AppKit first-responder focus directly. SwiftUI may
        // still remember the previous editor as focused, so explicitly clear it
        // even when a nil request returns control to the selected task list.
        focusedField = nil
        detailsFocused = request?.field == .details
        guard let focusRequest = request else { return }
        if focusRequest.field == .details { return }
        if focusRequest.field == .child && task.parentID != nil { return }
        DispatchQueue.main.async {
            focusedField = .child
        }
    }

    private func addChild() {
        guard canAddChild else { return }
        guard task.parentID == nil else { return }
        saveDraft(preservingValidTitle: true)
        guard store.addTask(title: childTitle, parentID: task.id) != nil else { return }
        childTitle = ""
        focusedField = .child
    }

}

private struct TaskDetailDraft: Equatable {
    var title: String
    var details: String
    var hasDate: Bool
    var date: Date

    var optionalDate: Date? { hasDate ? date : nil }

    init(task: TodoTask) {
        title = task.title
        details = task.details
        hasDate = task.plannedDate != nil
        date = task.plannedDate ?? Calendar.current.startOfDay(for: Date())
    }
}

/// Unsaved edits stay in memory while navigating, including when a database write fails.
/// Successfully saved content continues to live exclusively in TaskStore.
@MainActor
private final class TaskDraftBuffer: PendingDraftSaving {
    static let shared = TaskDraftBuffer()

    private final class Entry {
        var draft: TaskDetailDraft
        var baseline: TaskDetailDraft
        weak var store: TaskStore?

        init(draft: TaskDetailDraft, baseline: TaskDetailDraft, store: TaskStore) {
            self.draft = draft
            self.baseline = baseline
            self.store = store
        }
    }

    private var entries: [String: Entry] = [:]

    private init() { PendingEdits.shared.registerDraftBuffer(self) }

    func remember(taskID: String, draft: TaskDetailDraft, baseline: TaskDetailDraft, store: TaskStore) {
        entries[taskID] = Entry(draft: draft, baseline: baseline, store: store)
    }

    func restoredDraft(for task: TodoTask) -> TaskDetailDraft? {
        guard let entry = entries[task.id] else { return nil }
        // Keep the user's changed fields while adopting updates made elsewhere
        // since this editor was unloaded. The restored view starts at this baseline.
        let current = TaskDetailDraft(task: task)
        if entry.draft.title == entry.baseline.title { entry.draft.title = current.title }
        if entry.draft.details == entry.baseline.details { entry.draft.details = current.details }
        if entry.draft.optionalDate == entry.baseline.optionalDate {
            entry.draft.hasDate = current.hasDate
            entry.draft.date = current.date
        }
        entry.baseline = current
        return entry.draft
    }

    func discard(_ taskID: String) { entries.removeValue(forKey: taskID) }

    func savePendingDrafts() -> Bool {
        var succeeded = true
        for (taskID, entry) in Array(entries) {
            guard let store = entry.store else {
                // No owner is available to persist this draft; retain it and veto
                // termination instead of treating an unattempted save as success.
                succeeded = false
                continue
            }
            guard let current = store.task(id: taskID) else {
                discard(taskID)
                continue
            }
            let validTitle = !entry.draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let title = validTitle && entry.draft.title != entry.baseline.title ? entry.draft.title : current.title
            let details = entry.draft.details != entry.baseline.details ? entry.draft.details : current.details
            let plannedDate = entry.draft.optionalDate != entry.baseline.optionalDate
                ? entry.draft.optionalDate : current.plannedDate
            let needsWrite = title != current.title || details != current.details || plannedDate != current.plannedDate
            if needsWrite && !store.updateTask(id: taskID, title: title, details: details, plannedDate: plannedDate) {
                succeeded = false
                continue
            }
            // Empty in-progress titles cannot replace a valid task title. Any
            // valid description/date edits are now saved, so they do not block quit.
            discard(taskID)
        }
        return succeeded
    }
}
