import SwiftUI

extension AIActivitySeries {
    // Both rows, the space between the bars and the ticks share a single hit area.
    func hoveredDate(_ phase: HoverPhase, in size: CGSize, now: Date) -> Date? {
        guard case .active(let position) = phase, !points.isEmpty, size.width > 0,
              CGRect(origin: .zero, size: size).contains(position) else { return nil }
        let index = Int(position.x / (size.width / CGFloat(points.count)))
        guard points.indices.contains(index), points[index].start <= now else { return nil }
        return points[index].id
    }
}

extension AITrendGranularity {
    var title: String {
        switch self {
        case .fiveMinutes: return L10n.tr("每 5 分钟")
        case .quarterHour: return L10n.tr("每 15 分钟")
        case .hour: return L10n.tr("每小时")
        case .threeHours: return L10n.tr("每 3 小时")
        case .day: return L10n.tr("每天")
        }
    }
}

private extension AIRhythm.Movement {
    var title: String {
        switch self {
        case .peak: return L10n.tr("同步波峰")
        case .valley: return L10n.tr("同步波谷")
        case .rising: return L10n.tr("同步上升")
        case .falling: return L10n.tr("同步下降")
        case .opposite: return L10n.tr("方向相反")
        case .mostlyKeys: return L10n.tr("按键变化更大")
        case .mostlyTokens: return L10n.tr("Token 变化更大")
        }
    }
}

struct AIComparisonView: View {
    static let styleAnimation = Animation.easeInOut(duration: 0.28)

    let series: AIActivitySeries
    let rhythm: AIRhythm?
    let optionsSpan: AITrendSpan
    let tool: AIHarness?
    let now: Date
    let loadingRange: Bool
    @Binding var prefersCurves: Bool
    let onGranularityChange: (AITrendGranularity) -> Void

