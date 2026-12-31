import Foundation

/// A Codex rollout may describe one request twice. Newer writers give each
/// response an ID, while older event_msg checkpoints describe the same usage
/// without one. The thread and checkpoint totals can diverge after compaction.
struct AICodexReader {
    // Model metadata is optional. An unexpected JSON shape must not drop the usage row.
    private struct ModelName: Decodable {
        let value: String?

        init(from decoder: Decoder) throws {
            let field = try decoder.singleValueContainer()
            value = AIUsageRecord.normalizedModel(try? field.decode(String.self))
        }
    }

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

        func record(id: String, at time: Int64, model: String?) -> AIUsageRecord {
            // Codex includes cache in input and reasoning in output.
            AIUsageRecord(id: id, timeMs: time, input: inputTokens - read - write,
                          output: outputTokens, cacheRead: read, cacheWrite: write, model: model)
        }
    }

    private struct Response: Decodable {
        let responseId: String?
        let usage: Tokens?
        let model: ModelName?
        let modelSlug: ModelName?
    }

    private struct Checkpoint: Decodable {
        let totalTokenUsage: Tokens?
        let lastTokenUsage: Tokens?
        let model: ModelName?
        let modelSlug: ModelName?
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
            let model: ModelName?
            let modelSlug: ModelName?
            let toModel: ModelName?
        }

        let timestamp: String
        let type: String
        let payload: Payload
    }

    // Discard tool output, messages and other bulky lines before JSON decoding.
    private static let markers = ["token_usage_record", "token_count", "compacted", "session_meta",
                                  "turn_context", "model_reroute"]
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
    private var currentModel: String?
    private var calls: [AIUsageRecord] = []
    private var indices: [String: Int] = [:]
    private var checkpoints: Set<String> = []
    private var previous: Tokens?
    private var restored: Tokens?
    private static let pairingWindowMs: Int64 = 2_000
    private var pending: [String: (time: Int64, tokens: Tokens, hasModel: Bool)] = [:]
    private var provisional: (index: Int, tokens: Tokens)?

    private mutating func accept(_ event: Event, at time: Int64) {
        let p = event.payload
        let model = p.model?.value ?? p.modelSlug?.value
        switch event.type {
        case "session_meta":
            if let id = p.id { session = id }
            if p.forkedFromId != nil { forkTime = time }
            currentModel = model
        case "turn_context":
            // A model-less turn must not inherit another turn's model.
            if time >= (forkTime ?? 0) { currentModel = model }
        case "event_msg" where p.type == "model_reroute":
            if time >= (forkTime ?? 0) { currentModel = p.toModel?.value }
        case "token_usage_record":
            guard let id = p.responseId, let tokens = p.usage else { return }
            restored = nil
            response(id, tokens, at: time, model: model)
        case "compacted":
            guard let latest = p.latestTokenUsageRecord, let id = latest.responseId,
                  let tokens = latest.usage else { return }
            if id == p.compactionResponseId {
                // This is the compaction call itself, also emitted as its own
                // token_usage_record by some versions. It has no legacy delta.
                let actual = latest.model?.value ?? latest.modelSlug?.value ?? model
                response(id, tokens, at: time, model: actual)
                pending[id] = nil
            } else {
                // The latest response inside a restored snapshot belongs to
                // the previous history, not to the new file's first turn.
                restored = tokens
            }
        case "event_msg" where p.type == "token_count":
            if let info = p.info {
                checkpoint(info, at: time, model: info.model?.value ?? info.modelSlug?.value ?? model)
            }
        default:
            break
        }
    }

    private mutating func response(_ id: String, _ tokens: Tokens, at time: Int64, model: String?) {
        guard !id.isEmpty, time >= (forkTime ?? 0), tokens.valid, tokens.nonzero else { return }
        let key = "response:" + id
        if let index = indices[key] {
            // Replays can arrive after the next turn's context has been written.
            let old = calls[index]
            calls[index] = tokens.record(id: key, at: old.timeMs, model: model ?? old.model)
            pending[id]?.tokens = tokens
            if model != nil { pending[id]?.hasModel = true }
            return
        }
        if let prior = provisional, prior.tokens.matches(tokens),
           abs(calls[prior.index].timeMs - time) <= Self.pairingWindowMs {
            // Older checkpoint arrived first. Upgrade its identity in place.
            indices[key] = prior.index
            calls[prior.index] = tokens.record(id: key, at: time, model: model ?? calls[prior.index].model)
            provisional = nil
            return
        }
        indices[key] = calls.count
        calls.append(tokens.record(id: key, at: time, model: model ?? currentModel))
        // Response-only rollouts should not accumulate unpaired calls indefinitely.
        pending = pending.filter { $0.value.time >= time - Self.pairingWindowMs }
        pending[id] = (time, tokens, model != nil)
        provisional = nil
    }

    private mutating func checkpoint(_ info: Checkpoint, at time: Int64, model: String?) {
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
            if let model, !match.value.hasModel, let index = indices["response:" + match.key] {
                let row = calls[index]
                calls[index] = match.value.tokens.record(id: row.id, at: row.timeMs, model: model)
            }
            pending[match.key] = nil
            return
        }
        provisional = (calls.count, tokens)
        calls.append(tokens.record(id: key, at: time, model: model ?? currentModel))
    }
}
