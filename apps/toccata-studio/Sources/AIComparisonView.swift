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

struct AIComparisonView: View {
    let series: AIActivitySeries
    let tool: AIHarness?
    let now: Date
    let loadingRange: Bool

    @ObservedObject private var language = LanguageSettings.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.workspacePageActive) private var pageActive
    @State private var selection: Date?
    @FocusState private var focused: Bool

    private var tokenColor: Color { tool?.activityTint(in: scheme) ?? .indigo }
    private let trackHeight: CGFloat = 72
    private let trackSpacing: CGFloat = 10
    private let tickHeight: CGFloat = 20

    private var dateTitle: String {
        let start = series.interval.start
        let last = series.interval.end.addingTimeInterval(-1)
        if series.hourly {
            return start.formatted(.dateTime.year().month().day().locale(L10n.locale))
        }
        return (start..<last).formatted(.interval.year().month().day().locale(L10n.locale))
    }

    var body: some View {
        let _ = language.language
        let keyPeak = series.points.compactMap(\.keys).max()
        let tokenPeak = series.points.compactMap { $0.usage?.totalTokens }.max()
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 7) {
                Text(L10n.tr("活动趋势")).font(.system(size: 15, weight: .semibold))
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                    .help(L10n.tr("两行分别按各自峰值显示"))
                    .accessibilityLabel(L10n.tr("两行分别按各自峰值显示"))
                Spacer()
                if loadingRange { ProgressView().controlSize(.small) }
                Label(dateTitle, systemImage: "calendar")
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: trackSpacing) {
                    legend(L10n.tr("全机按键"), peak: keyPeak, color: .blue)
                    legend(L10n.tr("总 Token"), peak: tokenPeak, color: tokenColor)
                    Color.clear.frame(height: tickHeight)
                }
                .frame(width: 112, alignment: .leading)
                chart(keys: keyPeak ?? 0, tokens: tokenPeak ?? 0)
            }
            Divider()
            detail(series.detail(at: selection, now: now))
        }
        .aiActivityCard()
        .onChange(of: series.interval) { _ in selection = nil }
        .onValueChange(of: pageActive) {
            if !pageActive {
                selection = nil
                focused = false
            }
        }
        .onChange(of: focused) { if !$0 { selection = nil } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            selection = nil
        }
    }

    private func legend(_ title: String, peak: Int?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(title).font(.system(size: 12, weight: .medium))
            }
            Text(L10n.tr("峰值 \(peak?.formatted() ?? "—")"))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.8)
        }.frame(height: trackHeight)
    }

    private func chart(keys: Int, tokens: Int) -> some View {
        GeometryReader { proxy in
            let width = proxy.size.width / CGFloat(max(1, series.points.count))
            ZStack(alignment: .leading) {
                VStack(spacing: trackSpacing) {
                    guides
                    guides
                    Color.clear.frame(height: tickHeight)
                }
                if let index = series.points.firstIndex(where: { $0.id == selection }) {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.blue.opacity(0.09))
                        .frame(width: width)
                        .offset(x: CGFloat(index) * width)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: index)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
                HStack(spacing: 0) {
                    ForEach(series.points) { point in
                        let selected = point.id == selection
                        Button {
                            selection = point.id
                            focused = true
                        } label: {
                            VStack(spacing: trackSpacing) {
                                bar(point.keys, peak: keys, width: width, color: .blue)
                                bar(point.usage?.totalTokens, peak: tokens, width: width, color: tokenColor)
                                Text(tick(point))
                                    .font(.system(size: 11, weight: selected ? .semibold : .regular).monospacedDigit())
                                    .foregroundStyle(selected ? Color.blue : Color.secondary)
                                    .lineLimit(1).minimumScaleFactor(0.8)
                                    .frame(height: tickHeight)
                            }
                            .frame(width: width)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(point.start > now)
                        .accessibilityLabel(pointTitle(point))
                        .accessibilityValue(L10n.tr("全机按键 \(point.keys?.formatted() ?? "—")，总 Token \(point.usage?.totalTokens.formatted() ?? "—")"))
                        .accessibilityAddTraits(selected ? [.isSelected] : [])
                    }
                }
                .id(series.interval)
                .transition(.opacity)
            }
            .animation(reduceMotion ? nil : WorkspaceMotion.detailChange, value: series.interval)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                guard pageActive else { return }
                let date = series.hoveredDate(phase, in: proxy.size, now: now)
                if selection != date { selection = date }
            }
        }
        .frame(height: 2 * (trackHeight + trackSpacing) + tickHeight)
        .focusable(pageActive)
        .focused($focused)
        .modifier(WorkspaceSelectionFocusAppearance())
        .onMoveCommand { direction in
            guard pageActive, focused, direction == .left || direction == .right,
                  let last = series.points.lastIndex(where: { $0.start <= now }) else { return }
            let step = direction == .left ? -1 : 1
            let index = series.points.firstIndex { $0.id == selection }
            let next = index.map { $0 + step } ?? (step < 0 ? last : 0)
            guard (0...last).contains(next) else { return }
            selection = series.points[next].id
        }
        .onExitCommand { selection = nil }
        .accessibilityIdentifier("ai-comparison")
    }

    private var guides: some View {
        Color.clear.frame(height: trackHeight)
            .overlay {
                GeometryReader { proxy in
                    Path { path in
                        let y = proxy.size.height / 2
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: proxy.size.width, y: y))
                    }
                    .stroke(Color.primary.opacity(0.075), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                }
            }
            .overlay(alignment: .bottom) { Rectangle().fill(Color.primary.opacity(0.09)).frame(height: 1) }
            .allowsHitTesting(false)
    }

    private func bar(_ value: Int?, peak: Int, width: CGFloat, color: Color) -> some View {
        let fraction = CGFloat(value ?? 0) / CGFloat(max(peak, 1))
        let height = fraction == 0 ? 0 : max(1.5, (trackHeight - 6) * fraction)
        return RoundedRectangle(cornerRadius: min(4, width * 0.16), style: .continuous)
            .fill(LinearGradient(colors: [color.opacity(0.78), color], startPoint: .top, endPoint: .bottom))
            .frame(width: min(32, width * 0.52), height: height)
            .frame(height: trackHeight, alignment: .bottom)
            .animation(reduceMotion ? nil : WorkspaceMotion.pageChange, value: fraction)
    }

    private func detail(_ point: AIActivitySeries.Point) -> some View {
        let previewing = selection != nil
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(previewing ? pointTitle(point) : L10n.tr("时段合计"))
                    .font(.system(size: 13, weight: .semibold))
                Text("·").foregroundStyle(.tertiary)
                Text(tool?.title ?? L10n.tr("全部工具")).foregroundStyle(.secondary)
                Spacer()
                if !previewing {
                    Label(series.hourly ? L10n.tr("悬停查看每小时明细") : L10n.tr("悬停查看每日明细"),
                          systemImage: "cursorarrow")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(height: 18)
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
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: previewing)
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

    private func tick(_ point: AIActivitySeries.Point) -> String {
        if series.hourly {
            let hour = Calendar.current.component(.hour, from: point.start)
            return hour % 3 == 0 ? String(format: "%02d", hour) : ""
        }
        let parts = Calendar.current.dateComponents([.month, .day], from: point.start)
        if series.points.count > 14 { return String(parts.day ?? 0) }
        return "\(parts.month ?? 0)/\(parts.day ?? 0)"
    }

    private func pointTitle(_ point: AIActivitySeries.Point) -> String {
        let style = Date.FormatStyle.dateTime.month().day().weekday().locale(L10n.locale)
        let day = point.start.formatted(style)
        guard series.hourly else { return day }
        let hour = Date.FormatStyle.dateTime.hour().minute().locale(L10n.locale)
        return day + " · " + point.start.formatted(hour) + " – " + point.end.formatted(hour)
    }
}
