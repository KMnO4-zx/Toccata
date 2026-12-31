import AppKit
import SwiftUI

/// All sections are eager so the PNG includes the full report, even off screen.
@MainActor
struct ActivityShareCard: View {
    static let width: CGFloat = 720
    let report: ActivityShareSnapshot
    let identities: [String: ApplicationIdentityCache.Identity]
    private let ink = Color(red: 0.11, green: 0.15, blue: 0.24)
    private let muted = Color(red: 0.33, green: 0.38, blue: 0.47)
    private let blue = Color(red: 0.10, green: 0.34, blue: 0.95)
    private let violet = Color(red: 0.38, green: 0.27, blue: 0.96)

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            header
            timeline
            keyboard
            ActivityShareApplications(distribution: report.distribution, identities: identities)
            HStack {
                Label(ToccataReleaseSource.repositoryAddress, systemImage: "link")
                    .foregroundStyle(blue)
                Spacer()
                Text(L10n.tr("看见投入")).foregroundStyle(muted)
            }
            .font(.system(size: 23)).lineLimit(1).minimumScaleFactor(0.75)
            .padding(.top, 30).padding(.bottom, 44)
        }
        .padding(.horizontal, 16).padding(.top, 20)
        .frame(width: Self.width)
        .foregroundStyle(ink)
        .background(Color(red: 0.956, green: 0.97, blue: 0.987))
        .environment(\.colorScheme, .light)
        .environment(\.locale, L10n.locale)
        .environment(\.calendar, report.calendar)
        .environment(\.timeZone, report.calendar.timeZone)
        .tint(blue)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(L10n.tr("我的键盘足迹")).font(.system(size: 38, weight: .semibold))
                Spacer()
                Label("Toccata", systemImage: "square.3.layers.3d")
                    .font(.system(size: 28, weight: .semibold)).foregroundStyle(blue)
            }
            Text(report.dateLabel).font(.system(size: 25)).monospacedDigit().foregroundStyle(muted)
        }
        .padding(.horizontal, 10).padding(.bottom, 19)
    }

    private func heading(_ title: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 30, weight: .semibold))
            Spacer()
            Text(detail).font(.system(size: 22)).foregroundStyle(muted)
        }
        .lineLimit(1).minimumScaleFactor(0.75)
    }

    private var timeline: some View {
        let series = report.series
        let duration = MenuActivitySnapshot.compactDuration(report.activity.activeMs)
        let tools = AIUsageDistribution(byTool: series.byTool).segments
        return VStack(alignment: .leading, spacing: 0) {
            heading(L10n.tr("活动时间线"), detail: series.granularity.title)
                .padding(.bottom, 34)
            track(L10n.tr("按键次数"), icon: "keyboard", color: blue,
                  total: report.activity.keyCount, detail: L10n.tr("活跃 \(duration)"),
                  values: series.points.map(\.keys))
            if let usage = series.totals {
                track(L10n.tr("AI 总 Token"), icon: "sparkle", color: violet,
                      total: usage.totalTokens, detail: L10n.tr("\(usage.calls.formatted()) 次请求"),
                      values: series.points.map { $0.usage?.totalTokens })
                    .padding(.top, 44)
            }
            timeAxis.padding(.top, 12)
            if !tools.isEmpty {
                Divider().padding(.top, 36).padding(.bottom, 20)
                HStack(alignment: .top, spacing: 16) {
                    Text(L10n.tr("AI 工具")).fixedSize()
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 10) {
                        // Three brand names fit in one line at poster scale.
                        ForEach(0..<((tools.count + 2) / 3), id: \.self) { row in
                            HStack(spacing: tools.count > 2 ? 20 : 38) {
                                ForEach(tools.dropFirst(row * 3).prefix(3)) { item in
                                    HStack(spacing: 9) {
                                        Circle().fill(item.id.activityTint(in: .light))
                                            .frame(width: 18, height: 18)
                                        Text(item.id.title + " " + item.percentage)
                                    }
                                }
                            }
                        }
                    }
                }
                .font(.system(size: 22)).foregroundStyle(muted)
                .lineLimit(1).minimumScaleFactor(0.72)
            }
        }
        .padding(20).padding(.bottom, 14)
        .background(.white, in: RoundedRectangle(cornerRadius: 20))
    }

    private func track(_ title: String, icon: String, color: Color, total: Int,
                       detail: String, values: [Int?]) -> some View {
        let peak = values.compactMap { $0 }.max() ?? 0
        return VStack(spacing: 28) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 29, weight: .medium)).foregroundStyle(color)
                Text(title).font(.system(size: 26, weight: .medium))
                Text(Formatters.compactCount(total))
                    .font(.system(size: 40, weight: .semibold)).foregroundStyle(color)
                    .padding(.leading, 22)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                Text(detail).font(.system(size: 24)).foregroundStyle(muted)
            }
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Canvas { context, size in
                for y in [size.height / 2, size.height] {
                    var rule = Path()
                    rule.move(to: CGPoint(x: 0, y: y))
                    rule.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(rule, with: .color(muted.opacity(0.22)),
                                   style: StrokeStyle(lineWidth: 1, dash: y == size.height ? [] : [5, 5]))
                }
                guard peak > 0 else { return }
                let pitch = size.width / CGFloat(values.count)
                let width = min(38, pitch * 0.72)
                for (index, value) in values.enumerated() {
                    guard let value, value > 0 else { continue }
                    let height = max(2, CGFloat(value) / CGFloat(peak) * (size.height - 3))
                    let left = (CGFloat(index) + 0.5) * pitch - width / 2
                    let rect = CGRect(x: left, y: size.height - height, width: width, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: min(4, width * 0.3, height / 2)), with: .color(color))
                }
            }
            .frame(height: 153)
            .overlay {
                if peak == 0 {
                    Text(L10n.tr("暂无记录"))
                        .font(.system(size: 20)).foregroundStyle(muted)
                        .padding(.horizontal, 12).background(.white)
                }
            }
        }
    }

    private var timeAxis: some View {
        let ticks = report.axisTicks
        return GeometryReader { proxy in
            ForEach(ticks.indices, id: \.self) { index in
                let tick = ticks[index]
                Text(tick.label)
                    .frame(width: 64)
                    .position(x: min(proxy.size.width - 32, max(32, tick.position * proxy.size.width)),
                              y: proxy.size.height / 2)
            }
        }
        .font(.system(size: 19).monospacedDigit()).foregroundStyle(muted)
        .frame(height: 24)
    }

    private var keyboard: some View {
        let width = Self.width - 72
        return VStack(alignment: .leading, spacing: 24) {
            heading(L10n.tr("键盘热力图"), detail: L10n.tr("越深，按得越多"))
            KeyboardHeatmapView(counts: report.activity.keyCounts, totalCount: report.activity.keyCount,
                                fnMs: report.activity.fnMs,
                                periodDescription: L10n.tr("所选时段"), labelScale: 1.4)
                .frame(width: width, height: width / KeyboardLayout.magicKeyboard.aspectRatio)
                .allowsHitTesting(false)
        }
        .padding(20).padding(.bottom, 16)
        .background(.white, in: RoundedRectangle(cornerRadius: 20))
    }
}

