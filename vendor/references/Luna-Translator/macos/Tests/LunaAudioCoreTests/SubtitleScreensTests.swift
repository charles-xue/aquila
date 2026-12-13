import CoreGraphics
import Foundation
@testable import LunaAudioCore
import XCTest

/// Mac 多屏字幕 (capability subtitleScreens): `island.config.subtitles.screens` and which connected displays get a copy
/// of the bottom subtitles. Pure, over fake display lists: all / chosen / unplugged / re-plugged.
final class SubtitleScreensTests: XCTestCase {
    private let builtIn = ScreenDescriptor(id: 1, uuid: "AAAAAAAA-0000-0000-0000-000000000001", name: "内建视网膜显示器", isMain: true)
    private let dell = ScreenDescriptor(id: 2, uuid: "BBBBBBBB-0000-0000-0000-000000000002", name: "DELL U2723", isMain: false)
    private let lg = ScreenDescriptor(id: 3, uuid: "CCCCCCCC-0000-0000-0000-000000000003", name: "LG 27UP", isMain: false)

    func testWireIsAllOrANonEmptyListOfUUIDs() {
        XCTAssertEqual(SubtitleScreens(wire: "all"), .all)
        XCTAssertEqual(SubtitleScreens(wire: [dell.uuid.lowercased(), "bad", 3, dell.uuid, lg.uuid]), .displays([dell.uuid, lg.uuid]),
                       "upper-cased, duplicates and junk dropped, order kept")
        XCTAssertNil(SubtitleScreens(wire: [String]()), "an empty choice is never sent: ignored")
        XCTAssertNil(SubtitleScreens(wire: ["nope"]))
        XCTAssertNil(SubtitleScreens(wire: "main"))
        XCTAssertNil(SubtitleScreens(wire: nil))
        XCTAssertNil(SubtitleScreens(wire: 1))
        XCTAssertEqual(SubtitleScreens.all.wireValue as? String, "all")
        XCTAssertEqual(SubtitleScreens.displays([dell.uuid]).wireValue as? [String], [dell.uuid])
    }

    func testIslandConfigCarriesTheChoiceAndOlderShapesKeepNone() throws {
        func config(_ json: String) throws -> IslandConfig {
            guard case let .islandConfig(config) = try ControlParser.parse(Data(json.utf8)).command else {
                XCTFail("not island.config")
                return IslandConfig(visible: false)
            }
            return config
        }
        XCTAssertEqual(try config(#"{"cmd":"island.config","visible":true,"subtitles":{"screens":"all"}}"#).subtitles?.screens, .all)
        XCTAssertEqual(try config(#"{"cmd":"island.config","visible":true,"subtitles":{"screens":["\#(lg.uuid)"]}}"#).subtitles?.screens,
                       .displays([lg.uuid]))
        XCTAssertNil(try config(#"{"cmd":"island.config","visible":true,"subtitles":{"fontScale":1}}"#).subtitles?.screens,
                     "an older shell never sends it: one copy as before")
        XCTAssertNil(try config(#"{"cmd":"island.config","visible":true,"subtitles":{"screens":[]}}"#).subtitles?.screens)
    }

    func testNoChoiceKeepsTheSingleCopy() {
        XCTAssertNil(SubtitleScreenSet.resolve(nil, screens: [builtIn, dell, lg]))
    }

    func testAllIsEveryConnectedDisplayInScreenOrderIncludingLaterOnes() {
        XCTAssertEqual(SubtitleScreenSet.resolve(.all, screens: [builtIn, dell]), [1, 2])
        XCTAssertEqual(SubtitleScreenSet.resolve(.all, screens: [builtIn, dell, lg]), [1, 2, 3], "a display plugged in later joins")
        XCTAssertEqual(SubtitleScreenSet.resolve(.all, screens: [builtIn]), [1])
    }

    func testChosenDisplaysFollowScreenOrderNotPickOrder() {
        XCTAssertEqual(SubtitleScreenSet.resolve(.displays([lg.uuid, builtIn.uuid]), screens: [builtIn, dell, lg]), [1, 3])
        XCTAssertEqual(SubtitleScreenSet.resolve(.displays([dell.uuid]), screens: [builtIn, dell, lg]), [2], "one display = single-screen mode")
        XCTAssertEqual(SubtitleScreenSet.resolve(.displays([dell.uuid.lowercased()]), screens: [builtIn, dell]), [2])
    }

    func testUnpluggedDisplaysLeaveTheSetAndComeBackByUUID() {
        let chosen = SubtitleScreens.displays([dell.uuid, lg.uuid])
        XCTAssertEqual(SubtitleScreenSet.resolve(chosen, screens: [builtIn, lg]), [3], "Dell unplugged: the LG keeps showing")
        // Re-plugged on another port: a new CGDirectDisplayID, the same UUID.
        let replugged = ScreenDescriptor(id: 9, uuid: dell.uuid, name: dell.name, isMain: false)
        XCTAssertEqual(SubtitleScreenSet.resolve(chosen, screens: [builtIn, lg, replugged]), [3, 9])
        XCTAssertNil(SubtitleScreenSet.resolve(chosen, screens: [builtIn]),
                     "none of the chosen displays connected: one copy placed as before (never nothing)")
    }

    func testPinnedResolveUsesThatDisplaysOwnPosition() {
        let a = SubtitleScreen(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 950))
        let b = SubtitleScreen(id: 2, frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440), visibleFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1415))
        let placement = SubtitlePlacement(lastDisplayId: 1, positions: [1: SubtitlePosition(x: 0.5, y: 1), 2: SubtitlePosition(x: 0.2, y: 0.3)])
        let pinned = SubtitleLayout.resolve(screens: [a, b], placement: placement, pinnedDisplayId: 2)
        XCTAssertEqual(pinned?.screen, b, "lastDisplayId does not move a pinned copy")
        XCTAssertEqual(pinned?.position, SubtitlePosition(x: 0.2, y: 0.3))
        XCTAssertNil(SubtitleLayout.resolve(screens: [a, b], placement: SubtitlePlacement(), pinnedDisplayId: 2)?.position)
        XCTAssertNil(SubtitleLayout.resolve(screens: [a], placement: placement, pinnedDisplayId: 2), "its display is gone")
    }

    func testCapabilityName() {
        XCTAssertEqual(HelperCapability.subtitleScreens, "subtitleScreens")
    }
}
