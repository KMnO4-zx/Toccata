import SwiftUI

/// Edits a local draft; dismissing the popover never changes its caller's range.
@MainActor
struct CalendarDateRangePicker: View {
    @ObservedObject private var interfaceLanguage = LanguageSettings.shared
    let initialRange: CalendarDateRange
    let referenceDate: Date
    let selectionMode: CalendarDateSelectionMode
    let onCancel: () -> Void
    let onApply: (CalendarDateRange) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft: CalendarDateRangeDraft
    @State private var displayedMonth: Date
    private let calendar = Calendar.current
    private var weekdays: [String] { [L10n.tr("一"), L10n.tr("二"), L10n.tr("三"), L10n.tr("四"), L10n.tr("五"), L10n.tr("六"), L10n.tr("日")] }

    init(initialRange: CalendarDateRange, referenceDate: Date,
         selectionMode: CalendarDateSelectionMode = .range,
         onCancel: @escaping () -> Void, onApply: @escaping (CalendarDateRange) -> Void) {
        self.initialRange = initialRange
        self.referenceDate = referenceDate
        self.selectionMode = selectionMode
        self.onCancel = onCancel
        self.onApply = onApply
        let draft = CalendarDateRangeDraft(initialRange: initialRange, referenceDate: referenceDate,
                                          selectionMode: selectionMode)
        _draft = State(initialValue: draft)
        _displayedMonth = State(initialValue: TaskCalendarModel.month(byAdding: 0, to: draft.end ?? referenceDate))
    }

