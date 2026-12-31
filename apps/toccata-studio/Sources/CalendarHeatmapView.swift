import SwiftUI

struct CalendarHeatmapView: View {
    @ObservedObject private var interfaceLanguage = LanguageSettings.shared
    let refresher: LiveRefresher
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isActive: Bool
    let selectedDay: Date?
    let onSelectDay: (Date) -> Void

    @State private var keyboardDay: Date?
    @State private var isExpanded = true

    @State private var data: CalendarHeatmapData?
    @State private var loadedGeneration: Int?
    @State private var refresh: Task<Void, Never>?
    @State private var refreshPending = false

    // The grid and the legend use exactly the same opaque swatches. In dark
    // mode more activity means more light, keeping low counts distinguishable.
    private static let lightColors: [Color] = [
        Color(red: 0.94, green: 0.94, blue: 0.95),
        Color(red: 0.80, green: 0.79, blue: 0.95),
        Color(red: 0.66, green: 0.64, blue: 0.93),
        Color(red: 0.51, green: 0.47, blue: 0.92),
        Color(red: 0.31, green: 0.27, blue: 0.90)
    ]
    private static let darkColors: [Color] = [
        Color(red: 0.20, green: 0.20, blue: 0.23),
        Color(red: 0.27, green: 0.25, blue: 0.48),
        Color(red: 0.39, green: 0.36, blue: 0.73),
        Color(red: 0.56, green: 0.53, blue: 0.93),
        Color(red: 0.77, green: 0.75, blue: 1.00)
    ]

