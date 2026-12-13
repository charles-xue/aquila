import Foundation
@testable import LunaAudioCore
import XCTest

final class IslandParsingTests: XCTestCase {
    private func parse(_ json: String) throws -> ControlCommand {
        try ControlParser.parse(Data(json.utf8)).command
    }

    func testDecodesFullSnapshot() throws {
        let command = try parse("""
        {"cmd":"island.update","id":3,"snapshot":{"sessionId":"s1","status":"recording","elapsedMs":61500,
         "display":"translation","ttsEnabled":true,"rows":[
          {"id":"a","source":"Hello","translation":"你好","sourceDone":true,"translationDone":true,"origin":"system"},
          {"id":"b","source":"广告","translation":"Ad","sourceDone":true,"translationDone":false,"origin":"microphone","synthetic":true}]}}
        """)
        XCTAssertEqual(command, .islandUpdate(CaptionSnapshot(
            sessionId: "s1", status: .recording, elapsedMs: 61500, display: .translation, ttsEnabled: true,
            rows: [
                CaptionRow(id: "a", source: "Hello", translation: "你好", sourceDone: true, translationDone: true, origin: .system),
                CaptionRow(id: "b", source: "广告", translation: "Ad", sourceDone: true, translationDone: false,
                           origin: .microphone, synthetic: true),
            ]
        )))
    }