    var body: some View {
        let _ = interfaceLanguage.language
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(selectionMode == .range ? L10n.tr("自定义时段") : L10n.tr("选择日期"))
                        .font(.system(size: 17, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    if selectionMode == .range {
                        Spacer(minLength: 4)
                        Text(limitHint)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Text(selectionMode == .singleDay ? L10n.tr("在日历上选择要查看的日期") :
                     (draft.choosingEnd ? L10n.tr("选择结束日期，也可以再次点击同一天") : L10n.tr("选择开始日期，再选择结束日期")))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                dateSummary(selectionMode == .range ? L10n.tr("开始") : L10n.tr("日期"), date: draft.start,
                            active: !draft.choosingEnd)
                if selectionMode == .range {
                    dateSummary(L10n.tr("结束"), date: draft.end, active: draft.choosingEnd)
                }
            }

            VStack(spacing: 8) {
                monthNavigation
                calendarGrid
            }

            Divider()

            HStack(spacing: 10) {
                if selectionMode == .range, let range = draft.selectedRange(calendar: calendar) {
                    let days = range.dayCount(calendar: calendar)
                    Text(L10n.tr("已选 \(days) 天"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else if draft.choosingEnd {
                    Button(L10n.tr("重选开始日期")) {
                        draft.clearSelection()
                    }
                    .buttonStyle(.link)
                    .accessibilityIdentifier("calendar-date-range-restart")
                }
                Spacer(minLength: 0)
                Button(L10n.tr("取消"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(L10n.tr("应用")) {
                    if let range = draft.selectedRange(calendar: calendar) { onApply(range) }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(draft.selectedRange(calendar: calendar) == nil)
                .accessibilityIdentifier("calendar-date-range-apply")
            }
            .controlSize(.regular)
        }
        .padding(16)
        .frame(width: 340)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear(perform: resetDraft)
    }

    private var limitHint: String {
        L10n.tr("最多 \(CalendarDateRange.maximumCustomDays) 天（含首尾）")
    }

    private func dateSummary(_ title: String, date: Date?, active: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Text(date.map(dateLabel) ?? L10n.tr("待选择"))
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(date == nil ? Color.secondary : Color.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(active ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.035),
                    in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7)
            .strokeBorder(active ? Color.accentColor.opacity(0.3) : Color.clear))
        .accessibilityElement(children: .combine)
    }

    private var monthNavigation: some View {
        HStack(spacing: 6) {
            Text(verbatim: L10n.monthTitle(displayedMonth, calendar: calendar))
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button(L10n.tr("本月")) { showMonth(containing: referenceDate) }
                .help(L10n.tr("回到本月"))
            Button { moveMonth(-1) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel(L10n.tr("上个月"))
                .help(L10n.tr("上个月"))
            Button { moveMonth(1) } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel(L10n.tr("下个月"))
                .help(L10n.tr("下个月"))
                .disabled(displayedMonth >= TaskCalendarModel.month(byAdding: 0, to: referenceDate, calendar: calendar))
        }
        .controlSize(.small)
    }

    private var calendarGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 3) {
            ForEach(Array(weekdays.enumerated()), id: \.offset) { index, weekday in
                Text(weekday)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(index >= 5 ? Color.secondary.opacity(0.65) : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 16)
                    .accessibilityHidden(true)
            }
            ForEach(calendarCells) { cell in dayButton(cell) }
        }
        .frame(height: 214, alignment: .top)
        .id(displayedMonth)
        .transition(.opacity)
    }

    // Keep six rows so month navigation does not resize the popover.
    private var calendarCells: [CalendarDateCell] {
        var cells = TaskCalendarModel.days(in: displayedMonth, calendar: calendar)
        guard let last = cells.last?.date, cells.count < 42 else { return cells }
        for offset in 1...(42 - cells.count) {
            if let date = calendar.date(byAdding: .day, value: offset, to: last) {
                cells.append(CalendarDateCell(date: date, isInDisplayedMonth: false))
            }
        }
        return cells
    }

    private func dayButton(_ cell: CalendarDateCell) -> some View {
        let day = cell.date
        let isStart = day == draft.start
        let isEnd = day == draft.end
        let endpoint = isStart || isEnd
        let inRange = draft.start.map { day >= $0 && day <= (draft.end ?? $0) } ?? false
        let isToday = calendar.isDate(day, inSameDayAs: referenceDate)
        let canSelect = draft.canSelect(day, through: referenceDate, calendar: calendar)
        let isFuture = day > calendar.startOfDay(for: referenceDate)
        let hasSpan = draft.end != nil && draft.end != draft.start
        let selectionLabel: String
        if selectionMode == .singleDay && endpoint { selectionLabel = L10n.tr("已选日期") }
        else if isStart && isEnd { selectionLabel = L10n.tr("开始和结束日期") }
        else if isStart { selectionLabel = L10n.tr("开始日期") }
        else if isEnd { selectionLabel = L10n.tr("结束日期") }
        else { selectionLabel = inRange ? L10n.tr("已选时段") : "" }

        return Button {
            guard draft.select(day, through: referenceDate, calendar: calendar) else { return }
            if !cell.isInDisplayedMonth { showMonth(containing: day) }
        } label: {
            ZStack {
                HStack(spacing: 0) {
                    Rectangle().fill(inRange && hasSpan && !isStart ? Color.accentColor.opacity(0.14) : Color.clear)
                    Rectangle().fill(inRange && hasSpan && !isEnd ? Color.accentColor.opacity(0.14) : Color.clear)
                }
                .frame(height: 26)
                Circle()
                    .fill(endpoint ? Color.accentColor : Color.clear)
                    .frame(width: 28, height: 28)
                if isToday && !endpoint {
                    Circle().strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1)
                        .frame(width: 28, height: 28)
                }
                Text("\(calendar.component(.day, from: day))")
                    .font(.system(size: 12, weight: endpoint || isToday ? .semibold : .regular, design: .rounded))
                    .foregroundStyle(endpoint ? Color.white : (isToday ? Color.accentColor : Color.primary))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .opacity(canSelect ? (cell.isInDisplayedMonth ? 1 : 0.5) : 0.22)
            .animation(reduceMotion ? nil : WorkspaceMotion.detailChange, value: canSelect)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canSelect)
        .accessibilityLabel(fullDateLabel(day))
        .accessibilityValue(selectionLabel)
        .accessibilityHint(canSelect ? (selectionMode == .singleDay ? L10n.tr("选择此日期") :
                             (draft.choosingEnd ? L10n.tr("选择为结束日期") : L10n.tr("选择为开始日期"))) :
                             (isFuture ? L10n.tr("未来日期不可选") : limitHint))
        .accessibilityAddTraits(inRange ? .isSelected : [])
        .accessibilityIdentifier("calendar-date-\(dateLabel(day))")
    }

    private func resetDraft() {
        draft = CalendarDateRangeDraft(initialRange: initialRange, referenceDate: referenceDate,
                                       selectionMode: selectionMode, calendar: calendar)
        displayedMonth = TaskCalendarModel.month(byAdding: 0, to: draft.end ?? referenceDate, calendar: calendar)
    }

    private func moveMonth(_ offset: Int) {
        showMonth(containing: TaskCalendarModel.month(byAdding: offset, to: displayedMonth, calendar: calendar))
    }

    private func showMonth(containing date: Date) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
            displayedMonth = TaskCalendarModel.month(byAdding: 0, to: date, calendar: calendar)
        }
    }

    private func dateLabel(_ date: Date) -> String {
        String(format: "%04d-%02d-%02d", calendar.component(.year, from: date),
               calendar.component(.month, from: date), calendar.component(.day, from: date))
    }

    private func fullDateLabel(_ date: Date) -> String {
        return L10n.date(date, full: true)
    }
}
