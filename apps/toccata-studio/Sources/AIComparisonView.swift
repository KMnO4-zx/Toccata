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

struct AIComparisonView: View {
    let series: AIActivitySeries
    let rhythm: AIRhythm?
    let optionsSpan: AITrendSpan
    let tool: AIHarness?
    let now: Date
    let loadingRange: Bool
    let onGranularityChange: (AITrendGranularity) -> Void

    @ObservedObject private var language = LanguageSettings.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.workspacePageActive) private var pageActive
    @AppStorage("aiActivity.showRhythmCurves") private var prefersCurves = true
    @State private var hover: Date?
    @State private var pinned: Date?
    @FocusState private var focused: Bool

    private var selection: Date? { pinned ?? hover }
    private var curves: Bool { rhythm != nil && prefersCurves }
    private var barTint: Color { tool?.activityTint(in: scheme) ?? .indigo }
    private var tokenColor: Color { curves ? .indigo : barTint }
    private var chartHint: String {
        curves ? L10n.tr("两条线表示相对强度，斜纹表示重合部分。悬停查看实际用量。") : L10n.tr("两行分别按各自峰值显示")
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
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: AITrendPlot.spacing) {
                    legend(L10n.tr("全机按键"), peak: series.keyPeak, limit: rhythm?.keyLimit, color: .blue)
                    legend(L10n.tr("总 Token"), peak: series.tokenPeak, limit: rhythm?.tokenLimit,
                           color: tokenColor, dashed: true)
                    Color.clear.frame(height: AITrendPlot.tickHeight)
                }
                .frame(width: 112, alignment: .leading)
                .overlay(alignment: .bottomLeading) {
                    if curves {
                        HStack(spacing: 6) {
                            Canvas { context, size in
                                context.stroke(AITrendPlot.hatching(width: size.width, height: size.height),
                                               with: .color(.indigo.opacity(0.55)), lineWidth: 1)
                            }
                            .frame(width: 18, height: 10)
                            .background(.indigo.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 2))
                            Text(L10n.tr("重合部分")).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(height: AITrendPlot.tickHeight)
                    }
                }
                .animation(reduceMotion ? nil : WorkspaceMotion.branchChange, value: curves)
                chart(point: point)
            }
            Divider()
            detail(point)
        }
        .aiActivityCard()
        .onChange(of: plotID) { _ in clearSelection() }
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
    }

    private func legend(_ title: String, peak: Int?, limit: Int?, color: Color, dashed: Bool = false) -> some View {
        let subtitle: String
        if curves, let rhythm {
            if let selection, let index = series.points.firstIndex(where: { $0.id == selection }) {
                let sample = rhythm.samples[index]
                let intensity = (dashed ? sample.tokens : sample.keys).map { String(Int(($0 * 100).rounded())) }
                subtitle = L10n.tr("相对强度 \(intensity ?? "—")")
            } else {
                subtitle = L10n.tr("参考上限 \(limit.map(Formatters.compactCount) ?? "—")")
            }
        } else {
            subtitle = L10n.tr("峰值 \(peak?.formatted() ?? "—")")
        }
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if curves {
                    Path { line in
                        line.move(to: CGPoint(x: 1, y: 4))
                        line.addLine(to: CGPoint(x: 17, y: 4))
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: dashed ? [4, 4] : []))
                    .frame(width: 18, height: 8)
                } else {
                    Circle().fill(color).frame(width: 8, height: 8)
                }
                Text(title).font(.system(size: 12, weight: .medium))
            }
            Text(subtitle)
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.8)
        }.frame(height: AITrendPlot.trackHeight)
    }

    private func chart(point: AIActivitySeries.Point) -> some View {
        GeometryReader { proxy in
            let pitch = proxy.size.width / CGFloat(max(1, series.points.count))
            ZStack(alignment: .topLeading) {
                AITrendPlot(series: series, tokenColor: barTint, now: now, rhythm: rhythm, blend: curves ? 1 : 0)
                    .equatable()
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.32), value: curves)
                    .id(plotID)
                    .transition(.opacity)
                if let index = series.points.firstIndex(where: { $0.id == selection }) {
                    // Keep the cursor attached to the pointer, even during a fast sweep.
                    if curves, let rhythm {
                        rhythmCursor(rhythm.samples[index])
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

    private func rhythmCursor(_ sample: AIRhythm.Sample) -> some View {
        Rectangle()
            .fill(Color.primary.opacity(pinned == nil ? 0.32 : 0.55))
            .frame(width: 1, height: AITrendPlot.baseline)
            .overlay(alignment: .top) {
                if let value = sample.keys { marker(at: value, color: .blue, size: 10) }
            }
            .overlay(alignment: .top) {
                if let value = sample.tokens { marker(at: value, color: .indigo, size: 7) }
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
                    AIRhythmBadge(score: rhythm.score, usesFallback: rhythm.usesFallback,
                                  smooth: series.granularity == .fiveMinutes)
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
