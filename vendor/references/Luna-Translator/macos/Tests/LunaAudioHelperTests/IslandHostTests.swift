import AppKit
import LunaAudioCore
@testable import LunaAudioHelper
import XCTest

/// IPC → main-thread island wiring (no screenshots; see `island-demo` for visuals).
@MainActor
final class IslandHostTests: XCTestCase {
    private func drainMain() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    }

    func testUpdatesAreCoalescedToTheNewestSnapshotAndActionsReachTheSession() throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "no display")
        let host = IslandHost()
        var actions: [IslandAction] = []
        host.onAction = { actions.append($0) }

        host.configure(IslandConfig(visible: false, clickThrough: true, fontScale: 1.5, display: .source))
        for i in 0 ..< 20 {
            host.update(CaptionSnapshot(sessionId: "s", status: .recording, elapsedMs: i * 100, display: .source,
                                        rows: [CaptionRow(id: "r\(i)", source: "text \(i)", translation: "", sourceDone: false, translationDone: false)]))
        }
        drainMain()
        let controller = host.ensureController()
        XCTAssertFalse(controller.isVisible)
        XCTAssertEqual(controller.model.snapshot.elapsedMs, 1900, "the newest snapshot wins")
        XCTAssertEqual(controller.model.fontScale, 1.5)
        XCTAssertTrue(controller.model.clickThrough)
        XCTAssertEqual(controller.model.stripLines.map(\.text), ["text 19"])

        controller.model.send(.setDisplay(.translation))
        controller.model.send(.toggleTts)
        controller.model.tapStop() // first tap only arms the confirmation
        controller.model.tapStop()
        XCTAssertEqual(actions, [.setDisplay(.translation), .toggleTts, .stop])
        XCTAssertEqual(controller.model.display, .translation, "local choice applies immediately")

        // A snapshot that still carries the old display does not flip the user's choice back right away.
        host.update(CaptionSnapshot(display: .source))
        drainMain()
        XCTAssertEqual(controller.model.display, .translation)
    }

    func testClickThroughBlocksUserOpen() throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "no display")
        let host = IslandHost()
        let controller = host.ensureController()
        controller.apply(IslandConfig(visible: false, clickThrough: true))
        controller.model.open(reason: .click)
        XCTAssertFalse(controller.model.isOpen)
        controller.apply(IslandConfig(visible: false, clickThrough: false))
        controller.model.open(reason: .click)
        XCTAssertTrue(controller.model.isOpen)
        controller.apply(IslandConfig(visible: false, clickThrough: true))
        XCTAssertFalse(controller.model.isOpen, "switching to click-through closes the panel")
    }
}
