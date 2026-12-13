import AppKit
import LunaAudioCore
@testable import LunaAudioHelper
import XCTest

/// 第22条 M17 (capability islandScreen): the island's display follows island.config `screen` on this Mac's real
/// screens, and the `displays` event is sent once per distinct list.
@MainActor
final class IslandScreenHostTests: XCTestCase {
    private var coordinators: [CaptionSurfaceCoordinator] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "no display")
    }

    override func tearDown() async throws {
        for coordinator in coordinators {
            var config = IslandConfig(visible: false)
            config.screen = .followMain
            coordinator.apply(config)
        }
        coordinators.removeAll()
    }

    private func makeCoordinator() -> CaptionSurfaceCoordinator {
        let coordinator = CaptionSurfaceCoordinator()
        coordinator.island.mouseLocation = { CGPoint(x: -10_000, y: -10_000) }
        coordinator.island.isLeftButtonDown = { false }
        coordinators.append(coordinator)
        return coordinator
    }

    private func config(_ screen: IslandScreenTarget?, visible: Bool = true) -> IslandConfig {
        var config = IslandConfig(visible: visible)
        config.screen = screen
        return config
    }

    func testCapabilityIsAdvertised() {
        XCTAssertTrue(HelperSession.capabilities(qrScreen: false).contains(HelperCapability.islandScreen))
    }

    func testLiveDescriptorsMarkTheMenuBarDisplayFirst() throws {
        let live = IslandScreens.live()
        try XCTSkipIf(live.isEmpty, "no display with a UUID")
        XCTAssertTrue(live[0].descriptor.isMain)
        XCTAssertEqual(live[0].screen, NSScreen.screens.first)
        XCTAssertEqual(live.filter(\.descriptor.isMain).count, 1)
        for pair in live {
            XCTAssertNotNil(IslandScreenTarget.normalizedUUID(pair.descriptor.uuid))
            XCTAssertFalse(pair.descriptor.name.isEmpty)
        }
    }

    func testFollowMainAndAMissingChosenDisplayUseTheMenuBarScreen() throws {
        let menuBar = try XCTUnwrap(NSScreen.screens.first)
        let coordinator = makeCoordinator()
        coordinator.apply(config(nil))
        XCTAssertEqual(coordinator.island.screenTarget, .followMain)
        XCTAssertEqual(coordinator.island.currentScreen(), menuBar)
        XCTAssertEqual(coordinator.island.model.geometry.screenFrame, menuBar.frame)

        // A display that is not connected: the menu-bar screen (the target is kept for its reconnect).
        let missing = IslandScreenTarget.display("DEADBEEF-0000-0000-0000-000000000000")
        coordinator.apply(config(missing))
        XCTAssertEqual(coordinator.island.screenTarget, missing)
        XCTAssertEqual(coordinator.island.currentScreen(), menuBar)
        XCTAssertEqual(coordinator.island.subtitleTopReserve?.displayId, menuBar.displayId)
    }

    func testAChosenDisplayMovesTheIslandAndTheReserve() throws {
        let live = IslandScreens.live()
        try XCTSkipIf(live.count < 2, "needs two displays")
        let other = live[1]
        let coordinator = makeCoordinator()
        coordinator.apply(config(.display(other.descriptor.uuid)))
        XCTAssertEqual(coordinator.island.currentScreen(), other.screen)
        XCTAssertEqual(coordinator.island.model.geometry.screenFrame, other.screen.frame)
        XCTAssertEqual(coordinator.island.panelFrame.minX, other.screen.frame.minX)
        XCTAssertEqual(coordinator.island.subtitleTopReserve?.displayId, other.descriptor.id)
        // Back to 跟随主屏.
        coordinator.apply(config(.followMain))
        XCTAssertEqual(coordinator.island.currentScreen(), NSScreen.screens.first)
    }

    func testAConfigWithoutScreenKeepsTheTarget() {
        let chosen = IslandScreenTarget.display("DEADBEEF-0000-0000-0000-000000000001")
        let coordinator = makeCoordinator()
        coordinator.apply(config(chosen))
        coordinator.apply(config(nil, visible: false))
        XCTAssertEqual(coordinator.island.screenTarget, chosen)
    }

    func testDisplaysAreReportedOncePerDistinctList() {
        var sent: [[String: Any]] = []
        let reporter = DisplayListReporter { sent.append($0) }
        var list = [ScreenDescriptor(id: 1, uuid: "11111111-1111-1111-1111-111111111111", name: "Built-in", isMain: true)]
        reporter.current = { list }
        reporter.start()
        XCTAssertEqual(sent.count, 1, "the initial list")
        reporter.report()
        XCTAssertEqual(sent.count, 1, "unchanged: nothing sent")
        list.append(ScreenDescriptor(id: 2, uuid: "22222222-2222-2222-2222-222222222222", name: "DELL", isMain: false))
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        XCTAssertEqual(sent.count, 2, "a plugged display is reported on the screen-parameter notification")
        XCTAssertEqual((sent.last?["displays"] as? [[String: Any]])?.count, 2)
        XCTAssertEqual(sent.last?["event"] as? String, "displays")
    }
}