    @ObservedObject private var language = LanguageSettings.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.colorScheme) private var scheme
    @Environment(\.workspacePageActive) private var pageActive
    @AppStorage("aiActivity.smoothRhythm") private var smooth = false
    @State private var hover: Date?
    @State private var pinned: Date?
    @FocusState private var focused: Bool
    @State private var emphasis: CGFloat = 0

    private var smoothingAnimation: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.24) }
    private var selection: Date? { pinned ?? hover }
    private var curves: Bool { rhythm != nil && prefersCurves }
    private var barTint: Color { tool?.activityTint(in: scheme) ?? .indigo }
    private var tokenColor: Color { curves ? AITrendPlot.tokenLine : barTint }
    private var chartHint: String {
        curves ? L10n.tr("每格显示按键和 Token 各占所选时段总量的比例。悬停图例可突出一条曲线，悬停图表可查看实际用量。") : L10n.tr("两行分别按各自峰值显示")
    }
    private struct PlotID: Hashable {
        let interval: DateInterval
        let granularity: AITrendGranularity
        let tool: AIHarness?
    }

    private var plotID: PlotID {
        PlotID(interval: series.interval, granularity: series.granularity, tool: tool)
    }

    private var dateTitle: String {
        let start = series.interval.start
        let last = series.interval.end.addingTimeInterval(-1)
        if series.span == .singleDay {
            return start.formatted(.dateTime.year().month().day().locale(L10n.locale))
        }
        return (start..<last).formatted(.interval.year().month().day().locale(L10n.locale))
    }

    var body: some View {
        let _ = language.language
        let point = series.detail(at: selection, now: now)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 7) {
                Text(L10n.tr("活动趋势")).font(.system(size: 15, weight: .semibold))
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                    .help(chartHint)
                    .accessibilityLabel(chartHint)
                if optionsSpan.options.count > 1 {
                    SettingsPopoverPicker(title: L10n.tr("时间粒度"), options: optionsSpan.options,
                        selection: Binding(get: { series.granularity }, set: onGranularityChange),
                        optionTitle: { $0.title }, popoverWidth: 156)
                        .padding(.leading, 5)
                        .accessibilityIdentifier("ai-trend-granularity")
                }
                if rhythm != nil {
                    WorkspaceSegmentedControl(title: L10n.tr("图表样式"), selection: $prefersCurves,
                        options: [false, true], optionSymbol: { $0 ? "chart.xyaxis.line" : "chart.bar.fill" },
                        optionTitle: { $0 ? L10n.tr("双曲线") : L10n.tr("柱状图") })
                        .padding(.leading, 5)
                        .accessibilityIdentifier("ai-trend-style")
                }
                Spacer()
                if loadingRange { ProgressView().controlSize(.small) }
                Label(dateTitle, systemImage: "calendar")
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(height: 32)
            VStack(spacing: 8) {
                if curves, let rhythm {
                    rhythmLegend(rhythm)
                        .transition(.opacity)
                }
                HStack(spacing: 10) {
                    if curves, let rhythm {
                        shareAxis(rhythm)
                    } else {
                        VStack(alignment: .leading, spacing: AITrendPlot.spacing) {
                            barLegend(L10n.tr("全机按键"), peak: series.keyPeak, color: .blue)
                            barLegend(L10n.tr("总 Token"), peak: series.tokenPeak, color: barTint)
                            Color.clear.frame(height: AITrendPlot.tickHeight)
                        }
                        .frame(width: 114, alignment: .leading)
                    }
                    chart(point: point)
                }
            }
            Divider()
            detail(point)
        }
        .aiActivityCard()
        .animation(reduceMotion ? nil : Self.styleAnimation, value: curves)
        .onChange(of: plotID) { _ in clearSelection() }
        .onChange(of: curves) { _ in emphasis = 0 }
        .onValueChange(of: pageActive) {
            if !pageActive {
                clearSelection()
                focused = false
            }
        }
        // Switching chart styles moves keyboard focus to the selector. Retain
        // the pinned interval so its absolute and relative values can be compared.
        .onChange(of: focused) { if !$0 { hover = nil } }
        .onExitCommand { clearSelection() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            clearSelection()
        }
    }

    private func clearSelection() {
        pinned = nil
        hover = nil
        emphasis = 0
    }

    private func barLegend(_ title: String, peak: Int?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(title).font(.system(size: 12, weight: .medium))
            }
            Text(L10n.tr("峰值 \(peak?.formatted() ?? "—")"))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.8)
        }.frame(height: AITrendPlot.trackHeight)
    }

    private func shareAxis(_ rhythm: AIRhythm) -> some View {
        ZStack(alignment: .topTrailing) {
            ForEach(0..<3, id: \.self) { i in
                let fraction = Double(i) / 2
                Text(UsageShareFormat.percentage(rhythm.ceiling * fraction))
                    .font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
                    .frame(height: 16)
                    .offset(y: AITrendPlot.baseline - AITrendPlot.curveHeight * fraction - 8)
            }
        }
        .frame(width: 36, height: AITrendPlot.height, alignment: .topTrailing)
        .accessibilityHidden(true)
    }

    private func rhythmLegend(_ rhythm: AIRhythm) -> some View {
        let index = series.points.firstIndex { $0.id == selection }
        let sample = index.map { rhythm.samples[$0] }
        let movement = index.flatMap { rhythm.movement(at: $0) }
        let strength = index.map { rhythm.changes[$0]?.similarity ?? 0 } ?? 1
        return HStack(spacing: 12) {
            traceLegend(L10n.tr("按键占比"), color: AITrendPlot.keyLine, share: sample?.keys, focus: -1)
            traceLegend(L10n.tr("Token 占比"), color: AITrendPlot.tokenLine, share: sample?.tokens, focus: 1)
            HStack(spacing: 5) {
                Capsule().fill(AITrendPlot.syncTint.opacity(strength)).frame(width: 16, height: 4)
                Text(index == nil ? L10n.tr("同步起伏") : movement?.title ?? "—")
                    .foregroundStyle(.secondary).minimumScaleFactor(0.85)
            }
            .help(L10n.tr("时间轴下的色带越深，两项变化的方向和幅度越接近。"))
            .opacity(emphasis == 0 ? 1 : 0.35)
            Spacer(minLength: 0).overlay(alignment: .trailing) {
                if smooth && index != nil {
                    ViewThatFits(in: .horizontal) {
                        Text(L10n.tr("数值为原始数据"))
                            .font(.caption).foregroundStyle(.secondary).fixedSize()
                        Color.clear.frame(width: 0, height: 0)
                    }
                }
            }
            Toggle(L10n.tr("平滑显示"), isOn: $smooth)
                .toggleStyle(.switch).controlSize(.mini)
                .font(.callout).foregroundStyle(.secondary)
                .help(L10n.tr("只平滑连续活跃的相邻点。占比、明细和同步度始终使用原始数据。"))
                .accessibilityIdentifier("ai-rhythm-smoothing")
        }
        .lineLimit(1)
        .font(.system(size: 12, weight: .medium))
        .frame(height: 22)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: emphasis)
    }

    private func traceLegend(_ title: String, color: Color, share: Double?, focus: CGFloat) -> some View {
        HStack(spacing: 6) {
            Path { line in
                line.move(to: CGPoint(x: 1, y: 4))
                line.addLine(to: CGPoint(x: 17, y: 4))
            }
            .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round,
                                               dash: differentiate && focus > 0 ? [5, 4] : []))
            .frame(width: 18, height: 8)
            Text(title).minimumScaleFactor(0.85)
            Text(selection == nil ? "" : share.map(UsageShareFormat.percentage) ?? "—")
                .monospacedDigit().foregroundStyle(color)
                .frame(width: 44, alignment: .leading)
        }
        .frame(height: 22)
        .contentShape(Rectangle())
        .opacity(emphasis == -focus ? 0.38 : 1)
        .onHover { inside in
            if inside { emphasis = focus }
            else if emphasis == focus { emphasis = 0 }
        }
    }

    private func chart(point: AIActivitySeries.Point) -> some View {
        GeometryReader { proxy in
            let pitch = proxy.size.width / CGFloat(max(1, series.points.count))
            ZStack(alignment: .topLeading) {
                AITrendPlot(series: series, tokenColor: barTint, now: now, rhythm: rhythm,
                            blend: curves ? 1 : 0, emphasis: emphasis, smoothing: smooth ? 1 : 0,
                            differentiate: differentiate)
                    .equatable()
                    .animation(smoothingAnimation, value: smooth)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: emphasis)
                    .id(plotID)
                    .transition(.opacity)
                if let index = series.points.firstIndex(where: { $0.id == selection }) {
                    // Keep the cursor attached to the pointer, even during a fast sweep.
                    if curves, let rhythm {
                        rhythmCursor(smooth ? rhythm.smoothed[index] : rhythm.samples[index], ceiling: rhythm.ceiling)
                            .animation(smoothingAnimation, value: smooth)
                            .offset(x: (CGFloat(index) + 0.5) * pitch - 0.5)
                    } else {
                        barCursor(pitch: pitch).offset(x: CGFloat(index) * pitch)
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .animation(reduceMotion ? nil : WorkspaceMotion.detailChange, value: plotID)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                guard pageActive, pinned == nil else { return }
                let date = series.hoveredDate(phase, in: proxy.size, now: now)
                if hover != date { hover = date }
            }
            .onTapGesture { location in
                guard pageActive else { return }
                let date = series.hoveredDate(.active(location), in: proxy.size, now: now)
                hover = nil
                pinned = pinned == date ? nil : date
                focused = true
            }
        }
        .frame(height: AITrendPlot.height)
        .focusable(pageActive)
        .focused($focused)
        .modifier(WorkspaceSelectionFocusAppearance())
        .onMoveCommand { direction in
            guard focused, direction == .left || direction == .right else { return }
            move(by: direction == .left ? -1 : 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(selection == nil ? dateTitle : pointTitle(point))
        .accessibilityValue(L10n.tr("全机按键 \(point.keys?.formatted() ?? "—")，总 Token \(point.usage?.totalTokens.formatted() ?? "—")"))
        .accessibilityAdjustableAction { move(by: $0 == .increment ? 1 : -1) }
        .accessibilityIdentifier("ai-comparison")
    }

    private func rhythmCursor(_ sample: AIRhythm.Sample, ceiling: Double) -> some View {
        Rectangle()
            .fill(Color.primary.opacity(pinned == nil ? 0.32 : 0.55))
            .frame(width: 1, height: AITrendPlot.baseline)
            .overlay(alignment: .top) {
                if let value = sample.keys { marker(at: value / ceiling, color: AITrendPlot.keyLine, size: 10) }
            }
            .overlay(alignment: .top) {
                if let value = sample.tokens { marker(at: value / ceiling, color: AITrendPlot.tokenLine, size: 7) }
            }
            .allowsHitTesting(false)
    }

    private func marker(at value: Double, color: Color, size: CGFloat) -> some View {
        Circle().fill(color)
            .frame(width: size, height: size)
            .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
            .offset(y: AITrendPlot.baseline - CGFloat(value) * AITrendPlot.curveHeight - size / 2)
    }

    private func barCursor(pitch: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: min(7, pitch / 3), style: .continuous)
            .fill(Color.blue.opacity(pitch < 12 ? 0.17 : 0.09))
            .frame(width: pitch, height: AITrendPlot.height - AITrendPlot.tickHeight - AITrendPlot.spacing)
            .overlay {
                if pitch < 12 {
                    Rectangle().fill(Color.primary.opacity(0.32)).frame(width: 1)
                }
            }
            .overlay(alignment: .bottom) {
                if pitch < 12 {
                    Circle().fill(Color.blue).frame(width: 5, height: 5).offset(y: 6)
                }
            }
            .transition(.opacity)
            .allowsHitTesting(false)
    }

    private func move(by step: Int) {
        guard pageActive, let last = series.points.lastIndex(where: { $0.start <= now }) else { return }
        let index = series.points.firstIndex { $0.id == selection }
        let next = index.map { $0 + step } ?? (step < 0 ? last : 0)
        guard (0...last).contains(next) else { return }
        hover = nil
        pinned = series.points[next].id
    }

    private func detail(_ point: AIActivitySeries.Point) -> some View {
        let previewing = selection != nil
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(previewing ? pointTitle(point) : L10n.tr("时段合计"))
                    .font(.system(size: 13, weight: .semibold))
                Text("·").foregroundStyle(.tertiary)
                Text(tool?.title ?? L10n.tr("全部工具")).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if pinned != nil {
                    Button(action: clearSelection) {
                        Label(L10n.tr("取消锁定"), systemImage: "pin.slash")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help(L10n.tr("按 Esc 返回时段合计"))
                } else if previewing {
                    Label(L10n.tr("点击锁定时段"), systemImage: "pin")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Label(series.granularity == .day ? L10n.tr("悬停查看每日明细") : L10n.tr("悬停查看时段明细"),
                          systemImage: "cursorarrow")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let rhythm {
                    AIRhythmBadge(score: rhythm.score)
                        .padding(.leading, 4)
                }
            }
            .lineLimit(1).frame(height: rhythm == nil ? 18 : 24)
            HStack(spacing: 24) {
                metric(L10n.tr("全机按键"), icon: "keyboard", color: .blue, value: point.keys)
                Divider()
                metric(L10n.tr("总 Token"), icon: "sparkles", color: tokenColor, value: point.usage?.totalTokens)
                Divider()
                metric(L10n.tr("请求次数"), icon: "arrow.up.arrow.down", color: .teal, value: point.usage?.calls)
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 18) {
                if let usage = point.usage, usage.totalTokens > 0 || usage.calls > 0 {
                    Text(L10n.tr("未缓存输入 \(usage.input.formatted())"))
                    Text(L10n.tr("输出 \(usage.output.formatted())"))
                    Text(L10n.tr("缓存读取 \(usage.cacheRead.formatted())"))
                    Text(L10n.tr("缓存写入 \(usage.cacheWrite.formatted())"))
                } else {
                    Text(point.usage == nil ? L10n.tr("暂无可用数据") : L10n.tr("这段时间没有记录到 AI 调用"))
                }
            }
            .font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(height: 16)
        }
        .animation(reduceMotion ? nil : WorkspaceMotion.detailChange, value: tool)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ai-period-detail")
    }

    private func metric(_ title: String, icon: String, color: Color, value: Int?) -> some View {
        let exact = value?.formatted() ?? "—"
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(color)
                Text(title).foregroundStyle(.secondary)
            }.font(.system(size: 12, weight: .medium))
            Text(value.map(Formatters.compactCount) ?? "—")
                .font(.system(size: 23, weight: .semibold).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.65)
                .contentTransition(.numericText())
                .help(exact)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(exact)
    }

    private func pointTitle(_ point: AIActivitySeries.Point) -> String {
        let day = point.start.formatted(.dateTime.month().day().weekday().locale(L10n.locale))
        guard series.granularity != .day else { return day }
        let clock = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
            .locale(Locale(identifier: "en_GB"))
        if TimeZone.current.secondsFromGMT(for: point.start) != TimeZone.current.secondsFromGMT(for: point.end) {
            let zoned = clock.timeZone(.specificName(.short))
            return "\(day) · \(point.start.formatted(zoned)) – \(point.end.formatted(zoned))"
        }
        let end = Calendar.current.isDate(point.start, inSameDayAs: point.end) ? point.end.formatted(clock) : "24:00"
        return "\(day) · \(point.start.formatted(clock)) – \(end)"
    }
}
