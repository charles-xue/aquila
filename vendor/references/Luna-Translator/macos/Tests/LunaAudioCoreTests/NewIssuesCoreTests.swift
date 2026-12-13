import Foundation
@testable import LunaAudioCore
import XCTest

/// Desktop new issues 2026-11-17 (第8条 第10条 第11条) in the pure core.
final class NewIssuesCoreTests: XCTestCase {
    private func config(_ json: String) throws -> IslandConfig {
        guard case let .islandConfig(config) = try ControlParser.parse(Data(json.utf8)).command else {
            XCTFail("not island.config")
            return IslandConfig(visible: false)
        }
        return config
    }

    private func row(_ id: String, _ source: String, _ translation: String = "") -> CaptionRow {
        CaptionRow(id: id, source: source, translation: translation, sourceDone: true, translationDone: !translation.isEmpty)
    }

    // MARK: 第10条

    func testCaptionsOffIsAStrictBooleanAndDefaultsToOnWithASurface() throws {
        XCTAssertEqual(try config(#"{"cmd":"island.config","visible":true,"captionsOff":true}"#).captionsOff, true)
        XCTAssertEqual(try config(#"{"cmd":"island.config","visible":true,"surface":"subtitles","captionsOff":false}"#).effectiveCaptionsOff, false)
        let junk = try config(#"{"cmd":"island.config","visible":true,"captionsOff":1}"#)
        XCTAssertNil(junk.captionsOff, "1 is not a JSON boolean")
        XCTAssertNil(junk.effectiveCaptionsOff, "no surface: the current value is kept")
        XCTAssertEqual(try config(#"{"cmd":"island.config","visible":true,"surface":"both"}"#).effectiveCaptionsOff, false,
                       "a config with a surface and no captionsOff means captions on (older shells)")
        XCTAssertEqual(HelperCapability.captionsOff, "captionsOff")
        XCTAssertEqual(HelperCapability.subtitleHoverUnlock, "subtitleHoverUnlock")
    }

    // MARK: 第11条

    func testLockToastPointsAtTheHoverUnlock() {
        XCTAssertEqual(SubtitleContent.lockedToast, "已锁定，鼠标移到字幕上可解锁")
        XCTAssertEqual(SubtitleContent.lockedToast(.en), "Locked. Hover over the captions to unlock")
        XCTAssertEqual(Strings.text(SubtitleContent.unlockLabel, .zhHant), "解鎖")
        XCTAssertNil(Strings.table["已锁定，可在菜单栏 Luna 图标或设置中解锁"], "the old toast is gone")
    }

    func testUnlockCapsuleSitsInTheBarSlotLinedUpWithTheText() {
        let window = CGRect(x: 100, y: 100, width: 1000, height: 200)
        let content = CGRect(x: 300, y: 108, width: 400, height: 80)
        let slot = SubtitleLayout.barRect(anchor: CGPoint(x: 600, y: 108), contentRect: content, windowFrame: window)
        let size = CGSize(width: 80, height: 26)
        let left = SubtitleLayout.unlockRect(slot: slot, contentRect: content, alignment: .left, size: size, windowFrame: window)
        XCTAssertEqual(left.minX, content.minX + SubtitleMetrics.platePadH)
        XCTAssertEqual(left.midY, slot.midY)
        XCTAssertGreaterThanOrEqual(left.minY, content.maxY, "above the text, never over it")
        let center = SubtitleLayout.unlockRect(slot: slot, contentRect: content, alignment: .center, size: size, windowFrame: window)
        XCTAssertEqual(center.midX, content.midX)
        let right = SubtitleLayout.unlockRect(slot: slot, contentRect: content, alignment: .right, size: size, windowFrame: window)
        XCTAssertEqual(right.maxX, content.maxX - SubtitleMetrics.platePadH)
        let edge = CGRect(x: 90, y: 108, width: 100, height: 80)
        let clamped = SubtitleLayout.unlockRect(slot: slot, contentRect: edge, alignment: .left, size: size, windowFrame: window)
        XCTAssertEqual(clamped.minX, window.minX + SubtitleMetrics.edge, "kept inside the window")
    }

    // MARK: 第8条

    func testSourceOnlyClockRemembersFirstSeenAndForgets() {
        var clock = SourceOnlyClock()
        let t0 = Date(timeIntervalSince1970: 100)
        clock.observe([row("1", "Hi", "你好"), row("2", "How")], now: t0)
        XCTAssertEqual(clock.since, ["2": t0])
        clock.observe([row("1", "Hi", "你好"), row("2", "How are")], now: t0 + 1)
        XCTAssertEqual(clock.since["2"], t0, "growing source keeps the first time")
        clock.observe([row("1", "Hi", "你好"), row("2", "How are", "你好吗")], now: t0 + 2)
        XCTAssertTrue(clock.since.isEmpty, "translated rows are forgotten")
    }

    func testBilingualHoldKeepsTheTranslatedRowUntilTheNewSourceWaited() {
        let t0 = Date(timeIntervalSince1970: 100)
        let rows = [row("1", "Hi there", "你好"), row("2", "How are")]
        let since = ["2": t0]
        let held = BilingualHold.pick(rows: rows, now: t0 + 1, sourceOnlySince: since)
        XCTAssertEqual(held?.index, 0)
        XCTAssertEqual(held?.switchAt, t0 + 2.5)
        XCTAssertEqual(SubtitleContent.lines(rows: rows, display: .bilingual, now: t0 + 1, holdSince: since),
                       SubtitleLines(rowId: "1", secondary: "Hi there", primary: "你好", primaryIsTranslation: true))
        let switched = BilingualHold.pick(rows: rows, now: t0 + 2.5, sourceOnlySince: since)
        XCTAssertEqual(switched?.index, 1)
        XCTAssertNil(switched?.switchAt)
        XCTAssertEqual(SubtitleContent.lines(rows: rows, display: .bilingual, now: t0 + 2.6, holdSince: since)?.rowId, "2")
        // Two newer rows: the newest at once.
        let three = rows + [row("3", "Fine")]
        XCTAssertEqual(BilingualHold.pick(rows: three, now: t0, sourceOnlySince: since)?.index, 2)
        // Nothing translated yet / the newest row translated: the newest row.
        XCTAssertEqual(BilingualHold.pick(rows: [row("1", "Hi")], now: t0, sourceOnlySince: [:])?.index, 0)
        XCTAssertEqual(BilingualHold.pick(rows: [row("1", "Hi"), row("2", "Yo", "哟")], now: t0, sourceOnlySince: [:])?.index, 1)
        XCTAssertNil(BilingualHold.pick(rows: [], now: t0, sourceOnlySince: [:]))
        // An untracked source-only row is held from now.
        XCTAssertEqual(BilingualHold.pick(rows: rows, now: t0, sourceOnlySince: [:])?.switchAt, t0 + 2.5)
        // Translation and source modes are unchanged.
        XCTAssertEqual(SubtitleContent.lines(rows: rows, display: .source, now: t0, holdSince: since)?.rowId, "2")
        XCTAssertEqual(SubtitleContent.lines(rows: rows, display: .translation, now: t0, holdSince: since)?.rowId, "1")
    }

    func testIslandStripUsesTheSameHold() {
        let t0 = Date(timeIntervalSince1970: 100)
        let rows = [row("1", "Hi there", "你好"), row("2", "How are")]
        let held = CaptionPresentation.stripLines(rows: rows, display: .bilingual, now: t0 + 1, holdSince: ["2": t0])
        XCTAssertEqual(held.map(\.text), ["Hi there", "你好"])
        let switched = CaptionPresentation.stripLines(rows: rows, display: .bilingual, now: t0 + 3, holdSince: ["2": t0])
        XCTAssertEqual(switched.map(\.text), ["How are", "翻译中…"])
        XCTAssertEqual(CaptionPresentation.stripLines(rows: rows, display: .bilingual).map(\.text), ["How are", "翻译中…"], "no hold: the old rule")
    }

    // MARK: N5 configurable bilingual hold

    func testBilingualHoldDurationIsConfigurableAndKeepsTheTwoNewerRowsRule() {
        let t0 = Date(timeIntervalSince1970: 100)
        let rows = [row("1", "Hi there", "你好"), row("2", "How are")]
        let since = ["2": t0]
        XCTAssertEqual(BilingualHold.defaultHold, 2.5)
        XCTAssertEqual(BilingualHold.pick(rows: rows, now: t0, sourceOnlySince: since)?.switchAt, t0 + 2.5, "default 2.5 s")
        // 1.5 s: switched at 1.6 s, where the default still holds.
        XCTAssertEqual(BilingualHold.pick(rows: rows, now: t0 + 1.6, sourceOnlySince: since, hold: 1.5)?.index, 1)
        XCTAssertEqual(BilingualHold.pick(rows: rows, now: t0 + 1.6, sourceOnlySince: since)?.index, 0)
        // 4 s: still held at 3 s, with the later hand-over time.
        let long = BilingualHold.pick(rows: rows, now: t0 + 3, sourceOnlySince: since, hold: 4)
        XCTAssertEqual(long?.index, 0)
        XCTAssertEqual(long?.switchAt, t0 + 4)
        // Two newer rows switch at once whatever the hold.
        XCTAssertEqual(BilingualHold.pick(rows: rows + [row("3", "Fine")], now: t0, sourceOnlySince: since, hold: 4)?.index, 2)
        // SubtitleContent / the island strip take the same hold.
        XCTAssertEqual(SubtitleContent.lines(rows: rows, display: .bilingual, now: t0 + 3, holdSince: since, hold: 4)?.rowId, "1")
        XCTAssertEqual(SubtitleContent.lines(rows: rows, display: .bilingual, now: t0 + 3, holdSince: since)?.rowId, "2")
        XCTAssertEqual(CaptionPresentation.stripLines(rows: rows, display: .bilingual, now: t0 + 2, holdSince: since, hold: 1.5).map(\.text),
                       ["How are", "翻译中…"])
        // Clamp: 0.5…8 s, 0.1 s steps; non-finite → default.
        XCTAssertEqual(BilingualHold.clampHold(0.1), 0.5)
        XCTAssertEqual(BilingualHold.clampHold(30), 8)
        XCTAssertEqual(BilingualHold.clampHold(1.54), 1.5)
        XCTAssertEqual(BilingualHold.clampHold(.nan), 2.5)
    }

    func testSubtitleConfigParsesTheBilingualHold() throws {
        XCTAssertEqual(try config(#"{"cmd":"island.config","visible":true,"subtitles":{"bilingualHold":4}}"#).subtitles?.bilingualHold, 4)
        XCTAssertEqual(try config(#"{"cmd":"island.config","visible":true,"subtitles":{"bilingualHold":1.5}}"#).subtitles?.bilingualHold, 1.5)
        XCTAssertEqual(try config(#"{"cmd":"island.config","visible":true,"subtitles":{"bilingualHold":99}}"#).subtitles?.bilingualHold, 8)
        for bad in [#""4""#, "0", "-1", "true", "null"] {
            XCTAssertNil(try config(#"{"cmd":"island.config","visible":true,"subtitles":{"bilingualHold":"# + bad + "}}").subtitles?.bilingualHold, bad)
        }
        XCTAssertNil(try config(#"{"cmd":"island.config","visible":true,"subtitles":{}}"#).subtitles?.bilingualHold, "absent keeps the current one")
        XCTAssertEqual(HelperCapability.bilingualHold, "bilingualHold")
    }
}
