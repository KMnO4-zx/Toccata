import CryptoKit
import Foundation

/// Resolve only known locations. Detection never opens a transcript.
struct AISourceLocations: Sendable {
    let home: URL
    let environment: [String: String]

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
         environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.home = home
        let paths = ["CLAUDE_CONFIG_DIR", "CODEX_HOME", "XDG_DATA_HOME", "OPENCODE_DB",
                     "KIMI_CODE_HOME", "KIMI_SHARE_DIR", "DSH_HOME", "DSH_DESKTOP_NEXT_HOME"]
        self.environment = environment.filter { paths.contains($0.key) }
    }

    private func path(_ variable: String, fallback: URL) -> URL {
        guard let path = environment[variable], path.hasPrefix("/") else { return fallback }
        return URL(fileURLWithPath: path)
    }

    func roots(_ tool: AIHarness) -> [URL] {
        switch tool {
        case .claude:
            let dir = path("CLAUDE_CONFIG_DIR", fallback: home.appendingPathComponent(".claude"))
            return [dir.appendingPathComponent("projects")]
        case .codex:
            let dir = path("CODEX_HOME", fallback: home.appendingPathComponent(".codex"))
            return ["sessions", "archived_sessions"].map { dir.appendingPathComponent($0) }
        case .openCode:
            let dir = path("XDG_DATA_HOME", fallback: home.appendingPathComponent(".local/share"))
                .appendingPathComponent("opencode")
            let database = path("OPENCODE_DB", fallback: dir.appendingPathComponent("opencode.db"))
            return [FileManager.default.fileExists(atPath: database.path)
                    ? database : dir.appendingPathComponent("storage/message")]
        case .kimiCode:
            let current = path("KIMI_CODE_HOME", fallback: home.appendingPathComponent(".kimi-code"))
            let legacy = path("KIMI_SHARE_DIR", fallback: home.appendingPathComponent(".kimi"))
            return (current == legacy ? [current] : [current, legacy]).map { $0.appendingPathComponent("sessions") }
        case .zCode:
            return [home.appendingPathComponent(".zcode/cli/db/db.sqlite")]
        case .deepSeek:
            return [deepSeekHome.appendingPathComponent("sessions")]
        case .antigravity:
            return ["antigravity", "antigravity-insiders", "antigravity-ide", "antigravity-cli", "antigravity-acp"]
                .map { home.appendingPathComponent(".gemini/" + $0) }
        }
    }

    func detected() -> Set<AIHarness> {
        Set(AIHarness.allCases.filter { tool in
            if tool == .deepSeek, hasDeepSeekSettings { return true }
            return roots(tool).contains { root in
                if tool == .antigravity {
                    return (try? antigravityFiles(in: root, detectOnly: true).isEmpty) == false
                }
                return FileManager.default.fileExists(atPath: root.path)
            }
        })
    }

    fileprivate func files(_ tool: AIHarness) throws -> [URL] {
        let manager = FileManager.default
        var files = [URL]()
        var foundRoot = false
        for root in roots(tool) {
            var directory: ObjCBool = false
            guard manager.fileExists(atPath: root.path, isDirectory: &directory) else { continue }
            foundRoot = true
            if tool == .deepSeek { return try deepSeekFiles(in: root) }
            if tool == .antigravity {
                files += try antigravityFiles(in: root)
                continue
            }
            if tool == .zCode || (tool == .openCode && !directory.boolValue) { return [root] }
            var failure: Error?
            guard directory.boolValue,
                  let entries = manager.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                                                   options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                                   errorHandler: { _, error in failure = error; return false })
            else { throw CocoaError(.fileReadNoPermission) }
            for case let file as URL in entries {
                try Task.checkCancellation()
                guard file.pathExtension == (tool == .openCode ? "json" : "jsonl") else { continue }
                if tool == .codex, !file.lastPathComponent.hasPrefix("rollout-") { continue }
                if tool == .kimiCode, file.lastPathComponent != "wire.jsonl" { continue }
                let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                if info.isRegularFile == true, info.isSymbolicLink != true { files.append(file) }
            }
            if let failure { throw failure }
        }
        guard foundRoot else { throw CocoaError(.fileNoSuchFile) }
        return files
    }
}

