import LunaAudioCore
import XCTest

/// 第22条 M17 (capability islandScreen): 显示在 跟随主屏 / a chosen display. ScreenSelection is pure, so the rules run
/// over fake screen lists (NSScreen.screens order: the menu-bar display first).
final class IslandScreenTests: XCTestCase {
    private let builtIn = ScreenDescriptor(id: 1, uuid: "11111111-1111-1111-1111-111111111111", name: "内建视网膜显示器", isMain: true)
    private let dell = ScreenDescriptor(id: 2, uuid: "22222222-2222-2222-2222-222222222222", name: "DELL U2720Q", isMain: false)
    private let lg = ScreenDescriptor(id: 3, uuid: "33333333-3333-3333-3333-333333333333", name: "LG HDR 4K", isMain: false)

    private func main(_ screens: ScreenDescriptor...) -> [ScreenDescriptor] {
        screens.enumerated().map { index, screen in
            var copy = screen
            copy.isMain = index == 0
            return copy
        }
    }

    func testFollowMainPicksTheMenuBarDisplay() {
        XCTAssertEqual(ScreenSelection.resolve(.followMain, screens: main(builtIn, dell))?.id, 1)
        XCTAssertNil(ScreenSelection.resolve(.followMain, screens: []))
        // No display marked main (should not happen): the first one, like NSScreen.screens.first.
        var unmarked = builtIn
        unmarked.isMain = false
        XCTAssertEqual(ScreenSelection.resolve(.followMain, screens: [unmarked, dell])?.id, 1)
    }

    func testFollowMainMovesWhenTheMainDisplayChanges() {
        // System Settings › 显示器 made the DELL the main display: the menu bar (and screens.first) moves there.
        XCTAssertEqual(ScreenSelection.resolve(.followMain, screens: main(dell, builtIn))?.id, 2)
        // The main display was unplugged: the built-in one carries the menu bar again.
        XCTAssertEqual(ScreenSelection.resolve(.followMain, screens: main(builtIn))?.id, 1)
    }

    func testAChosenDisplayIsUsedWhileConnected() {
        let target = IslandScreenTarget.display(lg.uuid)
        XCTAssertEqual(ScreenSelection.resolve(target, screens: main(builtIn, dell, lg))?.id, 3)
        // Unaffected by which display is main.
        XCTAssertEqual(ScreenSelection.resolve(target, screens: main(dell, lg, builtIn))?.id, 3)
        // Case-insensitive UUID match.
        XCTAssertEqual(ScreenSelection.resolve(.display(lg.uuid.lowercased()), screens: main(builtIn, lg))?.id, 3)
    }

    func testAMissingChosenDisplayFallsBackToTheMenuBarDisplayAndComesBackOnReconnect() {
        let target = IslandScreenTarget.display(dell.uuid)
        XCTAssertEqual(ScreenSelection.resolve(target, screens: main(builtIn, dell))?.id, 2)
        // Unplugged: the menu-bar display.
        XCTAssertEqual(ScreenSelection.resolve(target, screens: main(builtIn))?.id, 1)
        XCTAssertEqual(ScreenSelection.resolve(target, screens: main(lg, builtIn))?.id, 3, "fallback follows the current main")
        // Reconnected (a new CGDirectDisplayID is fine: the UUID is what identifies it).
        var replugged = dell
        replugged.id = 42
        XCTAssertEqual(ScreenSelection.resolve(target, screens: main(builtIn, replugged))?.id, 42)
    }

    func testWireFormat() {
        XCTAssertEqual(IslandScreenTarget(wire: "main"), .followMain)
        XCTAssertEqual(IslandScreenTarget(wire: "2222aaaa-2222-2222-2222-22222222bbbb"), .display("2222AAAA-2222-2222-2222-22222222BBBB"))
        XCTAssertNil(IslandScreenTarget(wire: "Main"))
        XCTAssertNil(IslandScreenTarget(wire: "DELL U2720Q"))
        XCTAssertNil(IslandScreenTarget(wire: "2222aaaa-2222-2222-2222-22222222bbbz"))
        XCTAssertNil(IslandScreenTarget(wire: 2))
        XCTAssertNil(IslandScreenTarget(wire: nil))
        XCTAssertEqual(IslandScreenTarget.display(dell.uuid).wireValue, dell.uuid)
        XCTAssertEqual(IslandScreenTarget.followMain.wireValue, "main")

        let config = try? IslandConfig(json: ["visible": true, "screen": dell.uuid.lowercased()])
        XCTAssertEqual(config?.screen, .display(dell.uuid))
        XCTAssertEqual((try? IslandConfig(json: ["visible": true, "screen": "main"]))?.screen, .followMain)
        XCTAssertNil((try? IslandConfig(json: ["visible": true, "screen": "elsewhere"]))?.screen, "lenient: ignored, never an error")
        XCTAssertNil((try? IslandConfig(json: ["visible": true]))?.screen)
    }

    func testDisplaysEvent() {
        let event = ScreenSelection.displaysEvent(main(builtIn, dell))
        XCTAssertEqual(event["event"] as? String, "displays")
        let displays = event["displays"] as? [[String: Any]]
        XCTAssertEqual(displays?.count, 2)
        XCTAssertEqual(displays?.first?["id"] as? Int, 1)
        XCTAssertEqual(displays?.first?["uuid"] as? String, builtIn.uuid)
        XCTAssertEqual(displays?.first?["name"] as? String, "内建视网膜显示器")
        XCTAssertEqual(displays?.first?["main"] as? Bool, true)
        XCTAssertEqual(displays?.last?["main"] as? Bool, false)
        XCTAssertNotNil(try? JSONSerialization.data(withJSONObject: event))
    }

    func testChosenConnectedIdIsNilForTheMenuBarDisplay() {
        // 跟随主屏 and an unplugged chosen display: nil = the menu-bar display (the helper uses NSScreen.screens.first),
        // even when the menu-bar display is missing from the list (no CGDisplay UUID), so the island never jumps to
        // another display.
        var unmarked = dell
        unmarked.isMain = false
        XCTAssertNil(ScreenSelection.chosenConnectedId(.followMain, screens: [unmarked, lg]))
        XCTAssertNil(ScreenSelection.chosenConnectedId(.display(builtIn.uuid), screens: [unmarked, lg]))
        XCTAssertEqual(ScreenSelection.chosenConnectedId(.display(lg.uuid.lowercased()), screens: main(builtIn, lg)), 3)
        // Reconnected with a new CGDirectDisplayID: found by its UUID.
        var reconnected = lg
        reconnected.id = 42
        XCTAssertEqual(ScreenSelection.chosenConnectedId(.display(lg.uuid), screens: main(builtIn, reconnected)), 42)
    }

    func testCapabilityName() {
        XCTAssertEqual(HelperCapability.islandScreen, "islandScreen")
    }
}
