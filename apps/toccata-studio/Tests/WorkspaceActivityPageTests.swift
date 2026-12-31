import AppKit
import SwiftUI
import XCTest
@testable import toccata_studio

@MainActor
final class WorkspaceActivityPageTests: XCTestCase {
    func testFirstVisitMountsOnceAndOnlyActivePageAllowsInteraction() async throws {
        _ = NSApplication.shared
        let probe = PageProbe()
        let host = NSHostingView(rootView: PageFixture(active: false, probe: probe))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 240, height: 160),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }

        func waitForUpdate(_ ready: () -> Bool, line: UInt = #line) async throws {
            let deadline = ContinuousClock.now + .seconds(1)
            while !ready(), ContinuousClock.now < deadline {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            XCTAssertTrue(ready(), line: line)
        }

        try await waitForUpdate({ probe.hostAppeared })
        XCTAssertEqual(probe.appearances, 0)
        for active in [true, false, true, false, true] {
            host.rootView = PageFixture(active: active, probe: probe)
            try await waitForUpdate({ probe.pageActive == active })
            XCTAssertEqual(probe.appearances, 1)
            XCTAssertEqual(probe.disappearances, 0)
        }

        host.rootView = PageFixture(active: nil, probe: probe)
        try await waitForUpdate({ probe.disappearances == 1 })
    }
}

private final class PageProbe {
    var hostAppeared = false
    var pageActive: Bool?
    var appearances = 0
    var disappearances = 0
}

private struct PageFixture: View {
    let active: Bool?
    let probe: PageProbe

    var body: some View {
        ZStack {
            Color.clear
            if let active {
                WorkspaceActivityPage(isActive: active) {
                    PageContent(probe: probe)
                }
            }
        }
        .onAppear { probe.hostAppeared = true }
    }
}

private struct PageContent: View {
    @Environment(\.workspacePageActive) private var pageActive
    let probe: PageProbe

    var body: some View {
        Color.blue
            .onAppear {
                probe.appearances += 1
                probe.pageActive = pageActive
            }
            .onValueChange(of: pageActive) { probe.pageActive = pageActive }
            .onDisappear { probe.disappearances += 1 }
    }
}
