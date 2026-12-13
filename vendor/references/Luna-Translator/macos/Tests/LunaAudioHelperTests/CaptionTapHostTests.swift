import AppKit
import LunaAudioCore
@testable import LunaAudioHelper
import XCTest

/// N10 on the helper side: a plain click on the bottom subtitles' text sends `subtitlesClicked` (a drag, the hover
/// bar, locked subtitles never do), and `island.config.mainWindowAway` turns a tap on the closed island into
/// `openMain` (D8 click-to-expand otherwise). Pointer, screens and clocks are injected.
@MainActor
final class CaptionTapHostTests: XCTestCase {
    private let screenA = SubtitleScreen(id: 101, frame: CGRect(x: 0, y: 0, width: 2560, height: 1080),
                                         visibleFrame: CGRect(x: 0, y: 70, width: 2560, height: 985))
    private var clock = Date(timeIntervalSince1970: 1_000_000)
    private var pointer = CGPoint(x: -10_000, y: -10_000)
    private var actions: [IslandAction] = []
    private var coordinators: [CaptionSurfaceCoordinator] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "no display")
    }

    override func tearDown() async throws {
        for coordinator in coordinators {
            coordinator.apply(IslandConfig(visible: false, previewHold: false, pinned: false, captionsOff: false))
        }
        coordinators.removeAll()
    }

    private func drain(_ seconds: TimeInterval = 0.05) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func makeCoordinator() -> CaptionSurfaceCoordinator {
        let coordinator = CaptionSurfaceCoordinator()
        let screens = [screenA]
        coordinator.now = { [unowned self] in clock }
        coordinator.island.model.now = { [unowned self] in clock }
        coordinator.island.mouseLocation = { [unowned self] in pointer }
        coordinator.onAction = { [unowned self] in actions.append($0) }
        coordinator.configureSubtitles = { [unowned self] controller in
            controller.screensProvider = { screens }
            controller.mainDisplayIdProvider = { 101 }
            controller.mouseLocation = { [unowned self] in pointer }
            controller.clickClock = { [unowned self] in clock }
            controller.model.now = { [unowned self] in clock }
            controller.revealDelay = 0
            controller.hideDelay = 0
            controller.unlockRevealDelay = 0
            controller.fadeInDuration = 0
        }
        coordinators.append(coordinator)
        return coordinator
    }

    private func snapshot() -> CaptionSnapshot {
        CaptionSnapshot(sessionId: "s", status: .recording, elapsedMs: 1000, display: .bilingual, rows: [
            CaptionRow(id: "1", source: "Hello everyone", translation: "大家好", sourceDone: true, translationDone: true),
        ], kind: .meeting, microphone: .on)
    }

    private func shownSubtitles(locked: Bool = false) throws -> (CaptionSurfaceCoordinator, SubtitleController) {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(locked: locked)))
        coordinator.update(snapshot())
        drain()
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertTrue(subtitles.isShown)
        XCTAssertFalse(subtitles.contentRect.isNull)
        return (coordinator, subtitles)
    }

    private func center(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

    private func press(_ subtitles: SubtitleController, at start: CGPoint, to end: CGPoint? = nil, holding: TimeInterval = 0.1) {
        pointer = start
        subtitles.handleMouse(type: .leftMouseDown)
        if let end {
            pointer = end
            subtitles.handleMouse(type: .leftMouseDragged)
        }
        clock += holding
        subtitles.handleMouse(type: .leftMouseUp)
    }

    func testAPlainClickOnTheTextIsReported() throws {
        let (_, subtitles) = try shownSubtitles()
        actions.removeAll()
        let p = center(subtitles.contentRect)
        press(subtitles, at: p, to: CGPoint(x: p.x + 2, y: p.y + 1))
        XCTAssertEqual(actions.filter { $0 == .subtitlesClicked }.count, 1)
        XCTAssertTrue(subtitles.panelIgnoresMouse || !subtitles.barRect.contains(p), "the text itself stays click-through")
    }

    func testADragOrALongPressIsNoClick() throws {
        let (_, subtitles) = try shownSubtitles()
        actions.removeAll()
        let p = center(subtitles.contentRect)
        press(subtitles, at: p, to: CGPoint(x: p.x + 30, y: p.y))
        press(subtitles, at: p, holding: 0.8)
        XCTAssertFalse(actions.contains(.subtitlesClicked))
    }

    func testThePanelsOwnDragIsNoClickAndStillMovesOnlyAsBefore() throws {
        let (_, subtitles) = try shownSubtitles()
        actions.removeAll()
        let p = center(subtitles.contentRect)
        pointer = p
        subtitles.handleMouse(type: .leftMouseDown)
        subtitles.dragBeganForTests()
        subtitles.handleMouse(type: .leftMouseUp)
        subtitles.dragReturnedForTests()
        drain(0.4)
        XCTAssertFalse(actions.contains(.subtitlesClicked))
        XCTAssertFalse(subtitles.dragging)
        XCTAssertFalse(actions.contains { if case .subtitlesMoved = $0 { return true } else { return false } }, "a still drag moves nothing")
    }

    func testOffTheTextOrOnTheBarIsNoClick() throws {
        let (_, subtitles) = try shownSubtitles()
        actions.removeAll()
        press(subtitles, at: CGPoint(x: 5, y: 1000))
        // Hovering brings up the bar; a press on it is the bar's (buttons / drag), not the text's.
        pointer = center(subtitles.contentRect)
        subtitles.handleMouse(type: .mouseMoved)
        drain()
        XCTAssertTrue(subtitles.model.barVisible)
        press(subtitles, at: center(subtitles.barRect))
        XCTAssertFalse(actions.contains(.subtitlesClicked))
    }

    func testLockedSubtitlesNeverReportAClick() throws {
        let (_, subtitles) = try shownSubtitles(locked: true)
        actions.removeAll()
        press(subtitles, at: center(subtitles.contentRect))
        XCTAssertFalse(actions.contains(.subtitlesClicked))
    }

    func testIslandTapOpensNormallyAndReturnsToTheMeetingWhileTheWindowIsAway() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .island))
        coordinator.update(snapshot())
        let model = coordinator.island.model
        actions.removeAll()

        // D8: a tap opens the closed island.
        model.tap()
        XCTAssertTrue(model.isOpen)
        XCTAssertEqual(actions, [])
        model.close()

        // N10: the main window went to the Dock during the meeting: one tap returns, the island stays closed.
        coordinator.apply(IslandConfig(visible: true, mainWindowAway: true))
        model.tap()
        XCTAssertFalse(model.isOpen)
        XCTAssertEqual(actions, [.openMain])

        // A config without the field keeps it (older shells never send it; partial configs keep the value).
        actions.removeAll()
        coordinator.apply(IslandConfig(visible: true))
        model.tap()
        XCTAssertEqual(actions, [.openMain])

        // Back in front: D8 again.
        actions.removeAll()
        coordinator.apply(IslandConfig(visible: true, mainWindowAway: false))
        model.tap()
        XCTAssertTrue(model.isOpen)
        XCTAssertEqual(actions, [])
    }

    func testTheCapabilityIsAdvertised() {
        XCTAssertTrue(HelperSession.capabilities(qrScreen: false).contains(HelperCapability.captionTapReturn))
    }
}
