import CoreGraphics
import Foundation
@testable import LunaAudioCore
import XCTest

/// N10: click-vs-drag on the bottom subtitles, the island tap outcome, the action / config wire shape and the
/// capability that gates them.
final class CaptionTapTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    func testAShortStillPressOnTheTextIsAClick() {
        var tracker = SubtitleClickTracker()
        tracker.down(at: CGPoint(x: 100, y: 100), time: t0, onText: true)
        tracker.dragged(to: CGPoint(x: 102, y: 101))
        XCTAssertTrue(tracker.up(at: CGPoint(x: 103, y: 102), time: t0.addingTimeInterval(0.2)))
        XCTAssertNil(tracker.press, "the release ends the press")
        XCTAssertFalse(tracker.up(at: CGPoint(x: 103, y: 102), time: t0.addingTimeInterval(0.25)), "one click per press")
    }

    func testMovingPastFourPointsIsADragEvenIfItComesBack() {
        var tracker = SubtitleClickTracker()
        tracker.down(at: CGPoint(x: 100, y: 100), time: t0, onText: true)
        tracker.dragged(to: CGPoint(x: 110, y: 100))
        XCTAssertNil(tracker.press)
        XCTAssertFalse(tracker.up(at: CGPoint(x: 100, y: 100), time: t0.addingTimeInterval(0.1)))

        tracker.down(at: CGPoint(x: 100, y: 100), time: t0, onText: true)
        XCTAssertFalse(tracker.up(at: CGPoint(x: 100, y: 104.5), time: t0.addingTimeInterval(0.1)), "released 4.5 pt away")
        tracker.down(at: CGPoint(x: 100, y: 100), time: t0, onText: true)
        XCTAssertTrue(tracker.up(at: CGPoint(x: 100, y: 104), time: t0.addingTimeInterval(0.1)), "exactly 4 pt still clicks")
    }

    func testALongPressOrAPressOffTheTextIsNoClick() {
        var tracker = SubtitleClickTracker()
        tracker.down(at: .zero, time: t0, onText: true)
        XCTAssertFalse(tracker.up(at: .zero, time: t0.addingTimeInterval(0.6)))
        tracker.down(at: .zero, time: t0, onText: false)
        XCTAssertFalse(tracker.up(at: .zero, time: t0.addingTimeInterval(0.1)))
        tracker.down(at: .zero, time: t0, onText: true)
        tracker.cancel()
        XCTAssertFalse(tracker.up(at: .zero, time: t0.addingTimeInterval(0.1)), "cancelled (the panel's drag began)")
        tracker.down(at: .zero, time: t0, onText: true)
        XCTAssertFalse(tracker.up(at: .zero, time: t0.addingTimeInterval(-1)), "a clock that went back is no click")
    }

    func testIslandTapOpensUnlessTheMainWindowIsAway() {
        XCTAssertEqual(IslandTapOutcome.forTap(isOpen: false, clickThrough: false, mainWindowAway: false), .open)
        XCTAssertEqual(IslandTapOutcome.forTap(isOpen: false, clickThrough: false, mainWindowAway: true), .returnToMeeting)
        XCTAssertEqual(IslandTapOutcome.forTap(isOpen: true, clickThrough: false, mainWindowAway: true), .none)
        XCTAssertEqual(IslandTapOutcome.forTap(isOpen: false, clickThrough: true, mainWindowAway: true), .none)
    }

    func testSubtitlesClickedWireShape() {
        let event = IslandAction.subtitlesClicked.event
        XCTAssertEqual(event as NSDictionary, ["event": "island.action", "action": "subtitlesClicked"] as NSDictionary)
        XCTAssertEqual(IslandAction(event: event), .subtitlesClicked)
        XCTAssertTrue(IslandAction.subtitlesClicked.isShellLocal, "Electron decides; never the page's")
    }

    func testMainWindowAwayIsAStrictOptionalBoolean() throws {
        XCTAssertEqual(try IslandConfig(json: ["visible": true, "mainWindowAway": true]).mainWindowAway, true)
        XCTAssertEqual(try IslandConfig(json: ["visible": true, "mainWindowAway": false]).mainWindowAway, false)
        XCTAssertNil(try IslandConfig(json: ["visible": true]).mainWindowAway)
        XCTAssertNil(try IslandConfig(json: ["visible": true, "mainWindowAway": "yes"]).mainWindowAway)
        XCTAssertNil(try IslandConfig(json: ["visible": true, "mainWindowAway": 1]).mainWindowAway)
    }

    func testCapabilityName() {
        XCTAssertEqual(HelperCapability.captionTapReturn, "captionTapReturn")
    }
}
