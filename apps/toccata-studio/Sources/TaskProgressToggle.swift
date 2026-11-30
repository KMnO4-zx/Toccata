import SwiftUI

struct TaskProgressToggle: View {
    @EnvironmentObject private var store: TaskStore
    let task: TodoTask
    var beforeChange: () -> Void = {}

    var body: some View {
        Toggle(L10n.tr("进行中"), isOn: Binding(
            get: { task.status == .inProgress },
            set: { active in
                beforeChange()
                store.setInProgress(id: task.id, inProgress: active)
            }
        ))
    }
}

struct TaskStatusActions: View {
    @EnvironmentObject private var store: TaskStore
    let task: TodoTask

    var body: some View {
        Button {
            if task.isCompleted {
                store.setInProgress(id: task.id, inProgress: false)
            } else {
                store.setCompleted(id: task.id, completed: true)
            }
        } label: {
            Label(task.isCompleted ? L10n.tr("恢复为待办") : L10n.tr("标记完成"),
                  systemImage: task.isCompleted ? "arrow.uturn.backward" : "checkmark.circle")
        }
        TaskProgressToggle(task: task)
    }
}
