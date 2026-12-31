import AppKit
import SwiftUI
import XCTest
@testable import toccata_studio

@MainActor
final class MenuActivityPagesTests: XCTestCase {
    func testTabChangesReuseAppListAndReturnToTop() async throws {
        _ = NSApplication.shared
        let data = MenuActivitySnapshot(
            period: .today, date: Date(), activity: ActivitySnapshot(),
            apps: (0..<20).map { AppRank(app: "test.app.\($0)", usageMs: 5_000, keyCount: 1) }
        )
        let opening = UUID()
        let host = NSHostingView(rootView: MenuActivityPages(data: data, tab: .apps, opening: opening))
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 312, height: 380),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        defer {
            panel.contentView = nil
            panel.close()
        }

        try await settle(host)
        let scroll = try XCTUnwrap(appList(in: host))
        let top = scroll.contentView.bounds.minY
        scroll.contentView.scroll(to: CGPoint(x: 0, y: top + 120))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await settle(host)
        XCTAssertGreaterThan(scroll.contentView.bounds.minY, top)

        for tab in [MenuActivityTab.keyboard, .apps, .keyboard, .apps] {
            host.rootView = MenuActivityPages(data: data, tab: tab, opening: opening)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(nanoseconds: 20_000_000)
            XCTAssertTrue(appList(in: host) === scroll)
        }
        try await settle(host)
        XCTAssertTrue(appList(in: host) === scroll)
        XCTAssertEqual(scroll.contentView.bounds.minY, top, accuracy: 1)
    }

    private func appList(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let scroll = appList(in: child) { return scroll }
        }
        return nil
    }

    private func settle(_ host: NSView) async throws {
        for _ in 0..<12 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}
