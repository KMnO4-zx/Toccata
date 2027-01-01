import Foundation

extension AISourceLocations {
    private var deepSeekSettings: [URL] {
        let support = home.appendingPathComponent("Library/Application Support")
        return ["DSH NEXT/home/desktop-next-location.json", "DSH Desktop/data-directory/state.json"]
            .map { support.appendingPathComponent($0) }
    }

    // Detection can inspect the presence of a custom directory setting, not its contents.
    var hasDeepSeekSettings: Bool {
        deepSeekSettings.contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    var deepSeekHome: URL {
        func directory(_ value: String?) -> URL? {
            guard let value else { return nil }
            if value.hasPrefix("~/") { return home.appendingPathComponent(String(value.dropFirst(2))) }
            return value.hasPrefix("/") ? URL(fileURLWithPath: value) : nil
        }
        if let path = directory(environment["DSH_HOME"]) { return path }
        struct Settings: Decodable {
            let home, activeHome: String?
            let version: Int?
        }
        for url in deepSeekSettings {
            guard let file = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? file.close() }
            guard let data = try? file.read(upToCount: 64 * 1024),
                  let config = try? JSONDecoder().decode(Settings.self, from: data) else { continue }
            if let path = directory(config.home ?? (config.version == 1 ? config.activeHome : nil)) { return path }
        }
        return directory(environment["DSH_DESKTOP_NEXT_HOME"]) ?? home.appendingPathComponent(".dsh")
    }

    private func children(_ folder: URL, directories: Bool) throws -> [URL] {
        guard try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { return [] }
        let type: URLResourceKey = directories ? .isDirectoryKey : .isRegularFileKey
        let keys: Set<URLResourceKey> = [type, .isSymbolicLinkKey]
        let entries = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                                   options: [.skipsHiddenFiles])
        return try entries.filter { entry in
            try Task.checkCancellation()
            let values = try entry.resourceValues(forKeys: keys)
            return values.isSymbolicLink != true && (directories ? values.isDirectory : values.isRegularFile) == true
        }
    }

    // A format upgrade leaves the previous file in the same session directory.
    func deepSeekFiles(in root: URL) throws -> [URL] {
        var result = [URL]()
        let pattern = try Regex(#"session(?:\.v([0-9]+))?\.jsonl(?:\.zstd)?"#)
        for project in try children(root, directories: true) {
            for session in try children(project, directories: true) {
                var best: (version: Int, modified: Date, url: URL)?
                for url in try children(session, directories: false) {
                    guard let match = url.lastPathComponent.wholeMatch(of: pattern),
                          let version = Int(match.output[1].substring ?? "0") else { continue }
                    let date = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                    let modified = date ?? .distantPast
                    if let best, (best.version, best.modified, best.url.lastPathComponent) >=
                        (version, modified, url.lastPathComponent) { continue }
                    best = (version, modified, url)
                }
                if let best { result.append(best.url) }
            }
        }
        return result
    }

    // Look only in the two known stores, never in workspaces, backups or log chunks.
    func antigravityFiles(in store: URL, detectOnly: Bool = false) throws -> [URL] {
        let manager = FileManager.default
        let conversations = store.appendingPathComponent("conversations")
        let brain = store.appendingPathComponent("brain")
        var files: [String: URL] = [:]
        if manager.fileExists(atPath: conversations.path) {
            for db in try children(conversations, directories: false) where db.pathExtension == "db" {
                if detectOnly { return [db] }
                files[db.deletingPathExtension().lastPathComponent] = db
            }
        }
        if manager.fileExists(atPath: brain.path) {
            for folder in try children(brain, directories: true) where files[folder.lastPathComponent] == nil {
                if let log = Self.antigravityLog(in: folder) {
                    if detectOnly { return [log] }
                    files[folder.lastPathComponent] = log
                }
            }
        }
        return Array(files.values)
    }

    static func cliTranscript(for database: URL) -> URL? {
        let store = database.deletingLastPathComponent().deletingLastPathComponent()
        guard ["antigravity-cli", "antigravity-acp"].contains(store.lastPathComponent) else { return nil }
        let id = database.deletingPathExtension().lastPathComponent
        return antigravityLog(in: store.appendingPathComponent("brain/" + id))
    }

    private static func antigravityLog(in folder: URL) -> URL? {
        let generated = folder.appendingPathComponent(".system_generated")
        let logs = generated.appendingPathComponent("logs")
        for directory in [folder, generated, logs] {
            guard let values = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  values.isDirectory == true, values.isSymbolicLink != true else { return nil }
        }
        for name in ["transcript_full.jsonl", "transcript.jsonl"] {
            let file = logs.appendingPathComponent(name)
            if let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
               values.isRegularFile == true, values.isSymbolicLink != true { return file }
        }
        return nil
    }
}
