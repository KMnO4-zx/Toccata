import Foundation

/// Kimi Code keeps one wire per agent. The original Python CLI instead embedded
/// subagent status updates in the main wire. Neither needs the context transcript.
enum AIKimiReader {
    // Only use metadata attached to this call. A subagent or prediction may
    // use a different model from the surrounding conversation.
    private struct Model: Decodable {
        let name: String?

        private enum Key: String, CodingKey { case model, modelId, id, modelName, name }

        init(from decoder: Decoder) throws {
            if let text = try? decoder.singleValueContainer().decode(String.self) {
                name = text
            } else if let fields = try? decoder.container(keyedBy: Key.self) {
                name = [Key.model, .modelId, .id, .modelName, .name].lazy
                    .compactMap { try? fields.decode(String.self, forKey: $0) }.first
            } else {
                name = nil
            }
        }
    }

    private struct Usage: Decodable {
        let inputOther: Int
        let output: Int
        let inputCacheRead: Int?
        let inputCacheCreation: Int?
        let model, modelId, modelName: Model?

        func record(time: Int64, messageID: String? = nil, agent: String?, eventModel: String?) -> AIUsageRecord? {
            let read = inputCacheRead ?? 0
            let write = inputCacheCreation ?? 0
            let values = [inputOther, output, read, write]
            guard time > 0, values.allSatisfy({ $0 >= 0 }), values.contains(where: { $0 > 0 }) else { return nil }
            // New wires have no response ID. Keep the identity independent of the
            // containing session path so forks and copied wires count only once.
            let id: String
            if let messageID, !messageID.isEmpty {
                id = "message:" + messageID
            } else {
                id = "wire:\(time):\(agent ?? "main"):\(inputOther):\(output):\(read):\(write)"
            }
            return AIUsageRecord(id: id, timeMs: time, input: inputOther, output: output,
                                 cacheRead: read, cacheWrite: write,
                                 model: eventModel ?? model?.name ?? modelId?.name ?? modelName?.name)
        }
    }

    private struct Current: Decodable {
        let type: String
        let time: Int64
        let agentId: String?
        let model, modelId, modelName: Model?
        let usage: Usage
    }

    private struct Legacy: Decodable {
        let timestamp: Double
        let message: Envelope

        struct Envelope: Decodable {
            let type: String
            let payload: Payload
        }

        final class Payload: Decodable {
            let messageId: String?
            let model, modelId, modelName: Model?
            let tokenUsage: Usage?
            let taskToolCallId: String?
            let event: Envelope?
        }

        var record: AIUsageRecord? {
            guard let ms = Int64(exactly: (timestamp * 1000).rounded()) else { return nil }
            var event = message
            var agent: String?
            while event.type == "SubagentEvent", let child = event.payload.event {
                agent = event.payload.taskToolCallId
                event = child
            }
            guard event.type == "StatusUpdate" else { return nil }
            let payload = event.payload
            return payload.tokenUsage?.record(time: ms, messageID: payload.messageId, agent: agent,
                                              eventModel: payload.model?.name ?? payload.modelId?.name ?? payload.modelName?.name)
        }
    }

    private static let current = Data(#""usage.record""#.utf8)
    private static let legacy = Data(#""StatusUpdate""#.utf8)

    static func read(_ url: URL) throws -> [AIUsageRecord] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var seen = Set<String>()
        var calls = [AIUsageRecord]()
        try AIJSONL.forEachLine(in: url) { line in
            // step.end, subagent.completed and migrated token_counting.measured
            // repeat usage or describe context size. Only usage.record is additive.
            let header = line.prefix(1024)
            let record: AIUsageRecord?
            if header.range(of: current) != nil {
                guard let event = try? decoder.decode(Current.self, from: line),
                      event.type == "usage.record" else { return }
                record = event.usage.record(time: event.time, agent: event.agentId,
                                            eventModel: event.model?.name ?? event.modelId?.name ?? event.modelName?.name)
            } else if header.range(of: legacy) != nil {
                record = try? decoder.decode(Legacy.self, from: line).record
            } else { return }
            if let record, seen.insert(record.id).inserted { calls.append(record) }
        }
        return calls
    }
}
