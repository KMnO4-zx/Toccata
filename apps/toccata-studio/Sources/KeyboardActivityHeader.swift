import SwiftUI

enum KeyboardUsageRanking {
    struct Entry: Identifiable, Equatable {
        let keycode: Int
        let name: String
        let count: Int
        var id: Int { keycode }
    }

    static func topFive(counts: [Int: Int], layout: KeyboardLayout = .magicKeyboard) -> [Entry] {
        counts.filter { $0.value > 0 }
            .sorted { lhs, rhs in
                lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value
            }
            .prefix(5)
            .map { code, count in
                Entry(keycode: code,
                      name: layout.keys.first { $0.code == code }?.readableLabel ?? "Key\(code)",
                      count: count)
            }
    }
}

struct KeyboardActivityHeader: View {
    @ObservedObject private var interfaceLanguage = LanguageSettings.shared
    let title: String
    let totalCount: Int
    let counts: [Int: Int]

    @State private var showsRanking = false

    var body: some View {
        let _ = interfaceLanguage.language
        let entries = KeyboardUsageRanking.topFive(counts: counts)
        HStack(spacing: 12) {
            Text(title).font(.system(size: 15, weight: .semibold)).fixedSize()
                .help(L10n.tr("悬停查看次数与占比 · Fn 同时显示按住时长"))
            Spacer(minLength: 0)
            if !entries.isEmpty {
                Button { showsRanking.toggle() } label: {
                    HStack(spacing: 8) {
                        Text(L10n.tr("常用按键")).foregroundStyle(.secondary)
                        ViewThatFits(in: .horizontal) {
                            compactKeys(entries.prefix(3))
                            compactKeys(entries.prefix(1))
                            Color.clear.frame(width: 0, height: 1)
                        }
                        Image(systemName: "chevron.down").font(.caption).foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.tr("所选时段按键次数前五名"))
                .popover(isPresented: $showsRanking, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(L10n.tr("常用按键")).font(.headline)
                        ForEach(entries) { entry in
                            HStack {
                                keyBadge(entry.name)
                                Spacer()
                                keyStatistics(entry)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .font(.callout)
                    .frame(width: 230).padding(16)
                }
            }
        }
        .frame(height: 22)
    }

    private func compactKeys(_ entries: ArraySlice<KeyboardUsageRanking.Entry>) -> some View {
        HStack(spacing: 12) {
            ForEach(entries) { entry in
                HStack(spacing: 5) {
                    keyBadge(entry.name)
                    Text(L10n.tr("\(entry.count.formatted()) 次")).monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        .fixedSize()
    }

    private func keyBadge(_ name: String) -> some View {
        Text(name)
            .fontWeight(.medium)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
    }

    private func keyStatistics(_ entry: KeyboardUsageRanking.Entry) -> some View {
        Text(L10n.tr("\(entry.count.formatted()) 次") + " · " +
             Formatters.keyPercentage(count: entry.count, totalCount: totalCount))
            .monospacedDigit()
            .foregroundStyle(.secondary)
    }
}