@MainActor
struct ActivityShareImage {
    let png: Data
    let image: NSImage

    static func render(report: ActivityShareSnapshot,
                       identities: [String: ApplicationIdentityCache.Identity]) async throws -> Self {
        let renderer = ImageRenderer(content: ActivityShareCard(report: report, identities: identities)
            .fixedSize(horizontal: false, vertical: true))
        renderer.proposedSize = ProposedViewSize(width: ActivityShareCard.width, height: nil)
        renderer.isOpaque = true
        var size = CGSize.zero
        renderer.render { measured, _ in size = measured }
        guard size.width > 0, size.height > 0, size.height.isFinite else { throw ActivityShareError.renderFailed }
        // Bound the bitmap size without cutting off any part of the report.
        let scale = min(2, 16_000 / size.height, sqrt(32_000_000 / (size.width * size.height)))
        guard scale >= 0.5 else { throw ActivityShareError.rangeTooLarge }
        renderer.scale = scale
        guard let cgImage = renderer.cgImage else { throw ActivityShareError.renderFailed }
        // ImageRenderer needs the main actor, but compressing the full-size bitmap does not.
        let png = try await Task.detached(priority: .userInitiated) {
            guard let bytes = NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:])
            else { throw ActivityShareError.renderFailed }
            return bytes
        }.value
        return Self(png: png, image: NSImage(cgImage: cgImage, size: size))
    }

    func copy(to pasteboard: NSPasteboard = .general) throws {
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else { throw ActivityShareError.copyFailed }
    }

    func save(to url: URL) throws { try png.write(to: url, options: .atomic) }
}
