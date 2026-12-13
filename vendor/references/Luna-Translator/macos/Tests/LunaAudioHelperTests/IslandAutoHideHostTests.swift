import AppKit
import LunaAudioCore
@testable import LunaAudioHelper
import SwiftUI
import XCTest

/// 第19条: 自动隐藏（悬停显示） (capability islandAutoHide) and the narrower 窄. Pointer and clock are injected;
/// the dwell / hide delays are shortened and the run loop is spun, nothing is clicked for real.
@MainActor
final class IslandAutoHideHostTests: XCTestCase {
    private let notched = IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), hasNotch: true,
                                         notchSize: CGSize(width: 185, height: 32))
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
            coordinator.apply(IslandConfig(visible: false, previewHold: false, pinned: false, autoHide: false))
        }
        coordinators.removeAll()
    }

    private func makeCoordinator() -> CaptionSurfaceCoordinator {
        let coordinator = CaptionSurfaceCoordinator()
        coordinator.now = { [unowned self] in clock }
        coordinator.island.model.now = { [unowned self] in clock }
        coordinator.onAction = { [unowned self] in actions.append($0) }
        coordinator.configureSubtitles = { [unowned self] controller in
            controller.mouseLocation = { [unowned self] in pointer }
            controller.model.now = { [unowned self] in clock }
        }
        let island = coordinator.island
        island.geometryOverride = (notched, 101, 37)
        island.mouseLocation = { [unowned self] in pointer }
        island.isLeftButtonDown = { false }
        island.autoHideRevealDelay = 0.05
        island.autoHideConcealDelay = 0.08
        island.autoHideFadeDuration = 0
        coordinators.append(coordinator)
        return coordinator
    }

    private func spin(_ seconds: TimeInterval = 0.2) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// Moves the injected pointer and delivers the global mouseMoved the monitor would.
    private func move(_ island: IslandController, to point: CGPoint) {
        pointer = point
        island.handle(type: .mouseMoved, local: false, at: point)
    }

    private var notchCentre: CGPoint { CGPoint(x: notched.screenFrame.midX, y: notched.screenFrame.maxY - 10) }
    private var farAway: CGPoint { CGPoint(x: 40, y: 40) }

    // MARK: core

    func testReadyListsTheCapability() {
        XCTAssertTrue(HelperSession.capabilities(qrScreen: false).contains(HelperCapability.islandAutoHide))
        XCTAssertEqual(HelperCapability.islandAutoHide, "islandAutoHide")
    }

    func testConfigAndActionWireFormat() throws {
        XCTAssertEqual(try IslandConfig(json: ["visible": true, "autoHide": true]).autoHide, true)
        XCTAssertEqual(try IslandConfig(json: ["visible": true, "autoHide": false]).autoHide, false)
        XCTAssertNil(try IslandConfig(json: ["visible": true]).autoHide, "absent: keep the current value")
        XCTAssertNil(try IslandConfig(json: ["visible": true, "autoHide": "yes"]).autoHide, "strict boolean, never an error")
        XCTAssertNil(try IslandConfig(json: ["visible": true, "autoHide": 1]).autoHide)

        let event = IslandAction.islandAutoHideChanged(true).event
        XCTAssertEqual(event["action"] as? String, "islandAutoHideChanged")
        XCTAssertEqual(event["autoHide"] as? Bool, true)
        XCTAssertEqual(IslandAction(event: event), .islandAutoHideChanged(true))
        XCTAssertEqual(IslandAction(event: ["event": "island.action", "action": "islandAutoHideChanged", "autoHide": false]),
                       .islandAutoHideChanged(false))
        XCTAssertNil(IslandAction(event: ["event": "island.action", "action": "islandAutoHideChanged"]))
        XCTAssertTrue(IslandAction.islandAutoHideChanged(true).isShellLocal, "the shell saves it; never forwarded to the page")
    }

    // MARK: auto-hide

    func testAutoHideKeepsThePanelOrderedInInvisibleAndClickThrough() throws {
        let coordinator = makeCoordinator()
        let island = coordinator.island
        coordinator.apply(IslandConfig(visible: true, autoHide: true))
        XCTAssertTrue(island.isVisible)
        XCTAssertTrue(island.concealed, "starts hidden when the pointer is elsewhere (no flash)")
        XCTAssertTrue(island.panelOrderedInForTests, "never ordered out: hovering can bring it back")
        XCTAssertEqual(island.panelAlphaForTests, 0)
        XCTAssertTrue(island.panelIgnoresMouseForTests, "an invisible panel never eats a click")
        XCTAssertTrue(island.monitorsRunningForTests, "the monitors keep running")
        XCTAssertFalse(island.disarmTimerRunningForTests)
    }

    func testDwellOnTheNotchRevealsAndLeavingHidesAgain() throws {
        let coordinator = makeCoordinator()
        let island = coordinator.island
        coordinator.apply(IslandConfig(visible: true, autoHide: true))
        move(island, to: notchCentre)
        XCTAssertTrue(island.concealed, "not before the dwell")
        XCTAssertTrue(island.autoHideTimersForTests.reveal)
        spin()
        XCTAssertFalse(island.concealed, "revealed after resting on the notch")
        XCTAssertEqual(island.panelAlphaForTests, 1)
        XCTAssertFalse(island.panelIgnoresMouseForTests, "the revealed island takes clicks again")
        XCTAssertFalse(island.model.isOpen, "D8: hover only reveals the closed island")

        // Moving within the island keeps it.
        move(island, to: CGPoint(x: island.model.hitRect.minX + 4, y: island.model.hitRect.minY + 4))
        spin()
        XCTAssertFalse(island.concealed)

        move(island, to: farAway)
        XCTAssertFalse(island.concealed, "not at once")
        XCTAssertTrue(island.autoHideTimersForTests.conceal)
        spin()
        XCTAssertTrue(island.concealed, "hidden a moment after the pointer left")
        XCTAssertTrue(island.panelIgnoresMouseForTests)
        XCTAssertEqual(island.panelAlphaForTests, 0)
    }

    /// A pointer pushed against the top edge reads y == screen maxY, which CGRect.contains excludes: it must still
    /// reveal (and keep) the island.
    func testPointerAgainstTheTopEdgeRevealsAndKeepsTheIsland() throws {
        let coordinator = makeCoordinator()
        let island = coordinator.island
        coordinator.apply(IslandConfig(visible: true, autoHide: true))
        let topEdge = CGPoint(x: notched.screenFrame.midX, y: notched.screenFrame.maxY)
        move(island, to: topEdge)
        spin()
        XCTAssertFalse(island.concealed, "the top edge of the notch reveals it")
        move(island, to: topEdge)
        spin()
        XCTAssertFalse(island.concealed, "resting against the top edge keeps it")
    }

    func testPassingOverTheNotchOrHoveringTheStatusItemsDoesNotReveal() throws {
        let coordinator = makeCoordinator()
        let island = coordinator.island
        coordinator.apply(IslandConfig(visible: true, autoHide: true))
        move(island, to: notchCentre)
        move(island, to: farAway)
        spin()
        XCTAssertTrue(island.concealed, "leaving before the dwell cancels it")

        // The menu-bar items right of the notch sit inside the closed island's rect, but outside the hot zone.
        let statusItem = CGPoint(x: island.autoHideHotZone.maxX + 30, y: notched.screenFrame.maxY - 10)
        XCTAssertTrue(island.model.hitRect.contains(statusItem))
        move(island, to: statusItem)
        spin()
        XCTAssertTrue(island.concealed, "hovering the status items beside the notch never reveals it")
        XCTAssertFalse(island.autoHideTimersForTests.reveal)
    }

    func testStaysWhileOpenedPressedOrWithAMenuUp() throws {
        let coordinator = makeCoordinator()
        let island = coordinator.island
        coordinator.apply(IslandConfig(visible: true, autoHide: true))
        move(island, to: notchCentre)
        spin()
        XCTAssertFalse(island.concealed)

        island.model.tap()
        XCTAssertTrue(island.model.isOpen, "a click still opens it (D8)")
        move(island, to: CGPoint(x: farAway.x, y: island.model.hitRect.minY - 50))
        spin()
        XCTAssertFalse(island.concealed, "an opened island stays")
        island.handle(type: .leftMouseDown, local: false, at: farAway)
        XCTAssertFalse(island.model.isOpen, "an outside click closes it")
        spin()
        XCTAssertTrue(island.concealed, "then it hides")

        move(island, to: notchCentre)
        spin()
        island.isLeftButtonDown = { true }
        island.handle(type: .leftMouseDown, local: true, at: notchCentre)
        XCTAssertTrue(island.pressing)
        move(island, to: farAway)
        spin()
        XCTAssertFalse(island.concealed, "a press that drags out keeps it")
        island.isLeftButtonDown = { false }
        island.handle(type: .leftMouseUp, local: false, at: farAway)
        spin()
        XCTAssertTrue(island.concealed)

        move(island, to: notchCentre)
        spin()
        island.setMenuOpenForTests(true)
        move(island, to: farAway)
        spin()
        XCTAssertFalse(island.concealed, "a menu is up")
        island.endPressAfterMenu()
        spin()
        XCTAssertTrue(island.concealed)
    }

    func testPinAndAutoHideAreExclusive() throws {
        let coordinator = makeCoordinator()
        let island = coordinator.island
        coordinator.apply(IslandConfig(visible: true, pinned: false, autoHide: true))
        actions.removeAll()
        island.model.togglePin()
        XCTAssertTrue(island.model.pinned)
        XCTAssertFalse(island.model.autoHide, "pinning turns auto-hide off")
        XCTAssertFalse(island.concealed)
        XCTAssertTrue(island.model.isOpen)
        coordinator.apply(IslandConfig(visible: true, pinned: false, autoHide: true))
        XCTAssertFalse(island.model.autoHide, "the pre-pin value in flight is stale for 1.5 s")

        island.model.toggleAutoHide()
        XCTAssertTrue(island.model.autoHide)
        XCTAssertFalse(island.model.pinned, "turning auto-hide on un-pins")
        XCTAssertFalse(island.model.isOpen, "and closes the pinned island")
        XCTAssertEqual(actions, [.pin, .islandAutoHideChanged(true)])
        move(island, to: farAway)
        spin()
        XCTAssertTrue(island.concealed)

        clock += 2
        coordinator.apply(IslandConfig(visible: true, pinned: true, autoHide: false))
        XCTAssertFalse(island.concealed, "Electron's pin brings it back at once")
        XCTAssertTrue(island.model.isOpen)
    }

    func testPreviewHoldAndClickThroughShowTheIsland() throws {
        let coordinator = makeCoordinator()
        let island = coordinator.island
        coordinator.apply(IslandConfig(visible: true, autoHide: true))
        XCTAssertTrue(island.concealed)
        coordinator.apply(IslandConfig(visible: false, previewHold: true))
        XCTAssertFalse(island.concealed, "the settings sample must be seen")
        XCTAssertEqual(island.panelAlphaForTests, 1)
        coordinator.apply(IslandConfig(visible: true, previewHold: false))
        spin()
        XCTAssertTrue(island.concealed, "auto-hide again once the hold ends")
        coordinator.apply(IslandConfig(visible: true, clickThrough: true))
        XCTAssertFalse(island.concealed)
    }

    func testMainWindowAwayRevealsThenATapReturnsToTheMeeting() throws {
        let coordinator = makeCoordinator()
        let island = coordinator.island
        coordinator.apply(IslandConfig(visible: true, mainWindowAway: true, autoHide: true))
        XCTAssertTrue(island.concealed)
        move(island, to: notchCentre)
        spin()
        XCTAssertFalse(island.concealed)
        actions.removeAll()
        island.model.tap()
        XCTAssertEqual(actions, [.openMain])
    }

    func testTheHardHideStillOrdersOut() throws {
        let coordinator = makeCoordinator()
        let island = coordinator.island
        coordinator.apply(IslandConfig(visible: true, autoHide: true))
        coordinator.apply(IslandConfig(visible: false))
        XCTAssertFalse(island.isVisible)
        XCTAssertFalse(island.panelOrderedInForTests)
        XCTAssertFalse(island.monitorsRunningForTests, "visible:false (watchdog, surface, older shell) stays a hard hide")
        XCTAssertFalse(island.concealed)
    }

    func testNoTopReserveForSubtitlesWhileAutoHiding() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .both))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertNotNil(subtitles.islandReserve)
        coordinator.apply(IslandConfig(visible: true, surface: .both, autoHide: true))
        XCTAssertNil(subtitles.islandReserve, "decision 3a: no reserve while the island hides itself")
        coordinator.island.model.toggleAutoHide()
        XCTAssertNotNil(subtitles.islandReserve, "a local toggle re-syncs the reserve")
    }

    func testMenuOffersTheCheckboxOnlyToAShellThatSendsAutoHide() throws {
        let coordinator = makeCoordinator()
        let island = coordinator.island
        coordinator.apply(IslandConfig(visible: true, locale: .zhHans))
        XCTAssertEqual(try XCTUnwrap(island.contextMenu()).items.first?.title, "隐藏顶部悬浮窗", "an older shell keeps the session hide")

        coordinator.apply(IslandConfig(visible: true, autoHide: false))
        let menu = try XCTUnwrap(island.contextMenu())
        XCTAssertEqual(menu.items.map(\.title), ["自动隐藏（悬停显示）", "改用底部字幕", "", "固定展开", "悬浮窗宽度"])
        XCTAssertEqual(menu.items.first?.state, .off)
        actions.removeAll()
        (menu.items.first as? ClosureMenuItem)?.performForTests()
        XCTAssertEqual(actions, [.islandAutoHideChanged(true)])
        XCTAssertTrue(island.isVisible, "never hidden for the session")
        XCTAssertEqual(try XCTUnwrap(island.contextMenu()).items.first?.state, .on)

        coordinator.apply(IslandConfig(visible: true, locale: .en))
        XCTAssertEqual(try XCTUnwrap(island.contextMenu()).items.first?.title, "Auto-hide (show on hover)")
    }

    // MARK: 窄 (decision 4a)

    private func fittingWidth<V: View>(_ view: V) -> CGFloat {
        NSHostingView(rootView: view.fixedSize().environment(\.colorScheme, .dark)).fittingSize.width
    }

    func testNarrowIsNarrowerClosedAndOpenedAndStillFits() {
        let pill = IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 2560, height: 1440), hasNotch: false, notchSize: .zero)
        let meeting = MeetingMicrophone.allCases.map {
            CaptionSnapshot(sessionId: "m", status: .recording, elapsedMs: 3_723_000, ttsEnabled: true, kind: .meeting, microphone: $0)
        }
        let sessions = [CaptionSnapshot(sessionId: "s", status: .recording, elapsedMs: 3_723_000, ttsEnabled: true),
                        CaptionSnapshot(sessionId: "s", status: .paused, elapsedMs: 3_723_000, ttsEnabled: true)]
        for geometry in [notched, pill] {
            for locale in UILocale.allCases {
                for snapshot in meeting + sessions {
                    for confirming in [false, true] {
                        let model = IslandViewModel(geometry: geometry)
                        model.apply(IslandConfig(visible: true, locale: locale))
                        model.apply(snapshot)
                        let standardClosed = model.closedSize.width
                        let standardOpened = model.openedSize.width
                        model.apply(IslandConfig(visible: true, width: .narrow))
                        model.confirmingStop = confirming
                        let label = "\(geometry.hasNotch ? "notch" : "pill") \(locale.rawValue) \(snapshot.microphone?.rawValue ?? snapshot.status.rawValue)"
                        XCTAssertLessThanOrEqual(model.closedSize.width, standardClosed * 0.85 + 0.5, "\(label): closed, meetings included")
                        XCTAssertLessThan(model.openedSize.width, standardOpened, "\(label): opened")

                        // Closed: the timer (h:mm:ss) and the compact trailing icons clear the notch.
                        let side = (model.closedSize.width - 2 * model.closedPadding - geometry.notchGap - 8) / 2
                        XCTAssertLessThanOrEqual(fittingWidth(IslandHeader(model: model).leading), side, "\(label): leading")
                        XCTAssertLessThanOrEqual(fittingWidth(IslandHeader(model: model).trailing), side, "\(label): trailing")

                        // Opened: the icon-only control row and the opened header fit.
                        model.open(reason: .click)
                        let available = model.openedSize.width - 2 * (IslandTokens.openedTopRadius + 4)
                        XCTAssertLessThanOrEqual(fittingWidth(IslandOpenedContent(model: model).controls), available, "\(label): controls")
                        let openSide = (model.openedSize.width - 2 * (IslandTokens.openedTopRadius + 4) - geometry.notchGap - 8) / 2
                        XCTAssertLessThanOrEqual(fittingWidth(IslandHeader(model: model).trailing), openSide, "\(label): opened trailing")
                    }
                }
            }
        }
    }

    func testStandardAndWideKeepTheirSizes() {
        let model = IslandViewModel(geometry: notched)
        model.apply(IslandConfig(visible: true, locale: .zhHans))
        model.apply(CaptionSnapshot(sessionId: "s", status: .recording))
        XCTAssertEqual(model.closedSize.width, 185 + 224)
        XCTAssertEqual(model.openedSize.width, 580)
        XCTAssertFalse(model.compactHeader)
        XCTAssertEqual(model.closedPadding, IslandTokens.closedTopRadius + 12)
        model.apply(IslandConfig(visible: true, width: .narrow))
        XCTAssertEqual(model.openedSize.width, 464, "0.8 × 580")
        XCTAssertEqual(model.closedSize.width, 185 + 2 * IslandMetrics.compactClosedSideWidth, "the compact header's floor")
        model.apply(IslandConfig(visible: true, width: .wide))
        XCTAssertEqual(model.openedSize.width, 580 * 1.3, accuracy: 0.5)
    }
}
