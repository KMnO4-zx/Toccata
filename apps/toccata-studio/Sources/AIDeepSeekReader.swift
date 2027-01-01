import Foundation

/// DeepSeek Harness writes one session per JSONL stream. Decode only the
/// accounting fields and model IDs, never the assistant content or tool arguments.
enum AIDeepSeekReader {
    private struct Event: Decodable {
        let type: String
        let id: String?
        let time: Int64?
        let version, seedLength, seq: Int?
        let isSeeded: Bool?
        let data: Payload?
    }

    private struct Model: Decodable {
        let name: String?

        init(from decoder: Decoder) {
            // Unexpected provider metadata must not discard valid counters.
            name = AIUsageRecord.normalizedModel(try? decoder.singleValueContainer().decode(String.self))
        }
    }

    private struct Payload: Decodable {
        let turn, step: Int?
        let inherited: Bool?
        let model: Model?
        let message: Message?
        let usage: Usage?
        let chunk: Chunk?

        struct Message: Decodable {
            let id: String?
            let source: Source?

            struct Source: Decodable {
                let model: String?

                private enum Key: CodingKey { case model, replayState, response, responseModel }

                init(from decoder: Decoder) throws {
                    let source = try decoder.container(keyedBy: Key.self)
                    let replay = try? source.nestedContainer(keyedBy: Key.self, forKey: .replayState)
                    let reply = try? replay?.nestedContainer(keyedBy: Key.self, forKey: .response)
                    // A provider can serve a different model than the requested alias.
                    let served = try? reply?.decode(Model.self, forKey: .responseModel).name
                    let reported = try? reply?.decode(Model.self, forKey: .model).name
                    let requested = try? source.decode(Model.self, forKey: .model).name
                    model = served ?? reported ?? requested
                }
            }
        }

        struct Chunk: Decodable {
            let type: String
            let usage: Usage?
        }
    }

    private struct Usage: Decodable {
        // Harness already separates cache traffic and includes reasoning in output.
        let inputTokens, outputTokens: UInt32
        let cacheReadTokens, cacheWriteTokens: UInt32?
    }

    static func read(_ url: URL) throws -> [AIUsageRecord] {
        let decoder = JSONDecoder()
        var sessionID: String?
        var seedLength = 0
        var isSeeded = false
        var model: String?
        var positions = [String: Int]()
        var calls = [AIUsageRecord]()
        try AIJSONL.forEachLine(in: url) { line in
            guard let event = try? decoder.decode(Event.self, from: line) else { return }
            if event.type == "session" {
                sessionID = event.id
                let legacy = (event.version ?? 0) < 2
                seedLength = legacy ? event.seedLength ?? 0 : 0
                isSeeded = !legacy && event.isSeeded == true
                model = nil
                return
            }
            guard let data = event.data else { return }
            let usage: Usage?
            switch event.type {
            case "session/end-seed" where isSeeded && data.inherited == true:
                // A fork starts with its parent's history. Only its own new
                // calls belong here, even when inherited rows lack message IDs.
                calls.removeAll()
                positions.removeAll()
                return
            case "model/selection", "request/context":
                model = data.model?.name
                return
            case "assistant/chunk" where data.chunk?.type == "usage":
                usage = data.chunk?.usage
            case "assistant/message":
                usage = data.usage
            default:
                return
            }
            guard let usage, let time = event.time, time > 0 else { return }
            if let seq = event.seq, seq < seedLength { return }

            // A chunk survives an interrupted generation. A later sample for the
            // same step replaces it. Message IDs also survive session forks.
            let key: String
            if let turn = data.turn, let step = data.step, turn >= 0, step >= 0 {
                key = "\(sessionID ?? ""):\(turn):\(step)"
            } else if event.type == "assistant/message" {
                key = "reply:\(data.message?.id ?? event.id ?? String(time))"
            } else { return }
            let id: String
            if let message = data.message?.id, !message.isEmpty {
                id = "message:\(message)"
            } else {
                id = sessionID == nil ? "sample:\(time):\(key)" : "step:\(key)"
            }
            let record = AIUsageRecord(id: id, timeMs: time,
                input: Int(usage.inputTokens), output: Int(usage.outputTokens),
                cacheRead: Int(usage.cacheReadTokens ?? 0), cacheWrite: Int(usage.cacheWriteTokens ?? 0),
                model: data.message?.source?.model ?? model)
            if let index = positions[key] {
                calls[index] = record
            } else {
                positions[key] = calls.count
                calls.append(record)
            }
        }
        return calls.filter { $0.input + $0.output + $0.cacheRead + $0.cacheWrite > 0 }
    }
}
