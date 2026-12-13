import AppKit
import LunaAudioCore
@testable import LunaAudioHelper
import XCTest

/// 第21条 会议小窗 on the helper side: shown while a live meeting's main window is away, hidden on restore and at the
/// end, independent of the caption surfaces; mic / 返回会议 / 离开 / drag actions and the per-display position.
/// Screens are injected; most tests create no window (createsPanel = false).
@MainActor
final class MeetingMiniHostTests: XCTestCase {
    private let main = MeetingMiniScreen(id: 101, visibleFrame: CGRect(x: 0, y: 70, width: 1512, height: 875))
    private let side = MeetingMiniScreen(id: 202, visibleFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1055))
    private var actions: [IslandAction] = []

    private func controller(screens: [MeetingMiniScreen]? = nil, panel: Bool = false) -> MeetingMiniController {
        let mini = MeetingMiniController()
        let list = screens ?? [main, side]
        mini.screens = { list }
        mini.createsPanel = panel
        mini.onAction = { [unowned self] in actions.append($0) }
        return mini
    }

    private func meeting(_ microphone: MeetingMicrophone = .off, status: IslandStatus = .recording) -> CaptionSnapshot {
        CaptionSnapshot(sessionId: "m", status: status, elapsedMs: 5000, kind: .meeting, microphone: microphone, meetingCode: "016 002 852")
    }

    private func away(_ away: Bool, enabled: Bool = true, placement: SubtitlePlacement = SubtitlePlacement()) -> IslandConfig {
        var config = IslandConfig(visible: true, mainWindowAway: away)
        config.meetingMini = MeetingMiniConfig(enabled: enabled, placement: placement)
        return config
    }

    func testShowsWhileAwayAndHidesOnRestoreAndAtTheEnd() {
        let mini = controller()
        mini.update(meeting())
        XCTAssertFalse(mini.isVisible, "window on screen")
        mini.apply(away(true), preferredDisplayId: 101)
        XCTAssertTrue(mini.isVisible, "最小化会议 / yellow button / ⌘M / hide")
        XCTAssertEqual(mini.frame.origin, MeetingMiniLayout.defaultOrigin(in: main.visibleFrame), "top-right of the main window's display")
        mini.apply(IslandConfig(visible: true, mainWindowAway: false), preferredDisplayId: nil)
        XCTAssertFalse(mini.isVisible, "restored")
        mini.apply(IslandConfig(visible: false, mainWindowAway: true), preferredDisplayId: nil)
        XCTAssertTrue(mini.isVisible, "the config without meetingMini keeps it enabled")
        mini.update(meeting(status: .finished))
        XCTAssertFalse(mini.isVisible, "meeting over")
        mini.update(CaptionSnapshot(sessionId: "solo", status: .recording))
        XCTAssertFalse(mini.isVisible, "never for a solo session")
    }

    func testOlderShellOrDisabledNeverShowsIt() {
        let mini = controller()
        mini.update(meeting())
        mini.apply(IslandConfig(visible: true, mainWindowAway: true), preferredDisplayId: 101)
        XCTAssertFalse(mini.isVisible, "no meetingMini in the config: a shell without the feature")
        mini.apply(away(true, enabled: false), preferredDisplayId: 101)
        XCTAssertFalse(mini.isVisible)
    }

    func testMicrophoneLeaveAndReturnActions() {
        let mini = controller()
        mini.apply(away(true), preferredDisplayId: 101)
        mini.update(meeting(.off))
        mini.tapMic()
        mini.update(meeting(.on))
        mini.tapMic()
        mini.update(meeting(.locked))
        mini.tapMic()
        mini.update(meeting(.requested))
        mini.tapMic()
        XCTAssertEqual(actions, [.resume, .pause, .resume], "开麦 / 关麦 / 举手 (the page maps resume under 全体禁言); nothing while the hand is up")
        actions.removeAll()
        mini.tapLeave()
        mini.tapReturn()
        // A click on the card (no drag) is 返回会议.
        mini.pressMoved(mouse: CGPoint(x: 1400, y: 900))
        mini.pressMoved(mouse: CGPoint(x: 1401, y: 901))
        mini.pressEnded()
        XCTAssertEqual(actions, [.stop, .openMain, .openMain])
        // Hidden: its buttons do nothing.
        mini.apply(IslandConfig(visible: true, mainWindowAway: false), preferredDisplayId: nil)
        actions.removeAll()
        mini.tapMic()
        mini.tapLeave()
        XCTAssertEqual(actions, [])
    }

    func testDragMovesClampsAndRemembersThePositionPerDisplay() {
        let mini = controller()
        mini.apply(away(true), preferredDisplayId: 101)
        mini.update(meeting())
        let start = mini.frame.origin
        mini.pressMoved(mouse: CGPoint(x: 1300, y: 900))
        mini.pressMoved(mouse: CGPoint(x: 800, y: 500))
        XCTAssertEqual(mini.frame.origin, CGPoint(x: start.x - 500, y: start.y - 400))
        // Far past the bottom-left corner: kept on the display.
        mini.pressMoved(mouse: CGPoint(x: -5000, y: -5000))
        XCTAssertEqual(mini.frame.origin, CGPoint(x: 0, y: 70))
        mini.pressEnded()
        XCTAssertEqual(actions, [.meetingMiniMoved(displayId: 101, x: 0, y: 0)], "no 返回会议 after a drag")
        XCTAssertEqual(mini.placement.lastDisplayId, 101)
        XCTAssertEqual(mini.placement.positions[101], SubtitlePosition(x: 0, y: 0))

        // Next time it shows at the remembered spot.
        mini.apply(IslandConfig(visible: true, mainWindowAway: false), preferredDisplayId: nil)
        mini.apply(IslandConfig(visible: true, mainWindowAway: true), preferredDisplayId: nil)
        XCTAssertEqual(mini.frame.origin, CGPoint(x: 0, y: 70))

        // Dragged onto the other display: saved there.
        actions.removeAll()
        mini.pressMoved(mouse: CGPoint(x: 100, y: 100))
        mini.pressMoved(mouse: CGPoint(x: 2100, y: 500))
        mini.pressEnded()
        guard case let .meetingMiniMoved(displayId, _, _)? = actions.last else { return XCTFail("no move") }
        XCTAssertEqual(displayId, 202)
        XCTAssertEqual(mini.placement.lastDisplayId, 202)
        XCTAssertNotNil(mini.placement.positions[101], "the first display keeps its own spot")
    }

    func testADisplayThatGoesAwayWhileShownBringsTheCardBackOnScreen() {
        var list = [main, side]
        let mini = MeetingMiniController()
        mini.screens = { list }
        mini.createsPanel = false
        var placement = SubtitlePlacement()
        placement.record(displayId: 202, SubtitlePosition(x: 1, y: 1))
        mini.update(meeting())
        mini.apply(away(true, placement: placement), preferredDisplayId: 101)
        XCTAssertEqual(mini.frame.origin, CGPoint(x: 1512 + 1920 - 240, y: 1055 - 88))
        // The side display is unplugged: the card moves onto the remaining one, clamped into its visible frame.
        list = [main]
        mini.screensChanged()
        XCTAssertEqual(mini.frame.origin, CGPoint(x: 1512 - 240, y: 70 + 875 - 88))
        XCTAssertEqual(mini.placement.positions[202], SubtitlePosition(x: 1, y: 1), "only a drag saves a spot")
    }

    func testElectronsSavedPlacementIsUsedOnShow() {
        let mini = controller()
        var placement = SubtitlePlacement()
        placement.record(displayId: 202, SubtitlePosition(x: 0, y: 1))
        mini.update(meeting())
        mini.apply(away(true, placement: placement), preferredDisplayId: 101)
        XCTAssertEqual(mini.frame.origin, CGPoint(x: 1512, y: 1055 - 88))
    }

    func testCoordinatorKeepsTheCardIndependentOfTheCaptions() throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "no display")
        let coordinator = CaptionSurfaceCoordinator()
        let screens = [main]
        coordinator.meetingMini.screens = { screens }
        coordinator.meetingMini.createsPanel = false
        coordinator.onAction = { [unowned self] in actions.append($0) }
        var config = IslandConfig(visible: false, surface: .island, captionsOff: true, mainWindowAway: true)
        config.meetingMini = MeetingMiniConfig(enabled: true)
        coordinator.apply(config)
        coordinator.update(meeting(.on))
        XCTAssertTrue(coordinator.meetingMini.isVisible, "captions off: the card still shows")
        XCTAssertFalse(coordinator.island.isVisible)
        XCTAssertTrue(coordinator.anySurfaceVisible)
        coordinator.meetingMini.tapMic()
        XCTAssertEqual(actions, [.pause], "card actions reach Electron through the coordinator")
        coordinator.apply(IslandConfig(visible: false, mainWindowAway: false))
        XCTAssertFalse(coordinator.meetingMini.isVisible)
    }

    func testThePanelIsASmallNonActivatingWindowOnEverySpace() throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "no display")
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let mini = controller(screens: [MeetingMiniScreen(id: screen.displayId ?? 1, visibleFrame: screen.visibleFrame)], panel: true)
        mini.update(meeting())
        mini.apply(away(true), preferredDisplayId: nil)
        let panel = try XCTUnwrap(mini.panel)
        defer { mini.apply(IslandConfig(visible: false, mainWindowAway: false), preferredDisplayId: nil) }
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(panel.frame.size, MeetingMiniLayout.size, "its own small frame, never a full-width click catcher")
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertTrue(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        XCTAssertEqual(panel.level, .floating)
        mini.pressMoved(mouse: CGPoint(x: 500, y: 500))
        mini.pressMoved(mouse: CGPoint(x: 480, y: 480))
        XCTAssertEqual(panel.frame.origin, mini.frame.origin, "the drag moves the window")
        mini.apply(IslandConfig(visible: false, mainWindowAway: false), preferredDisplayId: nil)
        XCTAssertFalse(panel.isVisible)
    }
}
