import Foundation

enum AIHarness: String, CaseIterable, Identifiable, Sendable {
    case claude, codex, openCode, kimiCode, zCode, deepSeek, antigravity
    var id: String { rawValue }

    var title: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .openCode: return "OpenCode"
        case .kimiCode: return "Kimi Code"
        case .zCode: return "ZCode"
        case .deepSeek: return "DeepSeek Harness"
        case .antigravity: return "Antigravity"
        }
    }
}

enum AIModel: Hashable, Comparable, Sendable {
    case named(String)
    case unknown
}

/// The shared unit is a model call. Input excludes reads and writes, output includes reasoning.
/// Readers return a transient identity. The index hashes it before writing anything to disk.
struct AIUsageRecord: Codable, Equatable, Sendable {
    let id: String
    let timeMs: Int64
    let input: Int
    let output: Int
    let cacheRead: Int
    let cacheWrite: Int
    let model: String?

    init(id: String, timeMs: Int64, input: Int, output: Int, cacheRead: Int = 0, cacheWrite: Int = 0,
         model: String? = nil) {
        self.id = id
        self.timeMs = timeMs
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
        self.model = Self.normalizedModel(model)
    }

    // Model fields come from third-party logs. Keep short identifiers, never URLs,
    // paths or free-form payloads. Invalid metadata must not discard the usage.
    private static let modelCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " ._:+/@-()[]"))
    static func normalizedModel(_ value: String?) -> String? {
        guard let name = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty, name.utf8.count <= 160, !name.hasPrefix("/"),
              !name.contains("://"), !name.contains(".."), !name.lowercased().hasPrefix("sk-"),
              name.rangeOfCharacter(from: modelCharacters.inverted) == nil,
              !["unknown", "null", "undefined", "n/a"].contains(name.lowercased()) else { return nil }
        return name
    }
}

struct AIUsage: Equatable, Sendable {
    var calls = 0
    var input = 0
    var output = 0
    var cacheRead = 0
    var cacheWrite = 0

    /// Input excludes cache reads and writes. Output already includes reasoning.
    var totalTokens: Int { input + output + cacheRead + cacheWrite }

    static func += (lhs: inout AIUsage, rhs: AIUsage) {
        lhs.calls += rhs.calls
        lhs.input += rhs.input
        lhs.output += rhs.output
        lhs.cacheRead += rhs.cacheRead
        lhs.cacheWrite += rhs.cacheWrite
    }

    static func + (lhs: AIUsage, rhs: AIUsage) -> AIUsage {
        var sum = lhs
        sum += rhs
        return sum
    }
}

enum AIJSONL {
    /// Bound memory independently of transcript length. A writer may be in the middle
    /// of its final line. The next size change will revisit that line.
    static func forEachLine(in url: URL, _ body: (Data) throws -> Void) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let maximumLine = 32 * 1024 * 1024
        var partial = Data()
        var skipping = false
        func consume(_ buffer: UnsafeRawBufferPointer) throws {
            guard let base = buffer.baseAddress else { return }
            var offset = 0
            while offset < buffer.count {
                let head = base.advanced(by: offset)
                let lf = memchr(head, 10, buffer.count - offset)
                let count = lf.map { head.distance(to: $0) } ?? buffer.count - offset
                if !skipping, partial.count + count <= maximumLine {
                    if partial.isEmpty, lf != nil {
                        if count > 0 { try body(Data(bytes: head, count: count)) }
                    } else {
                        partial.append(head.assumingMemoryBound(to: UInt8.self), count: count)
                        if lf != nil { try body(partial) }
                    }
                } else {
                    skipping = true
                }
                if lf != nil {
                    if !partial.isEmpty { partial = Data() }
                    skipping = false
                }
                offset += count + 1
            }
        }
        if url.pathExtension == "zstd" {
            try AIZstdReader.forEachChunk(in: handle, consume)
        } else {
            while let chunk = try handle.read(upToCount: 512 * 1024), !chunk.isEmpty {
                try Task.checkCancellation()
                try chunk.withUnsafeBytes(consume)
            }
        }
        if !skipping, !partial.isEmpty { try body(partial) }
    }

    static func timestamp(_ value: Any?) -> Int64? {
        if let ms = (value as? NSNumber)?.int64Value { return ms > 0 ? ms : nil }
        guard let text = value as? String else { return nil }
        if let ms = Int64(text), ms > 0 { return ms }
        let style = Date.ISO8601FormatStyle(includingFractionalSeconds: text.contains("."))
        guard let date = try? style.parse(text) else { return nil }
        return Int64(exactly: (date.timeIntervalSince1970 * 1000).rounded())
    }
}
