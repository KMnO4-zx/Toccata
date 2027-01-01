#if TOCCATA_DEMO
import Foundation

/// Fictional calls shared by the AI dashboard and the exported keyboard report.
enum DemoAIActivity {
    static func summaries(now: Date) -> [AIHarness: AISourceSummary] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        var summaries: [AIHarness: AISourceSummary] = [:]
        var seed: UInt64 = 0x746f6363617461
        func next(_ limit: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 32) % UInt64(limit))
        }

        // Use the keyboard fixture's working hours, with quieter weekends.
        for offset in -6...0 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let weekend = calendar.isDateInWeekend(day)
            let sessions: [(AIHarness, String, Range<Int>)] = [
                (.codex, "gpt-5.2-codex", weekend ? 40..<44 : 36..<45),
                (.kimiCode, "kimi-k2", weekend ? 44..<47 : 45..<50),
                (.claude, "claude-sonnet-4-5", weekend ? 60..<64 : 54..<64),
                (.codex, "gpt-5.2", weekend ? 64..<67 : 64..<71),
                (.deepSeek, "deepseek-flash", weekend ? 47..<49 : 50..<54),
                (.antigravity, "gemini-3-pro", weekend ? 67..<69 : 70..<75)
            ]
            for (tool, model, quarters) in sessions {
                let intensity = 3 + next(11)
                for slot in quarters where next(10) != 0 {
                    let time = day.addingTimeInterval(Double(slot * 900))
                    guard time <= now else { break }
                    let calls = 1 + next(intensity * 2)
                    let usage = AIUsage(calls: calls, input: calls * (500 + next(2_000)),
                        output: calls * (200 + next(900)), cacheRead: calls * (8_000 + next(50_000)),
                        cacheWrite: tool == .claude ? calls * (500 + next(3_000)) : 0)
                    let stamp = ActivityCalculator.milliseconds(time)
                    summaries[tool, default: AISourceSummary(updated: now)].fiveMinuteBuckets[stamp] = [.named(model): usage]
                }
            }
        }
        return summaries
    }
}
#endif