    var body: some View {
        let language = interfaceLanguage.language
        VStack(alignment: .leading, spacing: 0) {
            header
            if isExpanded {
                chart(language: language)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
                    .transition(.opacity)
            }
        }
        .accessibilityIdentifier("activity-calendar")
        .onAppear { reload() }
        .onValueChange(of: isActive && isExpanded) {
            guard isActive, isExpanded else { pause(); return }
            if loadedGeneration != refresher.generation || data?.isCurrent() != true { reload() }
        }
        .onDisappear(perform: pause)
        .onReceive(refresher.$generation.dropFirst()) { reload(generation: $0) }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in reload() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button {
                keyboardDay = nil
                withAnimation(reduceMotion ? nil : WorkspaceMotion.branchChange) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text(L10n.tr("活跃日历")).font(.system(size: 15, weight: .semibold))
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                }
                .frame(height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel(isExpanded ? L10n.tr("收起活跃日历") : L10n.tr("展开活跃日历"))
            .accessibilityValue(isExpanded ? L10n.tr("已展开") : L10n.tr("已收起"))
            ViewThatFits(in: .horizontal) {
                Text(dateRangeTitle)
                Text(L10n.tr("每日按键次数"))
            }
            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if isExpanded {
                if isActive, let keyboardDay {
                    Button(L10n.tr("选择此日期")) {
                        self.keyboardDay = nil
                        onSelectDay(keyboardDay)
                    }
                    .keyboardShortcut(.defaultAction)
                } else {
                    Text(L10n.tr("在日历上选择要查看的日期"))
                        .font(.caption).foregroundStyle(.secondary).fixedSize()
                }
                Picker(L10n.tr("选择年份"), selection: selection) {
                    Text(L10n.tr("最近一年")).tag(CalendarHeatmapPeriod.rollingYear)
                    ForEach(data?.years ?? [], id: \.self) { year in
                        Text(verbatim: String(year)).tag(CalendarHeatmapPeriod.year(year))
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 116)
                .disabled(data == nil)
            }
        }
    }

    private var dateRangeTitle: String {
        guard let first = data?.days.first, let last = data?.days.last else {
            return L10n.tr("每日按键次数")
        }
        return L10n.tr("每日按键次数 · \(first.dateKey) – \(last.dateKey)")
    }

    private var selection: Binding<CalendarHeatmapPeriod> {
        Binding(get: { data?.period ?? .rollingYear }, set: { period in
            keyboardDay = nil
            let next = data?.selecting(period)
            withAnimation(reduceMotion ? nil : WorkspaceMotion.detailChange) { data = next }
        })
    }

    private func chart(language: AppLanguage) -> some View {
        let colors = colorScheme == .dark ? Self.darkColors : Self.lightColors
        return VStack(alignment: .leading, spacing: 11) {
            if let data {
                CalendarHeatmapGrid(isActive: isActive, data: data, colors: colors, language: language,
                                    selectedDay: selectedDay.map { Calendar.current.startOfDay(for: $0) },
                                    keyboardDay: $keyboardDay, onSelectDay: onSelectDay)
                    .id(data.period)
                    .transition(reduceMotion ? .identity : .opacity)
            } else {
                Color.clear.aspectRatio(53.0 / 7, contentMode: .fit)
                    .padding(.leading, 30).padding(.top, 16)
            }
            footer(scale: data?.scale ?? CalendarHeatmapScale(counts: []), colors: colors)
        }
        .opacity(data == nil ? 0 : 1)
        .overlay { if data == nil { ProgressView().controlSize(.small) } }
        .accessibilityLabel(dateRangeTitle)
    }

    private func footer(scale: CalendarHeatmapScale, colors: [Color]) -> some View {
        let legendDescription = L10n.tr("灰色表示无输入，有输入的日期按按键次数从少到多分为四档。")
        return HStack(spacing: 14) {
            if scale.activeDays == 0 {
                Text(L10n.tr("还没有键盘活动，开始输入后会在这里留下记录。"))
            } else {
                Text(L10n.tr("\(scale.activeDays) 天有输入"))
                Text(L10n.tr("共 \(scale.totalCount.formatted()) 次按键"))
                    .monospacedDigit()
            }
            Spacer(minLength: 4)
            HStack(spacing: 3) {
                Text(L10n.tr("少")).padding(.trailing, 2)
                ForEach(colors.indices, id: \.self) { level in
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(colors[level])
                        .frame(width: 10, height: 10)
                }
                Text(L10n.tr("多")).padding(.leading, 2)
            }
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(legendDescription)
            .help(legendDescription)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func pause() {
        keyboardDay = nil
        refresh?.cancel()
        refresh = nil
        refreshPending = false
    }

    private func reload(generation: Int? = nil) {
        guard isActive, isExpanded else { return }
        guard refresh == nil else {
            refreshPending = true
            return
        }
        let previous = data
        let generation = generation ?? refresher.generation
        refresh = Task {
            guard !Task.isCancelled else { return }
            let loaded = await Task.detached(priority: .utility) {
                let counts = StatsRepository().dailyCounts()
                return previous?.refreshed(counts: counts) ?? CalendarHeatmapData(counts: counts)
            }.value
            guard !Task.isCancelled else { return }
            // A menu selection made during the query wins over the captured one.
            let current = data?.period ?? loaded.periodForOpening(selectedDay: selectedDay)
            let result: CalendarHeatmapData
            if case .year(let year) = current, !loaded.years.contains(year) {
                result = loaded.selecting(.rollingYear)
            } else {
                result = loaded.selecting(current)
            }
            if data?.days.first?.date != result.days.first?.date { keyboardDay = nil }
            if data != result { data = result }
            loadedGeneration = generation
            refresh = nil
            if refreshPending {
                refreshPending = false
                reload()
            }
        }
    }
}

struct CalendarHeatmapGrid: View {
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl
    let isActive: Bool
    let data: CalendarHeatmapData
    let colors: [Color]
    let language: AppLanguage
    let selectedDay: Date?
    @Binding var keyboardDay: Date?
    let onSelectDay: (Date) -> Void

    private var weekCount: Int { data.weekCount }
    private var weekdayNames: [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = language.locale
        return calendar.shortWeekdaySymbols
    }

    var body: some View {
        GeometryReader { proxy in
            let layout = CalendarHeatmapLayout(width: proxy.size.width, weeks: weekCount)
            let names = weekdayNames
            ForEach([0, 2, 4, 6], id: \.self) { row in
                Text(names[(row + 1) % 7])
                    .foregroundStyle(.secondary)
                    .frame(width: 28, alignment: .leading)
                    .position(x: -16, y: layout.center(for: row).y)
                    .accessibilityHidden(true)
            }
            ForEach(data.monthStarts, id: \.column) { label in
                Text(L10n.monthName(label.month))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .offset(x: layout.center(for: label.column * 7).x - layout.size / 2, y: -16)
                    .accessibilityHidden(true)
            }
            CalendarHeatmapCells(data: data, colors: colors)
                .equatable()
                .accessibilityHidden(true)
            if let index = data.days.firstIndex(where: { selectedDay == nil ? $0.isToday : $0.date == selectedDay }),
               index < data.elapsedDays {
                let cell = RoundedRectangle(cornerRadius: layout.radius, style: .continuous)
                ZStack {
                    if selectedDay != nil {
                        cell.strokeBorder(Color.accentColor, lineWidth: 2).padding(-1.5)
                        cell.strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1)
                    } else {
                        cell.strokeBorder(colors[4], lineWidth: 1.25).padding(-2)
                    }
                }
                .frame(width: layout.size, height: layout.size)
                .position(layout.center(for: index + data.firstWeekday))
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            }
            if isActive {
                CalendarHeatmapHover(data: data, layout: layout, selectedDay: selectedDay,
                                     keyboardDay: $keyboardDay, onSelectDay: onSelectDay)
                    .transition(.identity)
                if voiceOver || switchControl {
                    // Keep individual day actions in the same positions as the visual cells.
                    ForEach(0..<data.elapsedDays, id: \.self) { index in
                        let day = data.days[index]
                        Color.clear
                            .frame(width: layout.size, height: layout.size)
                            .position(layout.center(for: index + data.firstWeekday))
                            .allowsHitTesting(false)
                            .accessibilityElement(children: .ignore)
                            .accessibilityAddTraits(selectedDay == day.date ? [.isButton, .isSelected] : [.isButton])
                            .accessibilityAction { onSelectDay(day.date) }
                            .accessibilityLabel(L10n.tr("\(day.dateKey)\(day.isToday ? L10n.tr("，今天") : "")，\(day.count) 次按键"))
                    }
                }
            }
        }
        .aspectRatio(CGFloat(weekCount) / 7, contentMode: .fit)
        .font(.system(size: 10))
        .padding(.leading, 30)
        .padding(.top, 16)
        .accessibilityElement(children: .contain)
    }
}

/// One drawing pass per color, independent of hover, focus and selection.
private struct CalendarHeatmapCells: View, Equatable {
    let data: CalendarHeatmapData
    let colors: [Color]

    var body: some View {
        Canvas { context, size in
            let layout = CalendarHeatmapLayout(width: size.width, weeks: data.weekCount)
            guard layout.size > 0 else { return }
            let corner = CGSize(width: layout.radius, height: layout.radius)
            var levels = Array(repeating: Path(), count: colors.count)
            var future = Path()
            for (index, day) in data.days.enumerated() {
                let rect = layout.rect(for: index + data.firstWeekday)
                if day.isFuture {
                    future.addRoundedRect(in: rect.insetBy(dx: 0.375, dy: 0.375), cornerSize: corner)
                } else {
                    levels[data.scale.level(for: day.count)].addRoundedRect(in: rect, cornerSize: corner)
                }
            }
            for level in levels.indices where !levels[level].isEmpty {
                context.fill(levels[level], with: .color(colors[level]))
            }
            context.stroke(future, with: .color(Color.primary.opacity(0.07)), lineWidth: 0.75)
        }
        .allowsHitTesting(false)
    }
}

/// One tracking area covers the gutters, so moving across a row never flashes
/// an empty tooltip or rebuilds the grid of accessibility elements.
private struct CalendarHeatmapHover: View {
    let data: CalendarHeatmapData
    let layout: CalendarHeatmapLayout
    let selectedDay: Date?
    @Binding var keyboardDay: Date?
    let onSelectDay: (Date) -> Void
    @State private var hoveredIndex: Int?
    @FocusState private var focused: Bool

    private func index(at point: CGPoint) -> Int? {
        layout.index(at: point, dayCount: data.elapsedDays, firstWeekday: data.firstWeekday)
    }

    private func move(_ direction: MoveCommandDirection) {
        guard focused else { return }
        let step: Int
        switch direction {
        case .left: step = -7
        case .right: step = 7
        case .up: step = -1
        case .down: step = 1
        default: return
        }
        hoveredIndex = nil
        keyboardDay = data.movedDay(from: keyboardDay ?? selectedDay, by: step)
    }

    var body: some View {
        GeometryReader { proxy in
            CalendarGridTarget(index: index) { picked in
                focused = true
                keyboardDay = nil
                onSelectDay(data.days[picked].date)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .focusable()
            .focused($focused)
            .modifier(WorkspaceSelectionFocusAppearance())
            .onMoveCommand(perform: move)
            .onValueChange(of: focused) {
                if !focused { keyboardDay = nil }
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    if keyboardDay != nil { keyboardDay = nil }
                    let next = index(at: point)
                    if hoveredIndex != next { hoveredIndex = next }
                case .ended:
                    hoveredIndex = nil
                }
            }
            .onValueChange(of: proxy.frame(in: .global)) { hoveredIndex = nil }
            .onValueChange(of: data.days.first?.date) { hoveredIndex = nil }
            if let index = hoveredIndex ?? data.days.firstIndex(where: { $0.date == keyboardDay }),
               index < data.elapsedDays {
                let cellIndex = index + data.firstWeekday
                RoundedRectangle(cornerRadius: layout.radius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.8), lineWidth: 1.2)
                    .frame(width: layout.size, height: layout.size)
                    .position(layout.center(for: cellIndex))
                    .allowsHitTesting(false)
                let tooltip = layout.tooltipFrame(for: cellIndex)
                dayTooltip(data.days[index])
                    .frame(width: tooltip.width, height: tooltip.height)
                    .position(x: tooltip.midX, y: tooltip.midY)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityHidden(true)
    }

    private func dayTooltip(_ day: CalendarHeatmapData.Day) -> some View {
        let date = day.date.formatted(.dateTime.year().month().day().weekday(.abbreviated).locale(L10n.locale))
        return VStack(alignment: .leading, spacing: 3) {
            Text(date).font(.system(size: 12, weight: .semibold)).foregroundStyle(.primary)
            Text(day.count == 0 ? L10n.tr("暂无按键记录") : L10n.tr("\(day.count.formatted()) 次按键"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.98),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
    }
}

/// A single hit target for the entire year. Clicks that end on another day
/// (or outside the grid) are cancelled, including while the view scrolls.
private struct CalendarGridTarget: NSViewRepresentable {
    let index: (CGPoint) -> Int?
    let select: (Int) -> Void

    func makeNSView(context: Context) -> Target { Target() }

    func updateNSView(_ view: Target, context: Context) {
        view.index = index
        view.select = select
    }

    final class Target: NSView {
        var index: ((CGPoint) -> Int?)?
        var select: ((Int) -> Void)?
        private var pressed: Int?

        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func mouseDown(with event: NSEvent) {
            pressed = index?(convert(event.locationInWindow, from: nil))
        }

        override func mouseUp(with event: NSEvent) {
            defer { pressed = nil }
            if let pressed, pressed == index?(convert(event.locationInWindow, from: nil)) {
                select?(pressed)
            }
        }
    }
}

/// Use the same grid for drawing, hover hit testing and tooltip placement.
struct CalendarHeatmapLayout {
    let width: CGFloat
    let weeks: Int
    private var pitch: CGFloat { width / CGFloat(weeks) }
    var size: CGFloat { pitch - min(3, pitch * 0.16) }
    var radius: CGFloat { min(4, size * 0.16) }

    func center(for index: Int) -> CGPoint {
        CGPoint(x: (CGFloat(index / 7) + 0.5) * pitch, y: (CGFloat(index % 7) + 0.5) * pitch)
    }

    func rect(for index: Int) -> CGRect {
        let center = center(for: index)
        return CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
    }

    func index(at point: CGPoint, dayCount: Int, firstWeekday: Int = 0) -> Int? {
        guard pitch > 0, point.x >= 0, point.x < width, point.y >= 0, point.y < pitch * 7 else { return nil }
        let index = Int(point.x / pitch) * 7 + Int(point.y / pitch) - firstWeekday
        return (0..<dayCount).contains(index) ? index : nil
    }

    func tooltipFrame(for index: Int) -> CGRect {
        let point = center(for: index)
        let gap = size / 2 + 6
        let height = pitch * 7
        var frame = CGRect(x: 0, y: 0, width: 154, height: 48)
        frame.origin.x = min(max(3, point.x - frame.width / 2), width - frame.width - 3)
        if point.y - gap >= frame.height {
            frame.origin.y = point.y - gap - frame.height
        } else if point.y + gap + frame.height <= height {
            frame.origin.y = point.y + gap
        } else {
            // Narrow year grids may have no vertical room around the middle
            // rows. Move beside the cell, clear of the range picker and legend.
            frame.origin.x = point.x < width / 2 ? point.x + gap : point.x - gap - frame.width
            frame.origin.y = min(max(0, point.y - frame.height / 2), height - frame.height)
        }
        return frame
    }
}
