import Foundation
@testable import LunaAudioCore
import XCTest

/// 第21条 最小化会议 → 会议小窗: wire models, visibility, view model (microphone states, 全体禁言) and geometry.
final class MeetingMiniTests: XCTestCase {
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")

    private func meeting(_ microphone: MeetingMicrophone? = .on, status: IslandStatus = .recording, code: String? = "016 002 852",
                         speaking: Bool = false, elapsedMs: Int = 754_000) -> CaptionSnapshot {
        CaptionSnapshot(sessionId: "m", status: status, elapsedMs: elapsedMs, display: .translation, kind: .meeting,
                        microphone: microphone, meetingCode: code, speaking: speaking)
    }

    // MARK: wire

    func testFixtureMatchesTheShell() throws {
        let data = try Data(contentsOf: fixtures.appendingPathComponent("meeting-mini.json"))
        let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        let config = try IslandConfig(json: ["visible": false, "mainWindowAway": true, "meetingMini": try XCTUnwrap(fixture["config"])])
        XCTAssertEqual(config.mainWindowAway, true)
        XCTAssertEqual(config.meetingMini, MeetingMiniConfig(enabled: true, placement: SubtitlePlacement(
            lastDisplayId: 69_733_378, positions: [69_733_378: SubtitlePosition(x: 0.25, y: 0.75)])))

        let moved = try XCTUnwrap(fixture["moved"] as? [String: Any])
        let action = try XCTUnwrap(IslandAction(event: moved))
        XCTAssertEqual(action, .meetingMiniMoved(displayId: 69_733_378, x: 0.25, y: 0.75))
        XCTAssertTrue(action.isShellLocal, "Electron saves it; the page never sees it")
        let wire = try JSONSerialization.data(withJSONObject: action.event)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: wire) as? NSDictionary, moved as NSDictionary)

        let snapshot = try CaptionSnapshot(json: try XCTUnwrap(fixture["snapshot"]))
        XCTAssertEqual(snapshot.meetingCode, "016 002 852")
        XCTAssertTrue(snapshot.speaking)
        XCTAssertTrue(snapshot.meetingLive, "paused = my microphone closed; the meeting goes on")
    }

    func testConfigAndSnapshotFieldsAreLenient() throws {
        XCTAssertNil(try IslandConfig(json: ["visible": true]).meetingMini, "absent keeps the current one")
        XCTAssertNil(try IslandConfig(json: ["visible": true, "meetingMini": ["enabled": 1]]).meetingMini, "strict boolean")
        XCTAssertNil(try IslandConfig(json: ["visible": true, "meetingMini": "on"]).meetingMini)
        XCTAssertEqual(try IslandConfig(json: ["visible": true, "meetingMini": ["enabled": false]]).meetingMini, MeetingMiniConfig(enabled: false))
        // Meeting only, trimmed and capped; speaking is a strict boolean.
        let solo = try CaptionSnapshot(json: ["sessionId": "s", "status": "recording", "meetingCode": "123", "speaking": true])
        XCTAssertNil(solo.meetingCode)
        XCTAssertFalse(solo.speaking)
        let long = try CaptionSnapshot(json: ["kind": "meeting", "status": "recording", "meetingCode": "  " + String(repeating: "1", count: 80), "speaking": 1])
        XCTAssertEqual(long.meetingCode?.count, CaptionSnapshot.maxMeetingCodeLength)
        XCTAssertFalse(long.speaking)
        XCTAssertNil(try CaptionSnapshot(json: ["kind": "meeting", "meetingCode": "   "]).meetingCode)
        XCTAssertNil(IslandAction(event: ["event": "island.action", "action": "meetingMiniMoved", "displayId": -1, "x": 0, "y": 0]))
        XCTAssertEqual(IslandAction(event: ["event": "island.action", "action": "meetingMiniMoved", "displayId": 2, "x": 3, "y": -1]),
                       .meetingMiniMoved(displayId: 2, x: 1, y: 0))
    }

    // MARK: visibility

    func testShownOnlyForALiveMeetingWhileTheWindowIsAway() {
        XCTAssertTrue(MeetingMiniVisibility.shouldShow(enabled: true, mainWindowAway: true, snapshot: meeting()))
        XCTAssertTrue(MeetingMiniVisibility.shouldShow(enabled: true, mainWindowAway: true, snapshot: meeting(.off, status: .paused)))
        XCTAssertFalse(MeetingMiniVisibility.shouldShow(enabled: true, mainWindowAway: false, snapshot: meeting()), "restored")
        XCTAssertFalse(MeetingMiniVisibility.shouldShow(enabled: false, mainWindowAway: true, snapshot: meeting()), "older shell / disabled")
        XCTAssertFalse(MeetingMiniVisibility.shouldShow(enabled: true, mainWindowAway: true, snapshot: meeting(status: .finished)), "meeting over")
        XCTAssertFalse(MeetingMiniVisibility.shouldShow(enabled: true, mainWindowAway: true,
                                                        snapshot: CaptionSnapshot(sessionId: "s", status: .recording)), "not a meeting")
    }

    // MARK: view model

    func testMicrophoneStatesAndActionsRespectTheHostLock() {
        let now = Date(timeIntervalSince1970: 1000)
        func vm(_ snapshot: CaptionSnapshot, speaking: Bool = false, locale: UILocale = .zhHans) -> MeetingMiniViewModel? {
            MeetingMiniViewModel.make(snapshot: snapshot, receivedAt: now, now: now, speaking: speaking, locale: locale)
        }
        XCTAssertEqual(vm(meeting(.on), speaking: true)?.mic, .speaking)
        XCTAssertEqual(vm(meeting(.on), speaking: true)?.micLabel, "正在说话")
        XCTAssertEqual(vm(meeting(.on))?.micLabel, "已开麦")
        XCTAssertEqual(vm(meeting(.off, status: .paused))?.micLabel, "已闭麦")
        XCTAssertEqual(vm(meeting(.off), speaking: true)?.mic, .muted, "a closed microphone never reads 正在说话")
        // Closing goes through pause, opening through resume (the page turns resume into 举手 under 全体禁言).
        XCTAssertEqual(vm(meeting(.on), speaking: true)?.micAction, .pause)
        XCTAssertEqual(vm(meeting(.on))?.micAction, .pause)
        XCTAssertEqual(vm(meeting(.off))?.micAction, .resume)
        XCTAssertEqual(vm(meeting(.locked))?.micAction, .resume)
        XCTAssertEqual(vm(meeting(.locked))?.micHelp, "全体禁言中，举手申请发言")
        XCTAssertNil(vm(meeting(.requested))?.micAction, "a pending hand is never withdrawn from the card")
        XCTAssertEqual(vm(meeting(.requested))?.micEnabled, false)
        // An older page without the microphone field: derived from the status.
        XCTAssertEqual(vm(meeting(nil, status: .paused))?.mic, .muted)
        // Code, timer and the other labels.
        let full = vm(meeting(.on))
        XCTAssertEqual(full?.code, "016 002 852")
        XCTAssertEqual(full?.elapsed, "12:34")
        XCTAssertEqual(full?.returnLabel, "返回会议")
        XCTAssertEqual(full?.leaveLabel, "离开")
        XCTAssertEqual(vm(meeting(.on), locale: .en)?.leaveLabel, "Leave")
        XCTAssertEqual(vm(meeting(.on), speaking: true, locale: .en)?.micLabel, "Speaking")
        XCTAssertNil(vm(meeting(.on, status: .finished)))
        // The timer runs between snapshots, also with my microphone closed.
        let later = MeetingMiniViewModel.make(snapshot: meeting(.off, status: .paused), receivedAt: now, now: now.addingTimeInterval(6), speaking: false)
        XCTAssertEqual(later?.elapsed, "12:40")
    }

    func testSpeakingIsHeldBriefly() {
        var speech = MeetingMiniSpeech()
        let t0 = Date(timeIntervalSince1970: 0)
        speech.observe(meeting(.on, speaking: true), now: t0)
        speech.observe(meeting(.on, speaking: false), now: t0.addingTimeInterval(0.2))
        XCTAssertTrue(speech.isSpeaking(now: t0.addingTimeInterval(0.5)))
        XCTAssertFalse(speech.isSpeaking(now: t0.addingTimeInterval(1.2)))
        speech.observe(meeting(.on, speaking: true), now: t0.addingTimeInterval(2))
        speech.observe(meeting(.off, status: .paused), now: t0.addingTimeInterval(2.1))
        XCTAssertFalse(speech.isSpeaking(now: t0.addingTimeInterval(2.2)), "closing the microphone ends it at once")
    }

    func testEveryLabelIsTranslated() {
        for mic in MeetingMiniMic.allCases {
            XCTAssertNotNil(Strings.table[mic.label], mic.label)
            XCTAssertNotNil(Strings.table[mic.help], mic.help)
        }
        for key in ["返回会议", "离开", "离开会议（会先在主窗口确认）", "会议小窗"] { XCTAssertNotNil(Strings.table[key], key) }
    }

    // MARK: geometry

    func testDefaultSpotIsTopRightBelowTheMenuBar() {
        let visible = CGRect(x: 0, y: 70, width: 1512, height: 875) // menu bar above, Dock below
        let origin = MeetingMiniLayout.defaultOrigin(in: visible)
        XCTAssertEqual(origin, CGPoint(x: 1512 - 16 - 240, y: 945 - 16 - 88))
        XCTAssertEqual(MeetingMiniLayout.size, CGSize(width: 240, height: 88))
        // Secondary display to the left with a negative origin.
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1055)
        XCTAssertEqual(MeetingMiniLayout.defaultOrigin(in: left), CGPoint(x: -16 - 240, y: 1055 - 16 - 88))
        // 第22条: the top island at 右上 → the card's default spot is top-left (never on top of the island card).
        XCTAssertEqual(MeetingMiniLayout.defaultOrigin(in: left, islandPlacement: .topRight), CGPoint(x: -1920 + 16, y: 1055 - 16 - 88))
        XCTAssertEqual(MeetingMiniLayout.defaultOrigin(in: left, islandPlacement: .topLeft), MeetingMiniLayout.defaultOrigin(in: left))
    }

    func testClampKeepsTheCardOnScreenAndPositionsRoundTrip() {
        let visible = CGRect(x: 100, y: 50, width: 1000, height: 600)
        XCTAssertEqual(MeetingMiniLayout.clamp(CGPoint(x: -500, y: 5000), in: visible), CGPoint(x: 100, y: 650 - 88))
        XCTAssertEqual(MeetingMiniLayout.clamp(CGPoint(x: 5000, y: -5), in: visible), CGPoint(x: 1100 - 240, y: 50))
        let origin = CGPoint(x: 480, y: 300)
        let position = MeetingMiniLayout.position(for: origin, in: visible)
        XCTAssertEqual(position.x, 0.5, accuracy: 0.001)
        XCTAssertEqual(position.y, 0.488, accuracy: 0.001)
        let back = MeetingMiniLayout.origin(for: position, in: visible)
        XCTAssertEqual(back.x, origin.x, accuracy: 1)
        XCTAssertEqual(back.y, origin.y, accuracy: 1)
        // The same normalized spot on a larger screen keeps its relative place and stays fully visible.
        let big = CGRect(x: 0, y: 0, width: 3000, height: 1600)
        let corner = MeetingMiniLayout.origin(for: SubtitlePosition(x: 1, y: 1), in: big)
        XCTAssertEqual(corner, CGPoint(x: 3000 - 240, y: 1600 - 88))
        // A frame smaller than the card pins it to the top-left.
        XCTAssertEqual(MeetingMiniLayout.clamp(CGPoint(x: 50, y: 50), in: CGRect(x: 0, y: 0, width: 100, height: 50)), CGPoint(x: 0, y: -38))
    }

    func testDisplayChoiceAndPerDisplayPositions() {
        let main = MeetingMiniScreen(id: 1, visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875))
        let side = MeetingMiniScreen(id: 2, visibleFrame: CGRect(x: 1440, y: 0, width: 1920, height: 1055))
        // Never dragged: the main window's display, default spot.
        let first = MeetingMiniLayout.frame(placement: SubtitlePlacement(), preferredDisplayId: 2, screens: [main, side])
        XCTAssertEqual(first?.displayId, 2)
        XCTAssertEqual(first?.frame.origin, MeetingMiniLayout.defaultOrigin(in: side.visibleFrame))
        // Dragged to the main display: that display and its spot win over the main window's display.
        var placement = SubtitlePlacement()
        placement.record(displayId: 1, SubtitlePosition(x: 0, y: 0))
        let saved = MeetingMiniLayout.frame(placement: placement, preferredDisplayId: 2, screens: [main, side])
        XCTAssertEqual(saved?.displayId, 1)
        XCTAssertEqual(saved?.frame.origin, .zero)
        // The last display was unplugged: the main window's display, its own saved spot if any.
        let unplugged = MeetingMiniLayout.frame(placement: placement, preferredDisplayId: 2, screens: [side])
        XCTAssertEqual(unplugged?.displayId, 2)
        XCTAssertNil(MeetingMiniLayout.frame(placement: placement, preferredDisplayId: nil, screens: []))
        // Which display a dragged card belongs to: under its centre, else the nearest.
        XCTAssertEqual(MeetingMiniLayout.screen(for: CGRect(x: 1500, y: 100, width: 240, height: 88), screens: [main, side])?.id, 2)
        XCTAssertEqual(MeetingMiniLayout.screen(for: CGRect(x: 100, y: 2000, width: 240, height: 88), screens: [main, side])?.id, 1)
    }
}
