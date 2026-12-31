import SwiftUI

struct CalendarHeatmapView: View {
    @ObservedObject private var interfaceLanguage = LanguageSettings.shared
    @EnvironmentObject private var refresher: LiveRefresher
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var isExpanded: Bool

    private let repo = StatsRepository()
    @State private var data: CalendarHeatmapData?
    @State private var isReloading = false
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
            // Keep the loaded grid while collapsed and allow for today's outline.
            chart(language: language)
                .fixedSize(horizontal: false, vertical: true)
                .frame(height: isExpanded ? nil : 0, alignment: .top)
                .opacity(isExpanded ? 1 : 0)
                .padding(.horizontal, 2)
                .clipped()
                .padding(.horizontal, -2)
                .padding(.top, isExpanded ? 12 : 0)
                .allowsHitTesting(isExpanded)
                .accessibilityHidden(!isExpanded)
        }
        .onAppear(perform: reload)
        .onReceive(refresher.$generation.dropFirst()) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in reload() }
    }

    private var header: some View {
        Button {
            isExpanded.toggle()
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L10n.tr("活跃日历")).font(.headline)
                    Text(dateRangeTitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 0 : -90))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isExpanded ? L10n.tr("收起活跃日历") : L10n.tr("展开活跃日历"))
        .accessibilityValue(isExpanded ? L10n.tr("已展开") : L10n.tr("已收起"))
        .overlay(alignment: .trailing) {
            if isExpanded {
                Picker(L10n.tr("选择年份"), selection: selection) {
                    Text(L10n.tr("最近一年")).tag(CalendarHeatmapPeriod.rollingYear)
                    ForEach(data?.years ?? [], id: \.self) { year in
                        Text(verbatim: String(year)).tag(CalendarHeatmapPeriod.year(year))
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 116)
                .padding(.trailing, 30)
                .transition(.opacity)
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
            let next = data?.selecting(period)
            withAnimation(reduceMotion ? nil : WorkspaceMotion.detailChange) { data = next }
        })
    }

    private func chart(language: AppLanguage) -> some View {
        let scale = CalendarHeatmapScale(counts: data?.days.map(\.count) ?? [])
        let colors = colorScheme == .dark ? Self.darkColors : Self.lightColors
        return VStack(alignment: .leading, spacing: 11) {
            if let data {
                CalendarHeatmapGrid(data: data, scale: scale, colors: colors, language: language)
                    .id(data.period)
                    .transition(reduceMotion ? .identity : .opacity)
            } else {
                Color.clear.aspectRatio(53.0 / 7, contentMode: .fit)
                    .padding(.leading, 30).padding(.top, 16)
            }
            footer(scale: scale, colors: colors)
        }
        .opacity(data == nil ? 0 : 1)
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

    private func reload() {
        guard !isReloading else {
            refreshPending = true
            return
        }
        isReloading = true
        let repo = repo
        let requested = data?.period ?? .rollingYear
        Task {
            let loaded = await Task.detached(priority: .utility) {
                CalendarHeatmapData(counts: repo.dailyCounts(), period: requested)
            }.value
            // A menu selection made during the query wins over the captured one.
            let current = data?.period ?? .rollingYear
            let result: CalendarHeatmapData
            if case .year(let year) = current, !loaded.years.contains(year) {
                result = loaded.selecting(.rollingYear)
            } else {
                result = loaded.selecting(current)
            }
            if data != result { data = result }
            isReloading = false
            if refreshPending {
                refreshPending = false
                reload()
            }
        }
    }
}

private struct CalendarHeatmapGrid: View {
    let data: CalendarHeatmapData
    let scale: CalendarHeatmapScale
    let colors: [Color]
    let language: AppLanguage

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
            ForEach(data.days.indices, id: \.self) { index in
                let day = data.days[index]
                let cell = RoundedRectangle(cornerRadius: layout.radius, style: .continuous)
                Group {
                    if day.isFuture {
                        cell.strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
                            .accessibilityHidden(true)
                    } else {
                        cell.fill(colors[scale.level(for: day.count)])
                            .overlay {
                                if day.isToday {
                                    cell.strokeBorder(colors[4], lineWidth: 1.25).padding(-2)
                                }
                            }
                            .accessibilityLabel(L10n.tr("\(day.dateKey)\(day.isToday ? L10n.tr("，今天") : "")，\(day.count) 次按键"))
                    }
                }
                .frame(width: layout.size, height: layout.size)
                .position(layout.center(for: index + data.firstWeekday))
            }
            CalendarHeatmapHover(data: data, layout: layout)
        }
        .aspectRatio(CGFloat(weekCount) / 7, contentMode: .fit)
        .font(.system(size: 10))
        .padding(.leading, 30)
        .padding(.top, 16)
        .accessibilityElement(children: .contain)
    }
}

/// One tracking area covers the gutters, so moving across a row never flashes
/// an empty tooltip or rebuilds the grid of accessibility elements.
private struct CalendarHeatmapHover: View {
    let data: CalendarHeatmapData
    let layout: CalendarHeatmapLayout
    @State private var hoveredIndex: Int?

    var body: some View {
        GeometryReader { proxy in
            Color.clear.contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        let next = layout.index(at: point, dayCount: data.elapsedDays, firstWeekday: data.firstWeekday)
                        if hoveredIndex != next { hoveredIndex = next }
                    case .ended:
                        hoveredIndex = nil
                    }
                }
                .onValueChange(of: proxy.frame(in: .global)) { hoveredIndex = nil }
                .onValueChange(of: data.days.first?.date) { hoveredIndex = nil }
            if let index = hoveredIndex, index < data.elapsedDays {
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
