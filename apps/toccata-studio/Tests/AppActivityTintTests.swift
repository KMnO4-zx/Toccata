import SwiftUI
import XCTest
@testable import toccata_studio

@MainActor
final class AppActivityTintTests: XCTestCase {
    func testHarnessAppsMatchTheirTokenShareColors() async {
        for scheme in [ColorScheme.light, .dark] {
            XCTAssertEqual(AppActivityTint.color(for: "com.deepseek.dsh", identity: nil, scheme: scheme),
                           AIHarness.deepSeek.activityTint(in: scheme))
            XCTAssertEqual(AppActivityTint.color(for: "com.google.antigravity", identity: nil, scheme: scheme),
                           AIHarness.antigravity.activityTint(in: scheme))
        }
    }

    func testSharedBundleIdentifierUsesProductName() async {
        let chat = ApplicationIdentityCache.Identity(name: "ChatGPT", icon: nil)
        let codex = ApplicationIdentityCache.Identity(name: "Codex", icon: nil)
        for scheme in [ColorScheme.light, .dark] {
            let tint = AppActivityTint.color(for: "com.openai.codex", identity: chat, scheme: scheme)
            XCTAssertEqual(tint, AppActivityTint.color(for: "com.openai.chat", identity: chat, scheme: scheme))
            XCTAssertNotEqual(tint, AppActivityTint.color(for: "com.openai.codex", identity: codex, scheme: scheme))
        }
    }

    func testFallbackDoesNotChangeWhenAnAppIsResolved() async {
        let name = ApplicationIdentityCache.Identity(name: "Example", icon: nil)
        let initial = AppActivityTint.color(for: "test.Example", identity: nil, scheme: .light)
        XCTAssertEqual(initial, AppActivityTint.color(for: "test.example", identity: name, scheme: .light))
    }
}
