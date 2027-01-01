import Foundation
import Combine

@MainActor
final class AIActivityStore: ObservableObject {
#if TOCCATA_DEMO
    // The demo uses a temporary home, ignores source path overrides and never imports logs.
    static let shared: AIActivityStore = {
        let store = AIActivityStore(locations: AISourceLocations(home: AppPaths.supportDirectory, environment: [:]))
        let now = Date()
        store.summaries = DemoAIActivity.summaries(now: now)
        store.enabled = Set(store.summaries.keys)
        store.detected = store.enabled
        store.hasDetected = true
        store.lastChecked = now
        return store
    }()
#else
    static let shared = AIActivityStore()
#endif

    @Published private(set) var detected: Set<AIHarness> = []
    @Published private(set) var hasDetected = false
    @Published private(set) var enabled: Set<AIHarness>
    @Published private(set) var summaries: [AIHarness: AISourceSummary] = [:]
    @Published private(set) var importing: AIHarness?
    @Published private(set) var lastChecked: Date?
    @Published private var failedRemovals: Set<AIHarness> = []
    var cleanupFailed: Bool { !failedRemovals.isEmpty }

    /// Share the last completed local import, never progress from an initial scan.
    var shareSummaries: [AIHarness: AISourceSummary] {
        summaries.filter { enabled.contains($0.key) && $0.value.updated != nil }
    }

    private let defaults: UserDefaults
    private let locations: AISourceLocations
    private let index: AIUsageIndex
    private var scan: Task<Void, Never>?
    private var cleanup: Task<Void, Never>?
    private var revision = 0
    private var detecting = false
    private static let permissionKey = "aiActivity.enabledSources"
    private static let seenKey = "aiActivity.knownSources"

    init(defaults: UserDefaults = .standard, locations: AISourceLocations = AISourceLocations(),
         cacheDirectory: URL = AppPaths.supportDirectory.appendingPathComponent("AIUsage")) {
        self.defaults = defaults
        self.locations = locations
        self.index = AIUsageIndex(locations: locations, directory: cacheDirectory)
        enabled = Set((defaults.stringArray(forKey: Self.permissionKey) ?? []).compactMap(AIHarness.init(rawValue:)))
        // A previous launch may have ended between revoking access and clearing the cache.
        clearCaches(Set(AIHarness.allCases).subtracting(enabled))
    }

    var newSources: [AIHarness] {
        let seen = Set(defaults.stringArray(forKey: Self.seenKey) ?? [])
        return AIHarness.allCases.filter { detected.contains($0) && !seen.contains($0.rawValue) && !enabled.contains($0) }
    }

    func detect() {
        guard !detecting else { return }
        detecting = true
        Task { [locations] in
            let found = await Task.detached(priority: .utility) { locations.detected() }.value
            if detected != found { detected = found }
            if !hasDetected { hasDetected = true }
            detecting = false
        }
    }

    func setEnabled(_ tools: Set<AIHarness>) {
        defaults.set(detected.union(tools).map(\.rawValue), forKey: Self.seenKey)
        guard tools != enabled else { return }
        scan?.cancel()
        scan = nil
        revision += 1
        let revoked = enabled.subtracting(tools)
        defaults.set(tools.map(\.rawValue), forKey: Self.permissionKey)
        enabled = tools
        importing = nil
        lastChecked = nil
        if !revoked.isEmpty {
            summaries = summaries.filter { tools.contains($0.key) }
            clearCaches(revoked)
        }
        refresh()
    }

    private func clearCaches(_ tools: Set<AIHarness>) {
        guard !tools.isEmpty else { return }
        // A rapid off/on sequence must finish the deletion before a new import.
        cleanup = Task(priority: .utility) { [weak self, index, previous = cleanup] in
            await previous?.value
            var failed = Set<AIHarness>()
            for tool in tools {
                do { try await index.remove(tool) }
                catch { failed.insert(tool) }
            }
            guard let self else { return }
            let remaining = failedRemovals.subtracting(tools).union(failed)
            if remaining != failedRemovals { failedRemovals = remaining }
        }
    }

    func refresh(after seconds: TimeInterval = 0) {
#if !TOCCATA_DEMO
        guard !enabled.isEmpty, scan == nil else { return }
        if seconds > 0, let lastChecked, Date().timeIntervalSince(lastChecked) < seconds { return }
        detect()
        let token = revision
        let tools = AIHarness.allCases.filter(enabled.contains)
        // Include cache warm-up in the busy state, even for a very fast scan.
        importing = tools.first
        scan = Task(priority: .utility) { [index, cleanup] in
            await cleanup?.value
            guard !Task.isCancelled else { return }
            for tool in tools where summaries[tool] == nil {
                let cached = await index.cached(tool)
                guard !Task.isCancelled else { return }
                if let cached { summaries[tool] = cached }
            }
            for tool in tools {
                if importing != tool { importing = tool }
                let summary: AISourceSummary
                do {
                    summary = try await index.refresh(tool) { [weak self] partial in
                        Task { @MainActor in
                            guard let self, self.revision == token, self.importing == tool,
                                  self.summaries[tool]?.updated == nil else { return }
                            self.summaries[tool] = partial
                        }
                    }
                } catch {
                    var stale = summaries[tool] ?? AISourceSummary()
                    stale.unavailable = true
                    summary = stale
                }
                guard !Task.isCancelled else { return }
                if summaries[tool] != summary { summaries[tool] = summary }
            }
            lastChecked = Date()
            importing = nil
            scan = nil
        }
#endif
    }
}
