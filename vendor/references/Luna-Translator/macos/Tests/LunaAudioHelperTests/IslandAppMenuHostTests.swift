import AppKit
import LunaAudioCore
@testable import LunaAudioHelper
import XCTest

/// 第29条: ⚙ on the opened island (capability islandAppMenu). It shows only once the shell sent `appMenu: true`, and a
/// click sends `showAppMenu` with the pointer in Electron's screen coordinates (top-left origin of the primary display).
@MainActor
final class IslandAppMenuHostTests: XCTestCase {
    func testGearShowsOnlyForAShellThatPopsTheAppMenuAndSendsThePointer() throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "no display")
        let host = IslandHost()
        var actions: [IslandAction] = []
        host.onAction = { actions.append($0) }
        let controller = host.ensureController()
        controller.apply(IslandConfig(visible: false))
        XCTAssertFalse(controller.model.appMenuAvailable, "an older shell: no ⚙")
        var config = IslandConfig(visible: false)
        config.appMenu = true
        controller.apply(config)
        XCTAssertTrue(controller.model.appMenuAvailable)
        controller.apply(IslandConfig(visible: false))
        XCTAssertTrue(controller.model.appMenuAvailable, "nil keeps it")

        // A pointer on a display left of and above the primary one (Cocoa: bottom-left origin, y up).
        controller.primaryScreenTop = { 982 }
        controller.mouseLocation = { CGPoint(x: -1200, y: 1300) }
        let gear = try XCTUnwrap(controller.model.onShowAppMenu, "the controller wires ⚙")
        gear()
        XCTAssertEqual(actions, [.showAppMenu(x: -1200, y: -318)])
        controller.mouseLocation = { CGPoint(x: 756, y: 960) }
        gear()
        XCTAssertEqual(actions.last, .showAppMenu(x: 756, y: 22))

        config.appMenu = false
        controller.apply(config)
        XCTAssertFalse(controller.model.appMenuAvailable)
    }

    func testWireFormatAndCapability() throws {
        let event = IslandAction.showAppMenu(x: 12.5, y: -40).event as NSDictionary
        XCTAssertEqual(event, ["event": "island.action", "action": "showAppMenu", "x": 12.5, "y": -40] as NSDictionary)
        XCTAssertEqual(IslandAction(event: ["event": "island.action", "action": "showAppMenu", "x": 3, "y": 4]), .showAppMenu(x: 3, y: 4))
        XCTAssertNil(IslandAction(event: ["event": "island.action", "action": "showAppMenu", "x": 3]))
        let parsed = try IslandConfig(json: ["visible": true, "appMenu": true])
        XCTAssertEqual(parsed.appMenu, true)
        XCTAssertNil(try IslandConfig(json: ["visible": true, "appMenu": "yes"]).appMenu)
        XCTAssertTrue(HelperSession.capabilities(qrScreen: false).contains(HelperCapability.islandAppMenu))
        XCTAssertEqual(HelperCapability.islandAppMenu, "islandAppMenu")
    }
}