struct AISourceSummary: Equatable, Sendable {
    // Local calendar boundaries are chosen at display time, including after a zone change.
    static let bucketMs: Int64 = 5 * 60 * 1_000
    var fiveMinuteBuckets: [Int64: [AIModel: AIUsage]] = [:]
    var updated: Date?
    var unavailable = false
    var cacheFailure = false
}

private struct AIFileStamp: Codable, Equatable {
    let size: UInt64
    let modified: Date
    let inode: UInt64
    var wal: Date?
    var walSize: UInt64?

    init(_ file: URL, database: Bool) throws {
        let manager = FileManager.default
        let attributes = try manager.attributesOfItem(atPath: file.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let bytes = attributes[.size] as? NSNumber, let date = attributes[.modificationDate] as? Date
        else { throw CocoaError(.fileReadUnknown) }
        size = bytes.uint64Value
        modified = date
        inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        if database, let log = try? manager.attributesOfItem(atPath: file.path + "-wal") {
            wal = log[.modificationDate] as? Date
            walSize = (log[.size] as? NSNumber)?.uint64Value
        }
    }
}

/// Serializes imports and revocation. The cache is disposable and private to this app.
/// Replacing a changed file's contribution handles edits, truncation and mirrored archives.
actor AIUsageIndex {
    private struct Entry: Codable {
        let stamp: AIFileStamp
        let transcriptStamp: AIFileStamp?
        let calls: [AIUsageRecord]
        // Legacy entries still supply totals while the importer backfills model names.
        let includesModelMetadata: Bool?
    }
    private struct Cache: Codable {
        var files: [String: Entry] = [:]
        var updated: Date?
    }
    private let locations: AISourceLocations
    private let directory: URL
    private var caches: [AIHarness: Cache] = [:]
    private var summaries: [AIHarness: AISourceSummary] = [:]

    init(locations: AISourceLocations = AISourceLocations(),
         directory: URL = AppPaths.supportDirectory.appendingPathComponent("AIUsage")) {
        self.locations = locations
        self.directory = directory
    }

    private func file(_ tool: AIHarness) -> URL {
        directory.appendingPathComponent(tool.rawValue + "-v1.plist")
    }

    private func hash(_ value: String) -> String {
        Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
    }

    func remove(_ tool: AIHarness) throws {
        caches[tool] = nil
        summaries[tool] = nil
        do { try FileManager.default.removeItem(at: file(tool)) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { }
    }

    func cached(_ tool: AIHarness) -> AISourceSummary? {
        if let value = summaries[tool] { return value }
        guard let data = try? Data(contentsOf: file(tool)),
              let cache = try? PropertyListDecoder().decode(Cache.self, from: data) else { return nil }
        caches[tool] = cache
        let value = summary(cache)
        summaries[tool] = value
        return value
    }

    private func summary(_ cache: Cache) -> AISourceSummary {
        var distinct: [String: AIUsageRecord] = [:]
        for entry in cache.files.values {
            for call in entry.calls {
                if let old = distinct[call.id] {
                    // A copied thread may also contain an earlier revision of this reply.
                    if (old.timeMs, old.output, old.input, old.cacheRead, old.cacheWrite, old.model ?? "") >=
                        (call.timeMs, call.output, call.input, call.cacheRead, call.cacheWrite, call.model ?? "") { continue }
                }
                distinct[call.id] = call
            }
        }
        var result = AISourceSummary(updated: cache.updated)
        for call in distinct.values {
            let bucket = call.timeMs / AISourceSummary.bucketMs * AISourceSummary.bucketMs
            let model = call.model.map(AIModel.named) ?? .unknown
            result.fiveMinuteBuckets[bucket, default: [:]][model, default: AIUsage()] += AIUsage(
                calls: 1, input: call.input, output: call.output, cacheRead: call.cacheRead, cacheWrite: call.cacheWrite)
        }
        return result
    }

    private func read(_ url: URL, tool: AIHarness, database: Bool, transcript: URL?) throws -> [AIUsageRecord] {
        let rows: [AIUsageRecord]
        switch tool {
        case .codex: rows = try AICodexReader.read(url)
        case .claude: rows = try AIMessageReader.claude(url)
        case .kimiCode: rows = try AIKimiReader.read(url)
        case .zCode: rows = try AIZCodeReader.database(url)
        case .deepSeek: rows = try AIDeepSeekReader.read(url)
        case .antigravity:
            rows = try database ? AIAntigravityReader.database(url, transcript: transcript)
                                : Array(AIAntigravityReader.transcript(url).values)
        case .openCode:
            rows = try database ? AIOpenCodeReader.database(url) : AIOpenCodeReader.message(url)
        }
        return rows.compactMap { row in
            guard !row.id.isEmpty, row.timeMs > 0,
                  [row.input, row.output, row.cacheRead, row.cacheWrite].allSatisfy({ (0...Int(UInt32.max)).contains($0) })
            else { return nil }
            return AIUsageRecord(id: hash(row.id), timeMs: row.timeMs, input: row.input, output: row.output,
                                 cacheRead: row.cacheRead, cacheWrite: row.cacheWrite, model: row.model)
        }
    }

    func refresh(_ tool: AIHarness, progress: @Sendable (AISourceSummary) -> Void = { _ in }) throws -> AISourceSummary {
        try Task.checkCancellation()
        let previous = cached(tool)
        var cache = caches[tool] ?? Cache()
        let paths = try locations.files(tool)
        var pending: [(url: URL, key: String, stamp: AIFileStamp, db: Bool, log: URL?, logStamp: AIFileStamp?)] = []
        var found = Set<String>()
        var failed = false
        for url in paths {
            let key = hash(url.path)
            found.insert(key)
            let db = tool == .zCode || (tool == .openCode && url.pathExtension != "json")
                || (tool == .antigravity && url.pathExtension == "db")
            do {
                let stamp = try AIFileStamp(url, database: db)
                let log = tool == .antigravity && db ? AISourceLocations.cliTranscript(for: url) : nil
                let logStamp = try log.map { try AIFileStamp($0, database: false) }
                let old = cache.files[key]
                if old?.stamp != stamp || old?.transcriptStamp != logStamp || old?.includesModelMetadata != true {
                    pending.append((url, key, stamp, db, log, logStamp))
                }
            } catch { failed = true }
        }
        let removed = cache.files.keys.filter { !found.contains($0) }
        for key in removed { cache.files.removeValue(forKey: key) }
        var lastReport = Date()
        for item in pending.sorted(by: { $0.stamp.modified > $1.stamp.modified }) {
            try Task.checkCancellation()
            do {
                let calls = try autoreleasepool { try read(item.url, tool: tool, database: item.db, transcript: item.log) }
                cache.files[item.key] = Entry(stamp: item.stamp, transcriptStamp: item.logStamp,
                                              calls: calls, includesModelMetadata: true)
            } catch is CancellationError { throw CancellationError() }
            catch { failed = true }
            if previous == nil, Date().timeIntervalSince(lastReport) >= 0.5 {
                progress(summary(cache))
                lastReport = Date()
            }
        }
        try Task.checkCancellation()
        if let previous, pending.isEmpty, removed.isEmpty, !previous.cacheFailure {
            var result = previous
            result.unavailable = failed
            summaries[tool] = result
            return result
        }
        if !failed { cache.updated = Date() }
        var result = summary(cache)
        result.unavailable = failed
        try Task.checkCancellation()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            let bytes = try PropertyListEncoder().encode(cache)
            try Task.checkCancellation()
            try bytes.write(to: file(tool), options: .atomic)
        } catch is CancellationError { throw CancellationError() }
        catch { result.cacheFailure = true }
        caches[tool] = cache
        summaries[tool] = result
        return result
    }
}
