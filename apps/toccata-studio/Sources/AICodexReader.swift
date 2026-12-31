import Foundation

/// A Codex rollout may describe one request twice. Newer writers give each
/// response an ID, while older event_msg checkpoints describe the same usage
/// without one. The thread and checkpoint totals can diverge after compaction.
struct AICodexReader {
    private struct Tokens: Decodable {
        let inputTokens: Int
        let outputTokens: Int
        let cachedInputTokens: Int?
        let cacheWriteInputTokens: Int?

        var read: Int { cachedInputTokens ?? 0 }
        var write: Int { cacheWriteInputTokens ?? 0 }
        var valid: Bool {
            inputTokens >= 0 && outputTokens >= 0 && read >= 0 && write >= 0 &&
                read <= inputTokens && write <= inputTokens - read
        }
        var nonzero: Bool { inputTokens > 0 || outputTokens > 0 }

        func matches(_ other: Tokens?) -> Bool {
            // Older counters omit some cache fields. They do not define a new call.
            inputTokens == other?.inputTokens && outputTokens == other?.outputTokens
        }

        func delta(from old: Tokens?) -> Tokens {
            guard let old, inputTokens >= old.inputTokens, outputTokens >= old.outputTokens else { return self }
            return Tokens(inputTokens: inputTokens - old.inputTokens, outputTokens: outputTokens - old.outputTokens,
                          cachedInputTokens: max(0, read - old.read), cacheWriteInputTokens: max(0, write - old.write))
        }

        func record(id: String, at time: Int64) -> AIUsageRecord {
            // Codex includes cache in input and reasoning in output.
            AIUsageRecord(id: id, timeMs: time, input: inputTokens - read - write,
                          output: outputTokens, cacheRead: read, cacheWrite: write)
        }
    }

    private struct Response: Decodable {
        let responseId: String?
        let usage: Tokens?
    }

    private struct Checkpoint: Decodable {
        let totalTokenUsage: Tokens?
        let lastTokenUsage: Tokens?
    }

    private struct Event: Decodable {
        struct Payload: Decodable {
            let type: String?
            let id: String?
            let forkedFromId: String?
            let responseId: String?
            let usage: Tokens?
            let info: Checkpoint?
            let compactionResponseId: String?
            let latestTokenUsageRecord: Response?
        }

        let timestamp: String
        let type: String
        let payload: Payload
    }

    // Discard tool output, messages and other bulky lines before JSON decoding.
    private static let markers = ["token_usage_record", "token_count", "compacted", "session_meta"]
        .map { Data("\"\($0)\"".utf8) }

    static func read(_ url: URL) throws -> [AIUsageRecord] {
        var reader = Self(session: url.lastPathComponent)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        try AIJSONL.forEachLine(in: url) { line in
            let header = line.prefix(1024)
            guard markers.contains(where: { header.range(of: $0) != nil }),
                  let event = try? decoder.decode(Event.self, from: line),
                  let time = AIJSONL.timestamp(event.timestamp) else { return }
            reader.accept(event, at: time)
        }
        return reader.calls
    }

    private var session: String
    private var forkTime: Int64?
    private var calls: [AIUsageRecord] = []
    private var indices: [String: Int] = [:]
    private var checkpoints: Set<String> = []
    private var previous: Tokens?
    private var restored: Tokens?
    private static let pairingWindowMs: Int64 = 2_000
    private var pending: [String: (time: Int64, tokens: Tokens)] = [:]
    private var provisional: (index: Int, tokens: Tokens)?

    private mutating func accept(_ event: Event, at time: Int64) {
        let p = event.payload
        switch event.type {
        case "session_meta":
            if let id = p.id { session = id }
            if p.forkedFromId != nil { forkTime = time }
        case "token_usage_record":
            guard let id = p.responseId, let tokens = p.usage else { return }
            restored = nil
            response(id, tokens, at: time)
        case "compacted":
            guard let latest = p.latestTokenUsageRecord, let id = latest.responseId,
                  let tokens = latest.usage else { return }
            if id == p.compactionResponseId {
                // This is the compaction call itself, also emitted as its own
                // token_usage_record by some versions. It has no legacy delta.
                response(id, tokens, at: time)
                pending[id] = nil
            } else {
                // The latest response inside a restored snapshot belongs to
                // the previous history, not to the new file's first turn.
                restored = tokens
            }
        case "event_msg" where p.type == "token_count":
            if let info = p.info { checkpoint(info, at: time) }
        default:
            break
        }
    }

    private mutating func response(_ id: String, _ tokens: Tokens, at time: Int64) {
        guard !id.isEmpty, time >= (forkTime ?? 0), tokens.valid, tokens.nonzero else { return }
        let key = "response:" + id
        if let index = indices[key] {
            calls[index] = tokens.record(id: key, at: calls[index].timeMs)
            pending[id]?.tokens = tokens
            return
        }
        if let prior = provisional, prior.tokens.matches(tokens),
           abs(calls[prior.index].timeMs - time) <= Self.pairingWindowMs {
            // Older checkpoint arrived first. Upgrade its identity in place.
            indices[key] = prior.index
            calls[prior.index] = tokens.record(id: key, at: time)
            provisional = nil
            return
        }
        indices[key] = calls.count
        calls.append(tokens.record(id: key, at: time))
        // Response-only rollouts should not accumulate unpaired calls indefinitely.
        pending = pending.filter { $0.value.time >= time - Self.pairingWindowMs }
        pending[id] = (time, tokens)
        provisional = nil
    }

    private mutating func checkpoint(_ info: Checkpoint, at time: Int64) {
        let total = info.totalTokenUsage
        guard total?.valid != false else { return }
        guard let boundary = total ?? info.lastTokenUsage else { return }
        let key = "count:\(session):\(time):\(boundary.inputTokens):\(boundary.outputTokens)"
        // A replayed paired checkpoint must not move the delta baseline back.
        guard checkpoints.insert(key).inserted else { return }
        // A fork can retain the parent's early checkpoints as its baseline.
        let old = previous
        if let total { previous = total }
        defer { restored = nil }
        guard time >= (forkTime ?? 0), total?.matches(old) != true,
              let tokens = info.lastTokenUsage ?? total?.delta(from: old),
              tokens.valid, tokens.nonzero, !tokens.matches(restored) else { return }
        // Equal token counts alone cannot identify an unrelated later request.
        let candidates = pending.lazy.filter {
            abs($0.value.time - time) <= Self.pairingWindowMs && $0.value.tokens.matches(tokens)
        }
        if let match = candidates.min(by: { abs($0.value.time - time) < abs($1.value.time - time) }) {
            pending[match.key] = nil
            return
        }
        provisional = (calls.count, tokens)
        calls.append(tokens.record(id: key, at: time))
    }
}
