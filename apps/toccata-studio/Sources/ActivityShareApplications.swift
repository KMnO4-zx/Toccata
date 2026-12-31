import SwiftUI

@MainActor
struct ActivityShareApplications: View {
    let distribution: AppUsageDistribution
    let identities: [String: ApplicationIdentityCache.Identity]

    private typealias Segment = AppUsageDistribution.Segment
    private let muted = Color(red: 0.35, green: 0.39, blue: 0.48)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.tr("应用分布")).font(.system(size: 30, weight: .semibold))
            if distribution.segments.isEmpty {
                Text(L10n.tr("暂无应用使用记录"))
                    .foregroundStyle(muted)
                    .padding(.top, 24)
            } else {
                VStack(spacing: 18) {
                    bar(L10n.tr("时长"), fraction: \.fraction)
                    bar(L10n.tr("按键"), fraction: distribution.keyFraction(for:))
                }
                .padding(.vertical, 24)

                Rectangle().fill(muted.opacity(0.16)).frame(height: 1)
                HStack(alignment: .top, spacing: 10) {
                    ForEach(distribution.segments) { segment in
                        legend(segment)
                    }
                }
                .padding(.top, 24)
            }
        }
        .font(.system(size: 22))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 24).padding(.bottom, 36)
        .background(.white, in: RoundedRectangle(cornerRadius: 20))
    }

    private func bar(_ label: String, fraction: (Segment) -> Double) -> some View {
        let slices = distribution.segments.map { (tint($0.id), fraction($0)) }
        return HStack(spacing: 12) {
            Text(label).frame(width: 58, alignment: .leading)
            Canvas { context, size in
                var x: CGFloat = 0
                for (color, share) in slices where share > 0 {
                    let width = size.width * share
                    let rect = CGRect(x: x, y: 0, width: width, height: size.height)
                    context.fill(Path(rect), with: .color(color))
                    x += width
                }
            }
            .frame(height: 14)
            .background(muted.opacity(0.08))
            .clipShape(Capsule())
        }
    }

    private func legend(_ segment: Segment) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(tint(segment.id)).frame(width: 19, height: 19).padding(.top, 4)
            VStack(alignment: .leading, spacing: 5) {
                Text(name(segment.id)).fontWeight(.medium).truncationMode(.middle)
                Text(duration(segment.usageMs)).foregroundStyle(muted)
                Text(L10n.tr("\(segment.keyCount.formatted()) 次")).foregroundStyle(muted)
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func duration(_ ms: Int64) -> String {
        let minutes = ms / 60_000
        if (1...60).contains(minutes) { return L10n.tr("\(minutes) 分钟") }
        return MenuActivitySnapshot.compactDuration(ms)
    }

    private func name(_ id: AppUsageDistribution.ID) -> String {
        switch id {
        case .app(let bundleID):
            return identities[bundleID]?.name ?? bundleID.split(separator: ".").last.map(String.init) ?? bundleID
        case .other:
            return L10n.tr("其他")
        }
    }

    private func tint(_ id: AppUsageDistribution.ID) -> Color {
        switch id {
        case .app(let bundleID):
            return AppActivityTint.color(for: bundleID, identity: identities[bundleID], scheme: .light)
        case .other:
            return Color(red: 0.79, green: 0.81, blue: 0.86)
        }
    }
}
