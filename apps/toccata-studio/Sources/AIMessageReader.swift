import Foundation

/// Native assistant logs. Only decode accounting fields, leaving the text and
/// tool results in the log, even for a large multi-block response.
enum AIMessageReader {
    static func claude(_ url: URL) throws -> [AIUsageRecord] {
        try read(url) { (entry: Entry) in
            guard entry.type == "assistant", entry.isApiErrorMessage != true,
                  let message = entry.message, message.model?.value != "<synthetic>",
                  message.role == nil || message.role == "assistant",
                  let usage = message.usage else { return nil }

            // A subagent writes its own calls. A copied parent block retains
            // its message ID, so neither the file nor the session is its key.
            return Call(request: nonempty(entry.requestId),
                        block: nonempty(message.id) ?? nonempty(entry.uuid),
                        model: AIUsageRecord.normalizedModel(message.model?.value),
                        counts: Counts(input: Int(usage.input_tokens ?? 0),
                                       output: Int(usage.output_tokens ?? 0),
                                       read: Int(usage.cache_read_input_tokens ?? 0),
                                       write: usage.cacheWrites))
        }
    }

    private static func nonempty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    private struct ClaudeUsage: Decodable {
        let input_tokens, output_tokens, cache_read_input_tokens, cache_creation_input_tokens: UInt32?
        let cache_creation: Creation?

        struct Creation: Decodable {
            let ephemeral_5m_input_tokens, ephemeral_1h_input_tokens: UInt32?
        }

        var cacheWrites: Int {
            if let cache_creation_input_tokens { return Int(cache_creation_input_tokens) }
            return Int(cache_creation?.ephemeral_5m_input_tokens ?? 0)
                + Int(cache_creation?.ephemeral_1h_input_tokens ?? 0)
        }
    }

    private struct Stamp: Decodable {
        let ms: Int64?

        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let text = try? value.decode(String.self) {
                ms = AIJSONL.timestamp(text)
            } else {
                ms = AIJSONL.timestamp(try? value.decode(Int64.self))
            }
        }
    }

    private struct Entry: Decodable {
        let type: String
        let requestId, uuid: String?
        let isApiErrorMessage: Bool?
        let timestamp: Stamp?
        let message: Message?

        struct Message: Decodable {
            let role, id: String?
            let model: ModelField?
            let timestamp: Stamp?
            let usage: ClaudeUsage?

            // Keep usage even when a client writes structured metadata here.
            struct ModelField: Decodable {
                let value: String?
                init(from decoder: Decoder) throws {
                    value = try? decoder.singleValueContainer().decode(String.self)
                }
            }
        }
    }

    private struct Counts: Hashable {
        let input, output, read, write: Int
    }

    private struct Call {
        let request, block, model: String?
        let counts: Counts
    }

    private struct Response {
        var request: String?
        var model: String?
        let fallback: String
        var time: Int64
        var counts: Counts
        var prior: Set<Counts> = []

        mutating func update(_ call: Call, at timestamp: Int64) {
            if request == nil { request = call.request }
            // A repeated block can supply the model without changing its usage.
            if model == nil { model = call.model }
            // Replays must not move a call into a different day or replace
            // the final usage with an earlier partial snapshot.
            guard timestamp >= time, counts != call.counts, !prior.contains(call.counts) else { return }
            prior.insert(counts)
            counts = call.counts
            if let updated = call.model { model = updated }
            time = timestamp
        }

        var record: AIUsageRecord {
            let id = request.map { "request:" + $0 } ?? fallback
            return AIUsageRecord(id: id, timeMs: time, input: counts.input, output: counts.output,
                                 cacheRead: counts.read, cacheWrite: counts.write, model: model)
        }
    }

    private static let marker = Data(#""usage""#.utf8)

    private static func read(_ url: URL, extract: (Entry) -> Call?) throws -> [AIUsageRecord] {
        let decoder = JSONDecoder()
        var responses: [Response] = []
        var requests: [String: Int] = [:], blocks: [String: Int] = [:]
        var lineNumber = 0
        try AIJSONL.forEachLine(in: url) { line in
            lineNumber += 1
            guard line.range(of: marker) != nil,
                  let entry = try? decoder.decode(Entry.self, from: line),
                  let call = extract(entry),
                  let time = entry.timestamp?.ms ?? entry.message?.timestamp?.ms else { return }
            let counts = call.counts
            guard counts.input + counts.output + counts.read + counts.write > 0 else { return }

            // A request ID may only appear partway through a stream. Bind it
            // to that block, but keep two explicit, different requests apart.
            let requestIndex = call.request.flatMap { requests[$0] }
            let blockIndex = call.block.flatMap { blocks[$0] }.flatMap { i -> Int? in
                call.request == nil || responses[i].request == nil ? i : nil
            }
            let index = requestIndex ?? blockIndex ?? responses.count
            if let request = call.request { requests[request] = index }
            if let block = call.block { blocks[block] = index }
            if index < responses.count {
                responses[index].update(call, at: time)
            } else {
                let fallback = call.block.map { "block:\($0)" }
                    ?? "line:\(url.lastPathComponent):\(lineNumber):\(time)"
                responses.append(Response(request: call.request, model: call.model, fallback: fallback,
                                          time: time, counts: counts))
            }
        }
        return responses.map(\.record)
    }
}
