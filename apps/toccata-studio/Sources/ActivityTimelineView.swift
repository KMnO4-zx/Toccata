import SwiftUI

enum ActivityTimelineSelection: Hashable {
    case followRange
    case range(ActivityRange)
}

struct ActivityTimelineView: View {
    let snapshot: ActivitySnapshot
    let range: ActivityRange
    @Binding var selection: ActivityTimelineSelection
    let referenceDate: Date

    @ObservedObject private var interfaceLanguage = LanguageSettings.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.workspacePageActive) private var pageActive
    @State private var showsCalendar = false
    @State private var expanded = false
    @State private var cursor: Cursor?
    @FocusState private var focusedDay: Date?

    private struct Cursor: Equatable {
        let day: Date
        let index: Int
    }

    var body: some View {
        let _ = interfaceLanguage.language
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(L10n.tr("活跃时间线")).font(.system(size: 15, weight: .semibold))
                Text(L10n.tr("每格 15 分钟"))
                    .font(.callout).foregroundStyle(.secondary)
                    .help(L10n.tr("每格 15 分钟，颜色越深表示活跃时间越长"))
                Spacer(minLength: 4)
                if snapshot.days.count > 7 {
                    Button {
                        cursor = nil
                        withAnimation(reduceMotion ? nil : WorkspaceMotion.branchChange) { expanded.toggle() }
                    } label: {
                        Text(expanded ? L10n.tr("仅显示最近 7 天") : L10n.tr("显示全部 \(snapshot.days.count) 天"))
                    }
                    .buttonStyle(.link).font(.callout)
                }
                rangeMenu
            }
            rows
                .id(range)
                .transition(.opacity)
                .animation(reduceMotion ? nil : WorkspaceMotion.detailChange, value: range)
            if snapshot.keyCount == 0 && snapshot.activeMs == 0 {
                Label(snapshot.errorMessage == nil ? L10n.tr("这段时间还没有键盘活动。任务可以照常记在收集箱。") :
                      L10n.tr("暂无可读取的键盘记录。采集服务运行后，这里会自动更新。"), systemImage: "keyboard")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .overlayPreferenceValue(ActivityTimelineBoundsKey.self) { bounds in
            GeometryReader { proxy in
                if let cursor, let anchor = bounds[cursor.day],
                   let day = snapshot.days.first(where: { $0.id == cursor.day }),
                   day.buckets.indices.contains(cursor.index) {
                    let strip = proxy[anchor]
                    let width = min(240, proxy.size.width)
                    let height: CGFloat = 132
                    let pitch = (strip.width + 2) / CGFloat(day.buckets.count)
                    let midpoint = strip.minX + pitch * (CGFloat(cursor.index) + 0.5) - 1
                    let x = min(max(midpoint, width / 2), proxy.size.width - width / 2)
                    // The single-day card is shorter than the tooltip. Place it
                    // outside the strip and flip below near the window's top.
                    let above = proxy.frame(in: .global).minY + strip.minY > height + 24
                    let y = above ? strip.minY - height / 2 - 10 : strip.maxY + height / 2 + 10
                    bucketTooltip(day.buckets[cursor.index], day: day.date)
                        .frame(width: width, height: height)
                        .position(x: x, y: y)
                        .accessibilityHidden(true)
                }
                Color.clear.onValueChange(of: proxy.frame(in: .global)) { cursor = nil }
            }
            .allowsHitTesting(false)
        }
        .onValueChange(of: pageActive) {
            if !pageActive {
                cursor = nil
                focusedDay = nil
                showsCalendar = false
            }
        }
        .onValueChange(of: range) { cursor = nil; expanded = false }
        .onValueChange(of: snapshot.days.first?.id) { cursor = nil }
        .onValueChange(of: focusedDay) {
            cursor = focusedDay.map { Cursor(day: $0, index: 0) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            cursor = nil
        }
        .onDisappear { cursor = nil }
    }

    private var rangeMenu: some View {
        let period = range.interval(now: referenceDate, calendar: .current)
        let dates = CalendarDateRange(start: period.start, end: period.end.addingTimeInterval(-1))
        return Menu {
            rangeOption(L10n.tr("跟随范围"), selected: selection == .followRange) {
                selection = .followRange
            }
            ForEach(ActivityRange.keyboardPresets) { preset in
                rangeOption(preset.rawValue, selected: selection == .range(preset)) {
                    selection = .range(preset)
                }
            }
            Divider()
            rangeOption(L10n.tr("自定义时段"), selected: isCustomSelection) { showsCalendar = true }
        } label: {
            HStack(spacing: 7) {
                Text(rangeTitle(dates))
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium))
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 10).frame(height: 26)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel(L10n.tr("时间范围"))
        .accessibilityValue(rangeTitle(dates))
        .popover(isPresented: $showsCalendar, arrowEdge: .bottom) {
            CalendarDateRangePicker(initialRange: dates.limitedCustomRange(), referenceDate: referenceDate,
                                    onCancel: { showsCalendar = false },
                                    onApply: { dates in
                                        selection = .range(.custom(dates.limitedCustomRange()))
                                        showsCalendar = false
                                    })
        }
    }

    private var isCustomSelection: Bool {
        if case .range(.custom) = selection { return true }
        return false
    }

    private func rangeOption(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if selected { Label(title, systemImage: "checkmark") }
            else { Text(title) }
        }
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func rangeTitle(_ dates: CalendarDateRange) -> String {
        if selection == .followRange { return L10n.tr("跟随范围") }
        guard case .custom = range else { return range.rawValue }
        let style = Date.FormatStyle.dateTime.month(.twoDigits).day(.twoDigits).locale(L10n.locale)
        if dates.start == dates.end { return dates.start.formatted(style) }
        return "\(dates.start.formatted(style)) – \(dates.end.formatted(style))"
    }

    @ViewBuilder private var rows: some View {
        if snapshot.days.count == 1, let day = snapshot.days.first {
            VStack(spacing: 6) {
                strip(for: day).frame(height: 27)
                hourLabels
            }
        } else if !snapshot.days.isEmpty {
            VStack(spacing: 9) {
                HStack(spacing: 12) {
                    Text(L10n.tr("日期")).frame(width: 56, alignment: .leading)
                    hourLabels
                    Text(L10n.tr("活跃 / 按键 / Fn")).frame(width: 172, alignment: .trailing)
                }
                .font(.caption).foregroundStyle(.secondary)
                ForEach(snapshot.days.suffix(expanded ? snapshot.days.count : 7)) { day in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(day.date, format: .dateTime.month(.twoDigits).day(.twoDigits).locale(L10n.locale))
                                .font(.callout.weight(.medium))
                            Text(day.date, format: .dateTime.weekday(.abbreviated).locale(L10n.locale))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(width: 56, alignment: .leading)
                        strip(for: day).frame(height: 23)
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(Formatters.duration(ms: day.activeMs)).font(.callout.weight(.semibold))
                            Text("\(L10n.tr("\(day.keyCount.formatted()) 次按键")) · Fn \(Formatters.duration(ms: day.fnMs))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                        .frame(width: 172, alignment: .trailing)
                    }
                    .transition(.opacity)
                }
            }
        }
    }

    private var hourLabels: some View {
        HStack(spacing: 0) {
            ForEach(0...8, id: \.self) { tick in
                if tick > 0 { Spacer(minLength: 0) }
                Text(String(format: "%02d", tick * 3))
            }
        }
        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    // One drawing surface and one adjustable accessibility element per day,
    // even when the month is expanded to nearly 3,000 quarter-hours.
    private func strip(for day: ActivityDay) -> some View {
        let selected = cursor?.day == day.id ? cursor?.index : nil
        return GeometryReader { proxy in
            let pitch = (proxy.size.width + 2) / CGFloat(max(1, day.buckets.count))
            Canvas { context, size in
                for (index, bucket) in day.buckets.enumerated() {
                    let rect = CGRect(x: pitch * CGFloat(index), y: 0, width: max(1, pitch - 2), height: size.height)
                    let shape = Path(roundedRect: rect, cornerRadius: 2)
                    context.fill(shape, with: .color(bucketColor(fraction: bucket.fraction)))
                    if index == selected {
                        let inset = Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 2)
                        context.stroke(inset, with: .color(.primary.opacity(0.65)), lineWidth: 1)
                    }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                guard pageActive, case .active(let point) = phase, !day.buckets.isEmpty,
                      CGRect(origin: .zero, size: proxy.size).contains(point) else {
                    if cursor?.day == day.id { cursor = nil }
                    return
                }
                let index = min(day.buckets.count - 1, Int((point.x + 1) / pitch))
                let next = Cursor(day: day.id, index: index)
                if cursor != next { cursor = next }
            }
        }
        .anchorPreference(key: ActivityTimelineBoundsKey.self, value: .bounds) { [day.id: $0] }
        .focusable(pageActive)
        .focused($focusedDay, equals: day.id)
        .modifier(WorkspaceSelectionFocusAppearance())
        .onMoveCommand { direction in
            guard pageActive, direction == .left || direction == .right else { return }
            move(in: day, by: direction == .left ? -1 : 1)
        }
        .onExitCommand { cursor = nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.date(day.date, full: true))
        .accessibilityValue(bucketDescription(day, index: selected))
        .accessibilityAdjustableAction { direction in move(in: day, by: direction == .increment ? 1 : -1) }
    }

    private func move(in day: ActivityDay, by offset: Int) {
        let index: Int
        if let cursor, cursor.day == day.id {
            index = cursor.index + offset
        } else {
            index = offset > 0 ? 0 : day.buckets.count - 1
        }
        guard day.buckets.indices.contains(index) else { return }
        cursor = Cursor(day: day.id, index: index)
    }

    private func bucketDescription(_ day: ActivityDay, index: Int?) -> String {
        guard let index, day.buckets.indices.contains(index) else {
            return L10n.tr("活跃 \(Formatters.duration(ms: day.activeMs))，Fn 按住 \(Formatters.duration(ms: day.fnMs))，\(day.keyCount) 次按键")
        }
        let bucket = day.buckets[index]
        return bucketTimeRange(bucket) + " · " + L10n.tr("活跃 \(Formatters.duration(ms: bucket.activeMs))，Fn 按住 \(Formatters.duration(ms: bucket.fnMs))，\(bucket.keyCount) 次按键")
    }

    private func bucketTooltip(_ bucket: ActivityBucket, day: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(day, format: .dateTime.month(.twoDigits).day(.twoDigits))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(bucketTimeRange(bucket))
            }
            .font(.system(size: 12, weight: .semibold))
            Divider()
            tooltipValue(L10n.tr("键盘活跃"), value: Formatters.duration(ms: bucket.activeMs))
            tooltipValue(L10n.tr("Fn 按住"), value: Formatters.duration(ms: bucket.fnMs))
            tooltipValue(L10n.tr("按键次数"), value: L10n.tr("\(bucket.keyCount.formatted()) 次"))
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .lineLimit(1)
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.14), radius: 8, x: 0, y: 3)
    }

    private func tooltipValue(_ title: String, value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).fontWeight(.medium)
        }
    }

    private func bucketColor(fraction: Double) -> Color {
        fraction > 0 ? Color.accentColor.opacity(0.18 + fraction * 0.82) : Color.primary.opacity(0.045)
    }

    private func bucketTimeRange(_ bucket: ActivityBucket) -> String {
        let start = Date(timeIntervalSince1970: Double(bucket.startMs) / 1000)
        let end = Date(timeIntervalSince1970: Double(bucket.endMs) / 1000)
        let clock = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
            .locale(Locale(identifier: "en_GB"))
        let endLabel = Calendar.current.isDate(start, inSameDayAs: end) ? end.formatted(clock) : "24:00"
        return "\(start.formatted(clock))–\(endLabel)"
    }
}

private struct ActivityTimelineBoundsKey: PreferenceKey {
    static var defaultValue: [Date: Anchor<CGRect>] = [:]

    static func reduce(value: inout [Date: Anchor<CGRect>], nextValue: () -> [Date: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}
