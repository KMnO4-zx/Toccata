import SwiftUI

@MainActor
struct AppUsageDistributionView: View {
    let distribution: AppUsageDistribution
    let identities: [String: ApplicationIdentityCache.Identity]
    let interval: DateInterval

    private typealias ID = AppUsageDistribution.ID
    private typealias Segment = AppUsageDistribution.Segment

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.workspacePageActive) private var pageActive
    @State private var hovered: ID?
    @State private var pinned: ID?
    @State private var showsOthers = false

    private var highlighted: ID? { showsOthers ? .other : hovered ?? pinned }

    var body: some View {
        let segments = distribution.segments
        let ids = segments.map(\.id)
        VStack(alignment: .leading, spacing: 12) {
            summary(segments.first { $0.id == highlighted })
            if segments.isEmpty {
                Label(L10n.tr("暂无应用使用记录"), systemImage: "app.dashed")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(height: 52)
            } else {
                UsageShareBar(segments: segments, highlighted: highlighted, tint: tint,
                              onSelect: select, onHover: hover)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { legend }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading),
                                             count: segments.count == 4 ? 2 : 3), spacing: 4) {
                        legend
                    }
                }
            }
        }
        .animation(reduceMotion ? nil : WorkspaceMotion.editPress, value: highlighted)
        .animation(reduceMotion ? nil : WorkspaceMotion.detailChange, value: ids)
        .onValueChange(of: pageActive) {
            if !pageActive {
                hovered = nil
                showsOthers = false
            }
        }
        .onValueChange(of: interval) {
            hovered = nil
            pinned = nil
            showsOthers = false
        }
        .onChange(of: ids) { ids in
            hovered = nil
            if let pinned, !ids.contains(pinned) { self.pinned = nil }
            if !ids.contains(.other) { showsOthers = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            hovered = nil
        }
    }

    private func summary(_ segment: Segment?) -> some View {
        let total = L10n.tr("应用合计") + " " + Formatters.duration(ms: distribution.totalMs)
            + " · " + L10n.tr("\(distribution.totalKeys.formatted()) 次按键")
        return HStack(spacing: 8) {
            Text(L10n.tr("应用活跃度")).font(.system(size: 15, weight: .semibold)).fixedSize()
                .help(L10n.tr("按键盘活动估算各应用的活跃时长占比") + "\n" + total)
            Spacer(minLength: 4)
            if let segment {
                if segment.id == pinned {
                    Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary)
                }
                marker(segment.id)
                Text(name(segment.id)).fontWeight(.medium).truncationMode(.middle)
                Text(Formatters.duration(ms: segment.usageMs)).fontWeight(.semibold).fixedSize()
                Text("·").foregroundStyle(.tertiary)
                Text(L10n.tr("\(segment.keyCount.formatted()) 次按键")).foregroundStyle(.secondary).fixedSize()
            } else if !distribution.segments.isEmpty {
                Label(L10n.tr("悬停查看明细，点击固定"), systemImage: "cursorarrow")
                    .foregroundStyle(.secondary).accessibilityValue(total)
            }
        }
        .font(.callout)
        .lineLimit(1).monospacedDigit()
        .frame(height: 20)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("app-activity-summary")
    }

    private var legend: some View {
        ForEach(distribution.segments) { segment in
            if segment.id == .other {
                legendButton(segment)
                    .popover(isPresented: $showsOthers, arrowEdge: .bottom) {
                        OtherAppsView(apps: distribution.others, totalMs: distribution.totalMs)
                    }
            } else {
                legendButton(segment)
            }
        }
    }

    private func legendButton(_ segment: Segment) -> some View {
        let id = segment.id
        let selected = id == pinned || (id == .other && showsOthers)
        let title = name(id)
        return Button { select(id) } label: {
            HStack(spacing: 5) {
                marker(id)
                if case .app(let bundleID) = id, let icon = identities[bundleID]?.icon {
                    Image(nsImage: icon).resizable().frame(width: 20, height: 20)
                }
                Text(title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(segment.percentage).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                if id == .other {
                    Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 12))
            .padding(.horizontal, 7)
            .frame(height: 30)
            .background(tint(id).opacity(selected ? 0.15 : hovered == id ? 0.09 : 0),
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover($0, id) }
        .help(id == .other ? L10n.tr("查看其他应用明细") : selected ? L10n.tr("取消固定") : title)
        .accessibilityLabel(title)
        .accessibilityValue(segment.percentage + ", " + Formatters.duration(ms: segment.usageMs)
                            + ", " + L10n.tr("\(segment.keyCount.formatted()) 次按键"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func select(_ id: ID) {
        if id == .other {
            showsOthers.toggle()
        } else {
            pinned = pinned == id ? nil : id
        }
    }

    private func hover(_ inside: Bool, _ id: ID) {
        guard pageActive else { return }
        if inside { hovered = id }
        else if hovered == id { hovered = nil }
    }

    private func name(_ id: ID) -> String {
        switch id {
        case .app(let bundleID): return identities[bundleID]?.name ?? bundleID
        case .other: return L10n.tr("其他 \(distribution.others.count) 个应用")
        }
    }

    private func tint(_ id: ID) -> Color {
        switch id {
        case .app(let bundleID):
            return AppActivityTint.color(for: bundleID, identity: identities[bundleID], scheme: scheme)
        case .other:
            return Color(nsColor: .systemGray)
        }
    }

    private func marker(_ id: ID) -> some View {
        Circle().fill(tint(id)).frame(width: 8, height: 8)
    }
}

@MainActor
private struct OtherAppsView: View {
    let apps: [AppRank]
    let totalMs: Int64

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.tr("其他 \(apps.count) 个应用")).font(.headline)
                Spacer()
                Text(L10n.tr("占全部应用时长")).font(.caption).foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(apps) { app in
                        let identity = ApplicationIdentityCache.shared.identity(for: app.app)
                        let share = Double(app.usageMs) / Double(max(totalMs, 1))
                        HStack(spacing: 8) {
                            if let icon = identity.icon {
                                Image(nsImage: icon).resizable().frame(width: 22, height: 22)
                            } else {
                                Image(systemName: "app.fill").foregroundStyle(.secondary).frame(width: 22)
                            }
                            Text(identity.name).lineLimit(1).truncationMode(.middle).help(app.app)
                            Spacer(minLength: 0)
                            Text(Formatters.duration(ms: app.usageMs)).fixedSize()
                            Text(L10n.tr("\(app.keyCount.formatted()) 次按键"))
                                .foregroundStyle(.secondary).frame(width: 110, alignment: .trailing)
                            Text(UsageShareFormat.percentage(share))
                                .fontWeight(.medium).frame(width: 56, alignment: .trailing)
                        }
                        .font(.callout.monospacedDigit())
                        .frame(height: 34)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.trailing, 8)
            }
            .frame(width: 440, height: CGFloat(min(8, apps.count)) * 34)
        }
        .padding(16)
    }
}
