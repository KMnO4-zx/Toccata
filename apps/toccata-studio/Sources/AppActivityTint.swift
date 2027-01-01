import SwiftUI

enum AppActivityTint {
    @MainActor
    static func color(for bundleID: String, identity: ApplicationIdentityCache.Identity?, scheme: ColorScheme) -> Color {
        let id = bundleID.lowercased()
        switch id {
        case "com.tencent.xinwechat", "com.tencent.wechat":
            return Color(red: 0.03, green: 0.76, blue: 0.38)
        case "com.openai.codex" where identity?.name == "Codex":
            return AIHarness.codex.activityTint(in: scheme)
        case "com.openai.chat", "com.openai.chatgpt", "com.openai.codex":
            // The ChatGPT desktop app can also use the Codex bundle ID.
            return Color(white: scheme == .dark ? 0.92 : 0.15)
        case "com.microsoft.vscode", "com.microsoft.vscodeinsiders":
            return Color(red: 0.02, green: 0.48, blue: 0.84)
        case "com.electron.lark", "com.electron.feishu":
            return Color(red: 0.04, green: 0.73, blue: 0.82)
        case "com.google.chrome":
            return Color(red: 0.97, green: 0.64, blue: 0.08)
        case "com.toccata.studio", "com.toccata.studio.test":
            return .indigo
        case "com.anthropic.claudefordesktop":
            return AIHarness.claude.activityTint(in: scheme)
        case "com.kimi.code.desktop":
            return AIHarness.kimiCode.activityTint(in: scheme)
        case "dev.zcode.app":
            return AIHarness.zCode.activityTint(in: scheme)
        case "com.deepseek.dsh":
            return AIHarness.deepSeek.activityTint(in: scheme)
        case "com.google.antigravity":
            return AIHarness.antigravity.activityTint(in: scheme)
        default:
            // Swift's hashValue changes on relaunch. Keep an app's hue independent
            // of ranking, localized display name and whether its icon is available.
            let hash = id.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
            return Color(hue: Double(hash % 360) / 360, saturation: 0.68,
                         brightness: scheme == .dark ? 0.94 : 0.76)
        }
    }
}