    func testSnapshotIsLenientAndKeepsNewestSixRows() throws {
        let rows = (0 ..< 9).map { #"{"id":\#($0),"source":"s\#($0)"}"# }.joined(separator: ",")
        let command = try parse(#"{"cmd":"island.update","snapshot":{"status":"warp","display":"emoji","elapsedMs":-5,"rows":[\#(rows),{"source":"no id"},7]}}"#)
        guard case let .islandUpdate(snapshot) = command else { return XCTFail("\(command)") }
        XCTAssertEqual(snapshot.status, .idle, "unknown status falls back")
        XCTAssertEqual(snapshot.display, .bilingual, "unknown display falls back")
        XCTAssertEqual(snapshot.elapsedMs, 0)
        XCTAssertEqual(snapshot.rows.map(\.id), ["3", "4", "5", "6", "7", "8"], "numeric ids accepted, newest 6 kept, junk skipped")
        XCTAssertNil(snapshot.rows[0].origin)
        XCTAssertFalse(snapshot.rows[0].synthetic)
    }

    func testIslandUpdateNeedsSnapshotObject() {
        XCTAssertThrowsError(try parse(#"{"cmd":"island.update"}"#)) { XCTAssertEqual(($0 as? ControlParseError)?.code, "bad_command") }
        XCTAssertThrowsError(try parse(#"{"cmd":"island.update","snapshot":[1]}"#))
    }

    func testIslandConfig() throws {
        XCTAssertEqual(try parse(#"{"cmd":"island.config","visible":true}"#), .islandConfig(IslandConfig(visible: true)))
        XCTAssertEqual(try parse(#"{"cmd":"island.config","visible":false,"clickThrough":true,"fontScale":1.25,"display":"source"}"#),
                       .islandConfig(IslandConfig(visible: false, clickThrough: true, fontScale: 1.25, display: .source)))
        guard case let .islandConfig(big) = try parse(#"{"cmd":"island.config","visible":true,"fontScale":9}"#) else { return XCTFail() }
        XCTAssertEqual(big.fontScale, IslandConfig.fontScaleRange.upperBound, "fontScale is clamped")
        XCTAssertThrowsError(try parse(#"{"cmd":"island.config"}"#), "visible is required")
        XCTAssertThrowsError(try parse(#"{"cmd":"island.config","visible":true,"display":"subtitles"}"#))
        XCTAssertThrowsError(try parse(#"{"cmd":"island.config","visible":true,"fontScale":0}"#))

        // Bottom subtitles: newer fields are lenient.
        guard case let .islandConfig(both) = try parse(#"{"cmd":"island.config","visible":true,"surface":"both"}"#) else { return XCTFail() }
        XCTAssertEqual(both.surface, .both)
        XCTAssertNil(both.subtitles)
        guard case let .islandConfig(pip) = try parse(#"{"cmd":"island.config","visible":true,"surface":"pip"}"#) else { return XCTFail() }
        XCTAssertNil(pip.surface, "unknown surface is ignored, not an error")
        guard case let .islandConfig(numeric) = try parse(#"{"cmd":"island.config","visible":true,"surface":3}"#) else { return XCTFail() }
        XCTAssertNil(numeric.surface)
        guard case let .islandConfig(full) = try parse(#"""
        {"cmd":"island.config","visible":false,"surface":"subtitles","subtitles":{"backdrop":true,"locked":false,"fontScale":1.3,
         "preferredDisplayId":7,"preview":true,"placement":{"lastDisplayId":7,"positions":[{"displayId":7,"x":0.4,"y":0.1}]}}}
        """#) else { return XCTFail() }
        XCTAssertEqual(full.subtitles, SubtitleConfig(
            backdrop: true, locked: false, fontScale: 1.3, preferredDisplayId: 7, preview: true,
            placement: SubtitlePlacement(lastDisplayId: 7, positions: [7: SubtitlePosition(x: 0.4, y: 0.1)])
        ))
        guard case let .islandConfig(junk) = try parse(#"{"cmd":"island.config","visible":true,"subtitles":"x"}"#) else { return XCTFail() }
        XCTAssertNil(junk.subtitles, "a non-object subtitles is ignored, not an error")
    }

    func testCaptionRowSpeaker() throws {
        func row(_ speaker: Any?) -> CaptionRow? {
            var dict: [String: Any] = ["id": "a", "source": "x"]
            if let speaker { dict["speaker"] = speaker }
            return CaptionRow(json: dict)
        }
        XCTAssertEqual(row("  王经理 \n")?.speaker, "王经理")
        XCTAssertEqual(row(String(repeating: "名", count: 80))?.speaker?.count, 64)
        XCTAssertNil(row("   ")?.speaker)
        XCTAssertNil(row(nil)?.speaker)
        XCTAssertNil(row(42)?.speaker, "a non-string speaker is dropped")
        XCTAssertEqual(CaptionRow(id: "b", source: "", translation: "", sourceDone: false, translationDone: false, speaker: " 李 ").speaker, "李")
    }

    func testContractFixtures() throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
        let configData = try Data(contentsOf: fixtures.appendingPathComponent("island-config-subtitles.json"))
        guard case let .islandConfig(config) = try ControlParser.parse(configData).command else { return XCTFail() }
        XCTAssertTrue(config.visible)
        XCTAssertEqual(config.surface, .both)
        XCTAssertEqual(config.display, .bilingual)
        let subtitles = try XCTUnwrap(config.subtitles)
        XCTAssertEqual(subtitles.fontScale, 1.2)
        XCTAssertEqual(subtitles.backdrop, false)
        XCTAssertEqual(subtitles.locked, false)
        XCTAssertEqual(subtitles.alignment, .left)
        XCTAssertEqual(subtitles.maxLines, 3)
        XCTAssertEqual(subtitles.width, .wide)
        XCTAssertEqual(subtitles.backdropOpacity, 0.6)
        XCTAssertEqual(subtitles.preferredDisplayId, 69_733_378)
        XCTAssertFalse(subtitles.preview)
        XCTAssertEqual(subtitles.placement?.lastDisplayId, 69_733_378)
        XCTAssertEqual(subtitles.placement?.positions.count, 2)
        XCTAssertEqual(subtitles.placement?.positions[2], SubtitlePosition(x: 0.25, y: 0.5))
        XCTAssertEqual(subtitles.placement?.positions[69_733_378], SubtitlePosition(x: 0.5, y: 0.0877))

        let actionsData = try Data(contentsOf: fixtures.appendingPathComponent("subtitle-actions.json"))
        let entries = try XCTUnwrap(JSONSerialization.jsonObject(with: actionsData) as? [[String: Any]])
        XCTAssertEqual(entries.count, 9)
        for entry in entries {
            let action = try XCTUnwrap(IslandAction(event: entry), "\(entry)")
            let wire = try JSONSerialization.data(withJSONObject: action.event)
            let back = try XCTUnwrap(JSONSerialization.jsonObject(with: wire) as? NSDictionary)
            XCTAssertEqual(back, entry as NSDictionary, "\(action.name) re-encodes to the fixture entry")
        }
    }

    func testActionEventsRoundTrip() throws {
        let all: [IslandAction] = [.pause, .resume, .stop, .toggleTts, .openMain,
                                   .setDisplay(.source), .setDisplay(.translation), .setDisplay(.bilingual)]
        for action in all {
            let wire = try JSONSerialization.data(withJSONObject: action.event)
            let back = try XCTUnwrap(JSONSerialization.jsonObject(with: wire) as? [String: Any])
            XCTAssertEqual(back["event"] as? String, "island.action")
            XCTAssertEqual(IslandAction(event: back), action)
        }
        XCTAssertEqual(IslandAction.setDisplay(.translation).event["display"] as? String, "translation")
        XCTAssertNil(IslandAction.pause.event["display"], "display only accompanies setDisplay")
        XCTAssertEqual(IslandAction.toggleTts.event["action"] as? String, "toggleTts")

        let subtitleActions: [IslandAction] = [
            .subtitlesClose, .subtitlesMoved(displayId: 69_733_378, x: 0.5, y: 0.0877),
            .subtitlesPositionReset(displayId: 2, lastDisplayId: nil), .subtitlesPositionReset(displayId: 2, lastDisplayId: 2),
            .subtitlesFontScaleChanged(1.3), .subtitlesBackdropChanged(true), .subtitlesLockChanged(true),
            .subtitlesLockChanged(false),
        ]
        for action in subtitleActions {
            let wire = try JSONSerialization.data(withJSONObject: action.event)
            let back = try XCTUnwrap(JSONSerialization.jsonObject(with: wire) as? [String: Any])
            XCTAssertEqual(IslandAction(event: back), action, "\(action)")
        }
        let reset = IslandAction.subtitlesPositionReset(displayId: 2, lastDisplayId: nil).event
        XCTAssertTrue(reset["lastDisplayId"] is NSNull, "lastDisplayId key is always present")

        func decode(_ json: String) -> IslandAction? {
            (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]).flatMap { IslandAction(event: $0) }
        }
        XCTAssertNil(decode(#"{"event":"island.action","action":"subtitlesMoved","x":0.5,"y":0.5}"#), "displayId required")
        for bad in ["-1", "1.5", "4294967296", "true", "\"7\""] {
            XCTAssertNil(decode(#"{"event":"island.action","action":"subtitlesMoved","displayId":\#(bad),"x":0.5,"y":0.5}"#), bad)
        }
        XCTAssertEqual(decode(#"{"event":"island.action","action":"subtitlesMoved","displayId":4294967295,"x":2,"y":-1}"#),
                       .subtitlesMoved(displayId: UInt32.max, x: 1, y: 0), "x/y are clamped")
        XCTAssertNil(decode(#"{"event":"island.action","action":"subtitlesMoved","displayId":1,"x":"a","y":0.5}"#))
        XCTAssertNil(decode(#"{"event":"island.action","action":"subtitlesFontScaleChanged","fontScale":"big"}"#))
        XCTAssertNil(decode(#"{"event":"island.action","action":"subtitlesFontScaleChanged","fontScale":true}"#))
        XCTAssertNil(decode(#"{"event":"island.action","action":"subtitlesFontScaleChanged","fontScale":0}"#))
        XCTAssertEqual(decode(#"{"event":"island.action","action":"subtitlesFontScaleChanged","fontScale":9}"#), .subtitlesFontScaleChanged(1.6))
        XCTAssertNil(decode(#"{"event":"island.action","action":"subtitlesBackdropChanged"}"#))
        XCTAssertNil(decode(#"{"event":"island.action","action":"subtitlesBackdropChanged","backdrop":1}"#))
        XCTAssertNil(decode(#"{"event":"island.action","action":"subtitlesLockChanged","locked":"yes"}"#))
        XCTAssertNil(decode(#"{"event":"island.action","action":"subtitlesPositionReset","displayId":2}"#), "lastDisplayId key required")
        XCTAssertNil(decode(#"{"event":"island.action","action":"subtitlesPositionReset","displayId":2,"lastDisplayId":-3}"#))
    }
}

extension IslandParsingTests {
    // 2026-11 desktop issue pool contract (#6 #9 #10, D7 D8): every new field is optional and lenient.
    func testIslandConfigHoldPinWidth() throws {
        guard case let .islandConfig(plain) = try parse(#"{"cmd":"island.config","visible":true}"#) else { return XCTFail() }
        XCTAssertNil(plain.previewHold)
        XCTAssertNil(plain.pinned)
        XCTAssertNil(plain.width)
        guard case let .islandConfig(all) = try parse(#"{"cmd":"island.config","visible":false,"previewHold":true,"pinned":true,"width":"narrow"}"#)
        else { return XCTFail() }
        XCTAssertEqual(all, IslandConfig(visible: false, previewHold: true, pinned: true, width: .narrow))
        // Strict booleans and known presets only: anything else is ignored, never an error.
        guard case let .islandConfig(junk) = try parse(#"{"cmd":"island.config","visible":true,"previewHold":1,"pinned":"yes","width":"huge"}"#)
        else { return XCTFail() }
        XCTAssertNil(junk.previewHold)
        XCTAssertNil(junk.pinned)
        XCTAssertNil(junk.width)
        XCTAssertEqual(IslandWidth.standard.factor, 1.0)
        XCTAssertLessThan(IslandWidth.narrow.factor, 1.0)
        XCTAssertGreaterThan(IslandWidth.wide.factor, 1.0)
    }

    func testIslandActionsOfTheIssuePool() throws {
        let all: [IslandAction] = [.hide, .useSubtitles, .pin, .unpin, .islandWidthChanged(.wide), .subtitlesOpacityChanged(0.75)]
        for action in all {
            let wire = try JSONSerialization.data(withJSONObject: action.event)
            let back = try XCTUnwrap(JSONSerialization.jsonObject(with: wire) as? [String: Any])
            XCTAssertEqual(IslandAction(event: back), action, "\(action)")
        }
        XCTAssertEqual(all.filter(\.isShellLocal).map(\.name), ["hide", "useSubtitles", "pin", "unpin", "islandWidthChanged"])
        XCTAssertFalse(IslandAction.subtitlesOpacityChanged(1).isShellLocal)
        XCTAssertFalse(IslandAction.pause.isShellLocal)

        func decode(_ json: String) -> IslandAction? {
            (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]).flatMap { IslandAction(event: $0) }
        }
        XCTAssertEqual(decode(#"{"event":"island.action","action":"subtitlesOpacityChanged","opacity":0.1}"#), .subtitlesOpacityChanged(0.3), "clamped")
        XCTAssertEqual(decode(#"{"event":"island.action","action":"subtitlesOpacityChanged","opacity":3}"#), .subtitlesOpacityChanged(1))
        XCTAssertNil(decode(#"{"event":"island.action","action":"subtitlesOpacityChanged","opacity":true}"#))
        XCTAssertNil(decode(#"{"event":"island.action","action":"subtitlesOpacityChanged"}"#))
        XCTAssertNil(decode(#"{"event":"island.action","action":"islandWidthChanged","width":"huge"}"#))
        XCTAssertNil(decode(#"{"event":"island.action","action":"collapse"}"#), "collapse / mini are deferred (D9)")
        // #10 方案 7: no fields; handled with the subtitle actions (Electron saves moveHintSeen), never the page's.
        XCTAssertEqual(decode(#"{"event":"island.action","action":"subtitlesMoveHintSeen"}"#), .subtitlesMoveHintSeen)
        XCTAssertEqual(IslandAction.subtitlesMoveHintSeen.event as NSDictionary, ["event": "island.action", "action": "subtitlesMoveHintSeen"] as NSDictionary)
        XCTAssertFalse(IslandAction.subtitlesMoveHintSeen.isShellLocal)
    }

    func testIssuePoolContractFixtures() throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
        let configData = try Data(contentsOf: fixtures.appendingPathComponent("island-config-2026-11.json"))
        guard case let .islandConfig(config) = try ControlParser.parse(configData).command else { return XCTFail() }
        XCTAssertEqual(config.previewHold, true)
        XCTAssertEqual(config.pinned, false)
        XCTAssertEqual(config.width, .wide)
        XCTAssertEqual(config.surface, .both)
        let subtitles = try XCTUnwrap(config.subtitles)
        XCTAssertEqual(subtitles.opacity, 0.75)
        XCTAssertEqual(subtitles.moveHint, true)
        XCTAssertEqual(subtitles.placement?.positions[69_733_378], SubtitlePosition(x: 0.5, y: 1))

        let actionsData = try Data(contentsOf: fixtures.appendingPathComponent("island-actions-2026-11.json"))
        let entries = try XCTUnwrap(JSONSerialization.jsonObject(with: actionsData) as? [[String: Any]])
        XCTAssertEqual(entries.count, 7)
        for entry in entries {
            let action = try XCTUnwrap(IslandAction(event: entry), "\(entry)")
            let wire = try JSONSerialization.data(withJSONObject: action.event)
            let back = try XCTUnwrap(JSONSerialization.jsonObject(with: wire) as? NSDictionary)
            XCTAssertEqual(back, entry as NSDictionary, "\(action.name) re-encodes to the fixture entry")
        }
    }

    func testSystemQuitEventAndCapabilityNames() {
        XCTAssertEqual(JSONLine.string(HelperEventMessage.systemQuit), #"{"event":"systemQuit"}"#)
        XCTAssertEqual(JSONLine.string(HelperEventMessage.systemQuit(reason: nil)), #"{"event":"systemQuit"}"#)
        XCTAssertEqual(HelperEventMessage.systemQuit(reason: "logout") as NSDictionary, ["event": "systemQuit", "reason": "logout"] as NSDictionary)
        let code = HelperEventMessage.fourCharCode
        XCTAssertEqual(HelperEventMessage.systemQuitReason(fourCharCode: code("logo")), "logout")
        XCTAssertEqual(HelperEventMessage.systemQuitReason(fourCharCode: code("rlgo")), "logout")
        XCTAssertEqual(HelperEventMessage.systemQuitReason(fourCharCode: code("rrst")), "restart")
        XCTAssertEqual(HelperEventMessage.systemQuitReason(fourCharCode: code("rest")), "restart")
        XCTAssertEqual(HelperEventMessage.systemQuitReason(fourCharCode: code("rsdn")), "shutdown")
        XCTAssertEqual(HelperEventMessage.systemQuitReason(fourCharCode: code("shut")), "shutdown")
        XCTAssertNil(HelperEventMessage.systemQuitReason(fourCharCode: code("quit")))
        XCTAssertNil(HelperEventMessage.systemQuitReason(fourCharCode: nil))
        XCTAssertEqual(code("why?"), 0x7768_793F)
        XCTAssertEqual(HelperEventMessage.watchdogAbort(stalledSeconds: 8) as NSDictionary, ["event": "watchdogAbort", "stalledSeconds": 8] as NSDictionary)
        XCTAssertEqual([HelperCapability.captionPreviewHold, HelperCapability.subtitleOpacity, HelperCapability.islandPin, HelperCapability.islandWidth],
                       ["captionPreviewHold", "subtitleOpacity", "islandPin", "islandWidth"])
    }
}

final class CaptionPresentationTests: XCTestCase {
    private let rows = [
        CaptionRow(id: "1", source: "Hello", translation: "你好", sourceDone: true, translationDone: true),
        CaptionRow(id: "2", source: "How are", translation: "", sourceDone: false, translationDone: false),
    ]

    func testStripFollowsDisplayMode() {
        XCTAssertEqual(CaptionPresentation.stripLines(rows: rows, display: .source),
                       [CaptionLine(text: "How are", role: .primary, done: false)])
        // The newest row has no translation yet: the previous translation stays up.
        XCTAssertEqual(CaptionPresentation.stripLines(rows: rows, display: .translation),
                       [CaptionLine(text: "你好", role: .primary, done: true)])
        // 第20条: no translation yet → a 「翻译中…」 placeholder keeps 双语 two lines.
        XCTAssertEqual(CaptionPresentation.stripLines(rows: rows, display: .bilingual),
                       [CaptionLine(text: "How are", role: .secondary, done: false),
                        CaptionLine(text: CaptionPresentation.translationPending, role: .pending, done: false)])
        XCTAssertEqual(CaptionPresentation.stripLines(rows: rows, display: .bilingual, locale: .en).last?.text,
                       CaptionPresentation.translationPending(.en))
        // A finished row that never got a translation stays one line.
        let untranslated = CaptionRow(id: "3", source: "嗯", translation: "", sourceDone: true, translationDone: true)
        XCTAssertEqual(CaptionPresentation.stripLines(rows: rows + [untranslated], display: .bilingual),
                       [CaptionLine(text: "嗯", role: .secondary, done: true)])
        XCTAssertEqual(CaptionPresentation.stripLines(rows: Array(rows.prefix(1)), display: .bilingual),
                       [CaptionLine(text: "Hello", role: .secondary, done: true), CaptionLine(text: "你好", role: .primary, done: true)])
        XCTAssertEqual(CaptionPresentation.stripLines(rows: [], display: .bilingual), [])
    }

    func testCardLines() {
        XCTAssertEqual(CaptionPresentation.cardLines(rows[1], display: .translation),
                       [CaptionLine(text: CaptionPresentation.translationPending, role: .pending, done: false)])
        XCTAssertEqual(CaptionPresentation.cardLines(rows[0], display: .bilingual).map(\.role), [.secondary, .primary])
        XCTAssertEqual(CaptionPresentation.cardLines(rows[0], display: .source).map(\.text), ["Hello"])
        // A finished row that never got a translation shows no placeholder.
        let untranslated = CaptionRow(id: "3", source: "嗯", translation: "", sourceDone: true, translationDone: true)
        XCTAssertEqual(CaptionPresentation.cardLines(untranslated, display: .translation), [])
        XCTAssertEqual(CaptionPresentation.cardLines(untranslated, display: .bilingual).count, 1)
    }

    func testElapsed() {
        XCTAssertEqual(CaptionPresentation.formatElapsed(ms: 0), "00:00")
        XCTAssertEqual(CaptionPresentation.formatElapsed(ms: 61_999), "01:01")
        XCTAssertEqual(CaptionPresentation.formatElapsed(ms: 3_723_000), "1:02:03")
        let t0 = Date(timeIntervalSince1970: 1000)
        XCTAssertEqual(CaptionPresentation.liveElapsedMs(snapshotMs: 5000, receivedAt: t0, now: t0.addingTimeInterval(2.5), status: .recording), 7500)
        XCTAssertEqual(CaptionPresentation.liveElapsedMs(snapshotMs: 5000, receivedAt: t0, now: t0.addingTimeInterval(2.5), status: .paused), 5000)
        // A meeting's timer keeps running while my microphone is closed.
        let meeting = CaptionSnapshot(sessionId: "m", status: .paused, elapsedMs: 5000, kind: .meeting, microphone: .off)
        XCTAssertEqual(CaptionPresentation.liveElapsedMs(meeting, receivedAt: t0, now: t0.addingTimeInterval(2.5)), 7500)
        let solo = CaptionSnapshot(sessionId: "s", status: .paused, elapsedMs: 5000)
        XCTAssertEqual(CaptionPresentation.liveElapsedMs(solo, receivedAt: t0, now: t0.addingTimeInterval(2.5)), 5000)
    }

    func testMeetingSnapshotKindAndMicrophone() throws {
        let parse = { (json: String) throws -> ControlCommand in try ControlParser.parse(Data(json.utf8)).command }
        let command = try parse(#"{"cmd":"island.update","snapshot":{"sessionId":"m","status":"paused","elapsedMs":1,"display":"bilingual","ttsEnabled":false,"rows":[],"kind":"meeting","microphone":"locked"}}"#)
        guard case let .islandUpdate(snapshot) = command else { return XCTFail("\(command)") }
        XCTAssertEqual(snapshot.kind, .meeting)
        XCTAssertEqual(snapshot.microphone, .locked)
        XCTAssertTrue(snapshot.meetingLive)
        XCTAssertEqual(snapshot.effectiveMicrophone, .locked)
        // Unknown values are ignored (a newer page never breaks this helper); microphone is meeting-only.
        let odd = try parse(#"{"cmd":"island.update","snapshot":{"status":"recording","rows":[],"kind":"webinar","microphone":"loud"}}"#)
        guard case let .islandUpdate(oddSnapshot) = odd else { return XCTFail("\(odd)") }
        XCTAssertNil(oddSnapshot.kind)
        XCTAssertNil(oddSnapshot.microphone)
        XCTAssertNil(oddSnapshot.effectiveMicrophone)
        XCTAssertNil(CaptionSnapshot(status: .recording, kind: .solo, microphone: .on).microphone)
        // A page without the field: the status says whether the microphone is open.
        XCTAssertEqual(CaptionSnapshot(status: .recording, kind: .meeting).effectiveMicrophone, .on)
        XCTAssertEqual(CaptionSnapshot(status: .paused, kind: .meeting).effectiveMicrophone, .off)
        XCTAssertNil(CaptionSnapshot(status: .finished, kind: .meeting, microphone: .on).effectiveMicrophone, "only while the meeting is live")
        XCTAssertEqual(CaptionPresentation.statusLabel(CaptionSnapshot(status: .paused, kind: .meeting)), "会议中")
        XCTAssertEqual(CaptionPresentation.statusLabel(CaptionSnapshot(status: .paused)), "已暂停")
    }

    func testMeetingMicrophoneCapsuleAndButton() {
        XCTAssertEqual(MeetingMicrophone.allCases.map(\.label), ["已开麦", "已闭麦", "全体禁言中", "已举手"])
        XCTAssertEqual(MeetingMicrophone.allCases.map(\.buttonLabel), ["关麦", "开麦", "举手", "已举手"])
        XCTAssertEqual(MeetingMicrophone.on.action, .pause)
        XCTAssertEqual(MeetingMicrophone.off.action, .resume)
        XCTAssertEqual(MeetingMicrophone.locked.action, .resume, "the page turns resume into 举手 while everyone is muted")
        XCTAssertNil(MeetingMicrophone.requested.action, "nothing while the hand is up")
        XCTAssertEqual(MeetingMicrophone.allCases.map(\.symbol), ["mic.fill", "mic.slash.fill", "hand.raised", "hand.raised.fill"])
    }

    func testMeetingSubtitlesKeepShowingCaptionsWhileMyMicrophoneIsClosed() {
        XCTAssertEqual(SubtitleContent.phase(armed: true, status: .paused, meeting: true), .text)
        XCTAssertEqual(SubtitleContent.phase(armed: true, status: .paused), .paused)
        XCTAssertEqual(SubtitleContent.phase(armed: false, status: .paused, meeting: true), .hidden)
        XCTAssertEqual(SubtitleContent.phase(armed: true, status: .finished, meeting: true), .hidden)
        XCTAssertEqual(SubtitleMetrics.barWidth(meeting: false), SubtitleMetrics.barMinWidth)
        XCTAssertEqual(SubtitleMetrics.barWidth(meeting: true), SubtitleMetrics.barMinWidth + SubtitleMetrics.meetingBarExtraWidth)
    }
}

final class DevicePolicyTests: XCTestCase {
    private let all: Set<String> = ["BuiltInSpeakerDevice", "AirPods", "USBHeadset"]
    private let kinds: [String: OutputListeningKind] = [
        "BuiltInSpeakerDevice": .speakers, "AirPods": .headphones, "USBHeadset": .headphones, "HDMI": .speakers,
    ]
    private let airPods = OutputBinding(uid: "AirPods", kind: .headphones)
    private let speakers = OutputBinding(uid: "BuiltInSpeakerDevice", kind: .speakers)

    private func observe(_ available: Set<String>, _ currentDefault: String?, kinds: [String: OutputListeningKind]? = nil,
                         notAlive: Set<String> = []) -> OutputRouteObservation {
        OutputRouteObservation(available: available, currentDefault: currentDefault, kinds: kinds ?? self.kinds, notAlive: notAlive)
    }

    func testExplicitDeviceIsKeptOrLostNeverReplaced() {
        XCTAssertEqual(OutputRoutePolicy.evaluate(selected: "AirPods", bound: airPods, observed: observe(all, "BuiltInSpeakerDevice")), .keep)
        XCTAssertEqual(OutputRoutePolicy.evaluate(selected: "AirPods", bound: nil, observed: observe(all, "BuiltInSpeakerDevice")), .rebind("AirPods"))
        XCTAssertEqual(OutputRoutePolicy.evaluate(selected: "AirPods", bound: airPods, observed: observe(["BuiltInSpeakerDevice"], "BuiltInSpeakerDevice")),
                       .lost("AirPods"))
        // Explicitly picking the speakers is allowed (the page asked for it).
        XCTAssertEqual(OutputRoutePolicy.evaluate(selected: "BuiltInSpeakerDevice", bound: airPods, observed: observe(all, "AirPods")),
                       .rebind("BuiltInSpeakerDevice"))
    }

    func testFollowDefaultPausesWhenTheDeviceItPlaysOnDisappears() {
        // Headphones were the default at start; they vanish and macOS falls back to the speakers.
        XCTAssertEqual(OutputRoutePolicy.evaluate(selected: nil, bound: airPods, observed: observe(["BuiltInSpeakerDevice", "USBHeadset"], "BuiltInSpeakerDevice")),
                       .lost("AirPods"))
    }

    func testFollowDefaultDefaultMovesToSpeakersBeforeHeadphonesAreRemoved() {
        // CoreAudio may switch the default first and drop the device later:
        // the headphones are still listed, the default is already the speakers.
        // Step 1 (engine restarts on the next chunk): must not move to speakers.
        XCTAssertEqual(OutputRoutePolicy.evaluate(selected: nil, bound: airPods, observed: observe(all, "BuiltInSpeakerDevice")), .lost("AirPods"))
        // Same when only the default notification arrived and the device is no longer alive.
        XCTAssertEqual(OutputRoutePolicy.evaluate(selected: nil, bound: airPods, observed: observe(all, "AirPods", notAlive: ["AirPods"])),
                       .lost("AirPods"))
        // Step 2 (device removed): still lost, never a rebind to the speakers.
        XCTAssertEqual(OutputRoutePolicy.evaluate(selected: nil, bound: airPods, observed: observe(["BuiltInSpeakerDevice"], "BuiltInSpeakerDevice")),
                       .lost("AirPods"))
        // Other room outputs (a display) are no better than the speakers.
        XCTAssertEqual(OutputRoutePolicy.evaluate(selected: nil, bound: airPods, observed: observe(all.union(["HDMI"]), "HDMI")), .lost("AirPods"))
        // An unclassified device we play on is held to the same rule.
        XCTAssertEqual(OutputRoutePolicy.evaluate(selected: nil, bound: OutputBinding(uid: "Virtual", kind: .unknown),
                                                  observed: observe(all.union(["Virtual"]), "BuiltInSpeakerDevice")), .lost("Virtual"))
    }

    func testFollowDefaultTracksDefaultChangesThatCannotLeakIntoTheRoom() {
        // Headphones -> other headphones: follow (not pinned to the startup default).
        XCTAssertEqual(OutputRoutePolicy.evaluate(selected: nil, bound: airPods, observed: observe(all, "USBHeadset")), .rebind("USBHeadset"))
        // Speakers -> headphones or another room output: follow.
        XCTAssertEqual(OutputRoutePolicy.evaluate(selected: nil, bound: speakers, observed: observe(all, "AirPods")), .rebind("AirPods"))
        XCTAssertEqual(OutputRoutePolicy.evaluate(selected: nil, bound: speakers, observed: observe(all.union(["HDMI"]), "HDMI")), .rebind("HDMI"))
        XCTAssertEqual(OutputRoutePolicy.evaluate(selected: nil, bound: airPods, observed: observe(all, "AirPods")), .keep)
        XCTAssertEqual(OutputRoutePolicy.evaluate(selected: nil, bound: nil, observed: observe(all, "AirPods")), .rebind("AirPods"))
        XCTAssertEqual(OutputRoutePolicy.evaluate(selected: nil, bound: nil, observed: observe([], nil)), .keep)
    }

    func testHeadphoneJackPulledOnSharedDeviceIsLost() {
        // Intel Macs: one built-in device, data source Headphones -> Internal Speakers. UID and default stay the same.
        let builtIn = OutputBinding(uid: "BuiltInOutput", kind: .headphones)
        let pulled = observe(["BuiltInOutput"], "BuiltInOutput", kinds: ["BuiltInOutput": .speakers])
        XCTAssertEqual(OutputRoutePolicy.evaluate(selected: nil, bound: builtIn, observed: pulled), .lost("BuiltInOutput"))
        XCTAssertEqual(OutputRoutePolicy.evaluate(selected: "BuiltInOutput", bound: builtIn, observed: pulled), .lost("BuiltInOutput"))
        // Playing on the speakers on purpose and nothing changed: keep.
        XCTAssertEqual(OutputRoutePolicy.evaluate(selected: nil, bound: OutputBinding(uid: "BuiltInOutput", kind: .speakers), observed: pulled), .keep)
        // Plugged in mid-session: from then on the headphone rule applies.
        XCTAssertEqual(OutputRoutePolicy.refreshedKind(recorded: .speakers, current: .headphones), .headphones)
        XCTAssertEqual(OutputRoutePolicy.refreshedKind(recorded: .headphones, current: .headphones), .headphones)
        XCTAssertEqual(OutputRoutePolicy.refreshedKind(recorded: .speakers, current: .speakers), .speakers)
    }

    func testClassifyOutputDevices() {
        let hdpn = OutputRoutePolicy.DataSource.headphones
        let ispk = OutputRoutePolicy.DataSource.internalSpeaker
        XCTAssertEqual(hdpn, 0x6864_706E)
        XCTAssertEqual(OutputRoutePolicy.classify(transport: "built_in", name: "Built-in Output", dataSource: hdpn, jackConnected: nil), .headphones)
        XCTAssertEqual(OutputRoutePolicy.classify(transport: "built_in", name: "Built-in Output", dataSource: ispk, jackConnected: true), .speakers)
        XCTAssertEqual(OutputRoutePolicy.classify(transport: "usb", name: "USB Audio", dataSource: nil, jackConnected: false), .speakers)
        XCTAssertEqual(OutputRoutePolicy.classify(transport: "usb", name: "USB Audio", dataSource: nil, jackConnected: true), .headphones)
        XCTAssertEqual(OutputRoutePolicy.classify(transport: "built_in", name: "External Headphones", dataSource: nil, jackConnected: nil), .headphones)
        XCTAssertEqual(OutputRoutePolicy.classify(transport: "built_in", name: "MacBook Pro Speakers", dataSource: nil, jackConnected: nil), .speakers)
        XCTAssertEqual(OutputRoutePolicy.classify(transport: "bluetooth", name: "Someone's AirPods Pro", dataSource: nil, jackConnected: nil), .headphones)
        XCTAssertEqual(OutputRoutePolicy.classify(transport: "bluetooth", name: "JBL Speaker", dataSource: nil, jackConnected: nil), .speakers)
        XCTAssertEqual(OutputRoutePolicy.classify(transport: "hdmi", name: "LG Headphone Out", dataSource: nil, jackConnected: nil), .speakers)
        XCTAssertEqual(OutputRoutePolicy.classify(transport: "virtual", name: "BlackHole 2ch", dataSource: nil, jackConnected: nil), .unknown)
    }

    func testRestartPolicyBacksOffThenGivesUpWithinWindow() {
        var policy = RestartPolicy(delays: [0.5, 1, 2], window: 60)
        let t0 = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(policy.recordFailure(at: t0), 0.5)
        XCTAssertEqual(policy.recordFailure(at: t0.addingTimeInterval(1)), 1)
        XCTAssertEqual(policy.recordFailure(at: t0.addingTimeInterval(3)), 2)
        XCTAssertNil(policy.recordFailure(at: t0.addingTimeInterval(6)), "fourth failure within a minute: give up")
        // Old failures age out of the window.
        var later = RestartPolicy(delays: [0.5, 1], window: 60)
        XCTAssertEqual(later.recordFailure(at: t0), 0.5)
        XCTAssertEqual(later.recordFailure(at: t0.addingTimeInterval(100)), 0.5)
        later.reset()
        XCTAssertEqual(later.recordFailure(at: t0.addingTimeInterval(101)), 0.5)
    }

    func testDeviceChangeFilterOnlyEmitsRealChanges() {
        var filter = DeviceChangeFilter()
        let a = DeviceChangeFilter.signature(inputs: ["mic", "usb"], outputs: ["spk"], defaultInput: "mic", defaultOutput: "spk")
        let reordered = DeviceChangeFilter.signature(inputs: ["usb", "mic"], outputs: ["spk"], defaultInput: "mic", defaultOutput: "spk")
        let unplugged = DeviceChangeFilter.signature(inputs: ["mic"], outputs: ["spk"], defaultInput: "mic", defaultOutput: "spk")
        filter.prime(signature: a)
        XCTAssertFalse(filter.shouldEmit(signature: reordered), "order-only difference is not a change")
        XCTAssertTrue(filter.shouldEmit(signature: unplugged))
        XCTAssertFalse(filter.shouldEmit(signature: unplugged), "duplicate notification burst")
        XCTAssertTrue(filter.shouldEmit(signature: a))
    }
}
