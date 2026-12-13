import CoreGraphics
import Foundation
@testable import LunaAudioCore
import XCTest

final class SubtitleParsingTests: XCTestCase {
    func testStrictParsers() {
        XCTAssertEqual(parseBool(true), true)
        XCTAssertEqual(parseBool(false), false)
        XCTAssertNil(parseBool(NSNumber(value: 1)))
        XCTAssertNil(parseBool(NSNumber(value: 0)))
        XCTAssertNil(parseBool("true"))
        XCTAssertNil(parseBool(nil))
        XCTAssertEqual(parseFiniteNumber(1.5), 1.5)
        XCTAssertEqual(parseFiniteNumber(NSNumber(value: 3)), 3)
        XCTAssertNil(parseFiniteNumber(true))
        XCTAssertNil(parseFiniteNumber(Double.nan))
        XCTAssertNil(parseFiniteNumber(Double.infinity))
        XCTAssertNil(parseFiniteNumber("1"))
        XCTAssertEqual(parseDisplayId(69_733_378), 69_733_378)
        XCTAssertEqual(parseDisplayId(0), 0)
        XCTAssertEqual(parseDisplayId(NSNumber(value: UInt32.max)), UInt32.max)
        XCTAssertNil(parseDisplayId(true))
        XCTAssertNil(parseDisplayId(-1))
        XCTAssertNil(parseDisplayId(1.5))
        XCTAssertNil(parseDisplayId(4_294_967_296))
        XCTAssertNil(parseDisplayId("2"))

        // Values decoded by JSONSerialization behave the same way.
        let decoded = try? JSONSerialization.jsonObject(with: Data(#"{"t":true,"one":1,"f":2.5}"#.utf8)) as? [String: Any]
        XCTAssertEqual(parseBool(decoded?["t"]), true)
        XCTAssertNil(parseBool(decoded?["one"]))
        XCTAssertNil(parseFiniteNumber(decoded?["t"]))
        XCTAssertEqual(parseFiniteNumber(decoded?["f"]), 2.5)
    }

    func testSubtitleConfigDecoding() throws {
        XCTAssertNil(SubtitleConfig(json: "x"))
        XCTAssertNil(SubtitleConfig(json: [1, 2]))
        XCTAssertEqual(SubtitleConfig(json: [String: Any]()), SubtitleConfig())
        XCTAssertEqual(SubtitleConfig(json: ["fontScale": 9])?.fontScale, 1.6)
        XCTAssertEqual(SubtitleConfig(json: ["fontScale": 0.1])?.fontScale, 0.8)
        XCTAssertNil(SubtitleConfig(json: ["fontScale": Double.nan])?.fontScale)
        XCTAssertNil(SubtitleConfig(json: ["fontScale": -1])?.fontScale)
        XCTAssertNil(SubtitleConfig(json: ["fontScale": true])?.fontScale)
        XCTAssertNil(SubtitleConfig(json: ["backdrop": 1])?.backdrop)
        XCTAssertEqual(SubtitleConfig(json: ["backdrop": true, "locked": false])?.backdrop, true)
        XCTAssertEqual(SubtitleConfig(json: ["locked": false])?.locked, false)
        XCTAssertEqual(SubtitleConfig(json: ["preview": true])?.preview, true)
        XCTAssertEqual(SubtitleConfig(json: ["preview": 1])?.preview, false)
        XCTAssertNil(SubtitleConfig(json: ["placement": "x"])?.placement)
        XCTAssertNil(SubtitleConfig(json: ["preferredDisplayId": -2])?.preferredDisplayId)
    }

    func testSubtitleStyleDecoding() throws {
        let full = try XCTUnwrap(SubtitleConfig(json: ["alignment": "right", "maxLines": 1, "width": "narrow", "backdropOpacity": 0.7]))
        XCTAssertEqual(full.alignment, .right)
        XCTAssertEqual(full.maxLines, 1)
        XCTAssertEqual(full.width, .narrow)
        XCTAssertEqual(full.backdropOpacity, 0.7)
        // Absent → nil (keeps the current value); invalid → ignored, never an error.
        let absent = try XCTUnwrap(SubtitleConfig(json: ["backdrop": true]))
        XCTAssertNil(absent.alignment)
        XCTAssertNil(absent.maxLines)
        XCTAssertNil(absent.width)
        XCTAssertNil(absent.backdropOpacity)
        let bad = try XCTUnwrap(SubtitleConfig(json: ["alignment": "justify", "maxLines": 4, "width": "huge", "backdropOpacity": "0.5"]))
        XCTAssertNil(bad.alignment)
        XCTAssertNil(bad.maxLines)
        XCTAssertNil(bad.width)
        XCTAssertNil(bad.backdropOpacity)
        XCTAssertNil(SubtitleConfig(json: ["maxLines": 2.5])?.maxLines)
        XCTAssertNil(SubtitleConfig(json: ["maxLines": 0])?.maxLines)
        XCTAssertNil(SubtitleConfig(json: ["maxLines": true])?.maxLines)
        XCTAssertNil(SubtitleConfig(json: ["alignment": 1])?.alignment)
        XCTAssertEqual(SubtitleConfig(json: ["backdropOpacity": 2])?.backdropOpacity, 0.85)
        XCTAssertEqual(SubtitleConfig(json: ["backdropOpacity": 0])?.backdropOpacity, 0.2)
        XCTAssertNil(SubtitleConfig(json: ["backdropOpacity": Double.nan])?.backdropOpacity)
        XCTAssertEqual(SubtitleAlignment.left.next, .center)
        XCTAssertEqual(SubtitleAlignment.center.next, .right)
        XCTAssertEqual(SubtitleAlignment.right.next, .left)
        XCTAssertEqual(SubtitleWidth.allCases.map(\.fraction), [0.45, 0.60, 0.80])
    }

    func testOpacityStepsOfTheHoverBar() {
        XCTAssertEqual(SubtitleConfig.nextOpacityStep(after: 1.0), 0.75)
        XCTAssertEqual(SubtitleConfig.nextOpacityStep(after: 0.75), 0.5)
        XCTAssertEqual(SubtitleConfig.nextOpacityStep(after: 0.5), 1.0, "wraps")
        XCTAssertEqual(SubtitleConfig.nextOpacityStep(after: 0.6), 0.5, "a slider value goes to the next lower step")
        XCTAssertEqual(SubtitleConfig.nextOpacityStep(after: 0.3), 1.0)
        XCTAssertEqual(SubtitleConfig.nextOpacityStep(after: 0.9), 0.75)
    }

    func testSubtitleOpacityDecoding() throws {
        XCTAssertNil(try XCTUnwrap(SubtitleConfig(json: [:])).opacity, "absent keeps the current value")
        XCTAssertEqual(SubtitleConfig(json: ["opacity": 0.75])?.opacity, 0.75)
        XCTAssertEqual(SubtitleConfig(json: ["opacity": 0.1])?.opacity, 0.3, "clamped to 0.3")
        XCTAssertEqual(SubtitleConfig(json: ["opacity": 2])?.opacity, 1.0)
        XCTAssertEqual(SubtitleConfig(json: ["opacity": 0.555])?.opacity, 0.56, "rounded to 0.01")
        XCTAssertNil(SubtitleConfig(json: ["opacity": "0.5"])?.opacity)
        XCTAssertNil(SubtitleConfig(json: ["opacity": true])?.opacity)
        XCTAssertNil(SubtitleConfig(json: ["opacity": Double.nan])?.opacity)
        XCTAssertEqual(SubtitleConfig(opacity: 0).opacity, 0.3)
        XCTAssertEqual(SubtitleConfig.defaultOpacity, 1.0)
    }

    func testMoveHintDecodingIsStrict() throws {
        XCTAssertNil(try XCTUnwrap(SubtitleConfig(json: [:])).moveHint, "absent: an older shell never shows the hint")
        XCTAssertEqual(SubtitleConfig(json: ["moveHint": true])?.moveHint, true)
        XCTAssertEqual(SubtitleConfig(json: ["moveHint": false])?.moveHint, false)
        XCTAssertNil(SubtitleConfig(json: ["moveHint": 1])?.moveHint)
        XCTAssertNil(SubtitleConfig(json: ["moveHint": "true"])?.moveHint)
        XCTAssertGreaterThan(SubtitleLayout.moveHintDuration, 3)
    }

    func testPlacementDecodingIsLenient() throws {
        var positions: [Any] = [
            ["displayId": 1, "x": 0.1, "y": 0.2],
            ["displayId": -1, "x": 0.1, "y": 0.2], // bad id
            ["displayId": 2, "x": "a", "y": 0.2], // bad x
            ["displayId": 3, "x": Double.infinity, "y": 0.2], // non-finite
            ["displayId": 4, "x": 5, "y": -3], // clamped
            "junk",
            ["displayId": 1, "x": 0.9, "y": 0.9], // later duplicate wins
        ]
        var placement = SubtitlePlacement(json: ["lastDisplayId": NSNull(), "positions": positions])
        XCTAssertNil(placement.lastDisplayId)
        XCTAssertEqual(placement.positions, [1: SubtitlePosition(x: 0.9, y: 0.9), 4: SubtitlePosition(x: 1, y: 0)])

        positions = (100 ..< 120).map { ["displayId": $0, "x": 0.5, "y": 0.5] }
        placement = SubtitlePlacement(json: ["lastDisplayId": 119, "positions": positions])
        XCTAssertEqual(placement.positions.count, 16)
        XCTAssertEqual(Set(placement.positions.keys), Set(104 ..< 120), "the last 16 in array order")
        XCTAssertEqual(placement.lastDisplayId, 119)
        XCTAssertTrue(SubtitlePlacement(json: ["positions": "nope", "lastDisplayId": "7"]).positions.isEmpty)
        XCTAssertNil(SubtitlePlacement(json: ["lastDisplayId": true]).lastDisplayId)
    }

    func testPlacementRecordAndReset() {
        var placement = SubtitlePlacement()
        placement.record(displayId: 5, SubtitlePosition(x: 0.3, y: 0.1))
        XCTAssertEqual(placement.lastDisplayId, 5)
        placement.record(displayId: 6, SubtitlePosition(x: 0.6, y: 0.2))
        XCTAssertEqual(placement.lastDisplayId, 6)
        XCTAssertEqual(placement.positions.count, 2)

        var keep = placement
        keep.reset(displayId: 6, keepDisplay: true)
        XCTAssertEqual(keep.lastDisplayId, 6)
        XCTAssertNil(keep.positions[6])
        XCTAssertNotNil(keep.positions[5])

        var drop = placement
        drop.reset(displayId: 6, keepDisplay: false)
        XCTAssertNil(drop.lastDisplayId)
        XCTAssertNil(drop.positions[6])

        var many = SubtitlePlacement()
        for id in UInt32(0) ..< 20 { many.record(displayId: id, SubtitlePosition(x: 0.5, y: 0.5)) }
        XCTAssertEqual(many.positions.count, SubtitlePlacement.maxPositions)
        XCTAssertNotNil(many.positions[19], "the display just recorded is kept")
    }
}

final class SubtitleContentTests: XCTestCase {
    func testPhaseTable() {
        let expected: [(IslandStatus, SubtitlePhase)] = [
            (.idle, .hidden), (.connecting, .hidden), (.recording, .text), (.paused, .paused),
            (.processing, .text), (.finished, .hidden), (.error, .hidden),
        ]
        for (status, phase) in expected {
            XCTAssertEqual(SubtitleContent.phase(armed: true, status: status), phase, "\(status)")
            XCTAssertEqual(SubtitleContent.phase(armed: false, status: status), .hidden, "disarmed \(status)")
        }
    }

    private let done = CaptionRow(id: "1", source: " Hello there ", translation: "你好", sourceDone: true, translationDone: true)
    private let streaming = CaptionRow(id: "2", source: "How are", translation: "", sourceDone: false, translationDone: false)

    func testLineSelection() {
        XCTAssertEqual(SubtitleContent.lines(rows: [done], display: .source),
                       SubtitleLines(rowId: "1", secondary: nil, primary: "Hello there", primaryIsTranslation: false))
        XCTAssertEqual(SubtitleContent.lines(rows: [done], display: .translation),
                       SubtitleLines(rowId: "1", secondary: nil, primary: "你好", primaryIsTranslation: true))
        XCTAssertEqual(SubtitleContent.lines(rows: [done], display: .bilingual),
                       SubtitleLines(rowId: "1", secondary: "Hello there", primary: "你好", primaryIsTranslation: true))
        // 译文: the previous finished translation stays while the next source streams (D15).
        XCTAssertEqual(SubtitleContent.lines(rows: [done, streaming], display: .translation)?.primary, "你好")
        XCTAssertEqual(SubtitleContent.lines(rows: [done, streaming], display: .source)?.primary, "How are")
        // 双语: the new row's source replaces the pair at once, a primary line is reserved.
        let bilingual = SubtitleContent.lines(rows: [done, streaming], display: .bilingual)
        XCTAssertEqual(bilingual, SubtitleLines(rowId: "2", secondary: "How are", primary: nil, primaryIsTranslation: true,
                                                reservePrimary: true))
        XCTAssertNil(SubtitleContent.lines(rows: [], display: .bilingual))
        let empty = CaptionRow(id: "3", source: "  ", translation: "", sourceDone: true, translationDone: true)
        XCTAssertNil(SubtitleContent.lines(rows: [empty], display: .bilingual))
        XCTAssertNil(SubtitleContent.lines(rows: [empty], display: .source))
        XCTAssertNil(SubtitleContent.lines(rows: [streaming], display: .translation))
    }

    func testSpeakerAndSynthetic() {
        let row = CaptionRow(id: "s", source: "Revenue grew", translation: "营收增长", sourceDone: true, translationDone: true,
                             origin: .system, synthetic: true, speaker: "王经理")
        XCTAssertEqual(SubtitleContent.lines(rows: [row], display: .source)?.primary, "王经理：Revenue grew")
        XCTAssertEqual(SubtitleContent.lines(rows: [row], display: .source)?.synthetic, false, "never on a source line")
        let translation = SubtitleContent.lines(rows: [row], display: .translation)
        XCTAssertEqual(translation?.primary, "王经理：营收增长")
        XCTAssertEqual(translation?.synthetic, true)
        let bilingual = SubtitleContent.lines(rows: [row], display: .bilingual)
        XCTAssertEqual(bilingual?.secondary, "王经理：Revenue grew")
        XCTAssertEqual(bilingual?.primary, "营收增长")
        XCTAssertEqual(bilingual?.synthetic, true)
        var pending = row
        pending.translation = ""
        XCTAssertEqual(SubtitleContent.lines(rows: [pending], display: .bilingual)?.synthetic, false, "no tag without a translation line")
    }

    func testFade() {
        let t0 = Date(timeIntervalSince1970: 1000)
        var fade = SubtitleFade()
        XCTAssertTrue(fade.note("a", at: t0))
        XCTAssertTrue(fade.isShowing(at: t0.addingTimeInterval(4.9), hovering: false))
        XCTAssertFalse(fade.isShowing(at: t0.addingTimeInterval(5.0), hovering: false))
        XCTAssertTrue(fade.isShowing(at: t0.addingTimeInterval(60), hovering: true))
        XCTAssertFalse(fade.note("a", at: t0.addingTimeInterval(3)), "same signature does not reset the hold")
        XCTAssertFalse(fade.isShowing(at: t0.addingTimeInterval(5.5), hovering: false))
        XCTAssertTrue(fade.note("b", at: t0.addingTimeInterval(6)))
        XCTAssertTrue(fade.isShowing(at: t0.addingTimeInterval(10.9), hovering: false))
        XCTAssertEqual(fade.deadline, t0.addingTimeInterval(11))
    }

    func testTail() {
        let fits: (String) -> Bool = { $0.count <= 10 }
        XCTAssertEqual(SubtitleTail.fit("0123456789ABC", fits: fits), "…456789ABC")
        XCTAssertEqual(SubtitleTail.fit("0123456789", fits: fits), "0123456789")
        XCTAssertEqual(SubtitleTail.fit("", fits: fits), "")
        XCTAssertEqual(SubtitleTail.fit("大家早上好我们开始季度回顾吧", fits: fits), "…我们开始季度回顾吧")
    }
}

final class SubtitleLayoutTests: XCTestCase {
    private let wide = SubtitleScreen(id: 1, frame: CGRect(x: 0, y: 0, width: 2560, height: 1080),
                                      visibleFrame: CGRect(x: 0, y: 70, width: 2560, height: 985))
    private let metrics = SubtitleMetrics(fontScale: 1)

    func testMetrics() {
        XCTAssertEqual(metrics.primaryFontSize, 30)
        XCTAssertEqual(metrics.primaryLineHeight, 39)
        XCTAssertEqual(metrics.secondaryLineHeight, 23)
        XCTAssertEqual(metrics.textBlockMaxHeight, CGFloat(144))
        XCTAssertEqual(metrics.windowHeight, CGFloat(200))
        XCTAssertEqual(SubtitleMetrics(fontScale: 0.5).primaryStrokeWidth, 2)
    }

    func testDefaultsAndClamping() {
        let anchor = SubtitleLayout.defaultAnchor(screen: wide)
        XCTAssertEqual(anchor.x, 1280)
        XCTAssertEqual(anchor.y, 156.4, accuracy: 1e-9)
        XCTAssertEqual(SubtitleLayout.maxTextWidth(screen: wide), 1536)
        XCTAssertEqual(SubtitleLayout.effectiveTextWidth(anchor: anchor, screen: wide), 1536)

        let left = SubtitleLayout.clampAnchor(CGPoint(x: 200, y: 156.4), metrics: metrics, in: wide)
        XCTAssertEqual(left.x, 315.5, "barMinWidth 615 / 2 + edge")
        XCTAssertEqual(left.y, 156.4, accuracy: 1e-9)
        let width = SubtitleLayout.effectiveTextWidth(anchor: left, screen: wide)
        XCTAssertEqual(width, 579)
        let frame = SubtitleLayout.windowFrame(anchor: left, size: SubtitleLayout.windowSize(metrics: metrics, textWidth: width))
        XCTAssertTrue(wide.visibleFrame.contains(frame), "\(frame)")

        let wild = SubtitleLayout.clampAnchor(CGPoint(x: -500, y: 5000), metrics: metrics, in: wide)
        XCTAssertEqual(wild.x, 315.5)
        XCTAssertEqual(wild.y, wide.visibleFrame.maxY - metrics.windowHeight + SubtitleMetrics.edge)
        let top = SubtitleLayout.windowFrame(anchor: wild, size: SubtitleLayout.windowSize(metrics: metrics, textWidth: 579))
        XCTAssertTrue(wide.visibleFrame.contains(top), "\(top)")
        // #10: the top dock preset {0.5, 1} stays below a visible island (topInset) on its screen.
        let docked = SubtitleLayout.clampAnchor(SubtitleLayout.anchor(SubtitlePosition(x: 0.5, y: 1), in: wide), metrics: metrics, in: wide,
                                                topInset: 40)
        XCTAssertEqual(docked.y, wide.visibleFrame.maxY - 40 - metrics.windowHeight + SubtitleMetrics.edge)
        XCTAssertEqual(SubtitleLayout.clampAnchor(CGPoint(x: 1280, y: 5000), metrics: metrics, in: wide, topInset: -5), CGPoint(x: 1280, y: wild.y),
                       "a negative inset is ignored")

        // #10 方案 5: only the top clamp (± 24 pt) is top-docked; the island reserve moves the clamp.
        XCTAssertTrue(SubtitleLayout.isTopDocked(wild, metrics: metrics, in: wide))
        XCTAssertTrue(SubtitleLayout.isTopDocked(docked, metrics: metrics, in: wide, topInset: 40))
        XCTAssertFalse(SubtitleLayout.isTopDocked(anchor, metrics: metrics, in: wide), "the default bottom anchor")
        XCTAssertFalse(SubtitleLayout.isTopDocked(CGPoint(x: 1280, y: wild.y - 25), metrics: metrics, in: wide))
        let hang = CGRect(x: 0, y: 500, width: 600, height: metrics.windowHeight)
        XCTAssertEqual(SubtitleLayout.topDockedContentTop(windowFrame: hang),
                       hang.maxY - SubtitleMetrics.edge - SubtitleMetrics.barHeight - SubtitleMetrics.barGap)
        XCTAssertEqual(SubtitleLayout.contentRect(anchor: CGPoint(x: 300, y: 508), size: CGSize(width: 200, height: 40), topEdge: 900),
                       CGRect(x: 200, y: 860, width: 200, height: 40))
        // #10 方案 2: centre snap within 24 pt.
        XCTAssertEqual(SubtitleLayout.snappedToCentre(CGPoint(x: 1280 + 24, y: 10), in: wide), CGPoint(x: 1280, y: 10))
        XCTAssertEqual(SubtitleLayout.snappedToCentre(CGPoint(x: 1280 - 25, y: 10), in: wide), CGPoint(x: 1255, y: 10))
        // The drag's guide line shows exactly when a drop would snap; it spans the visible frame's centre line.
        XCTAssertTrue(SubtitleLayout.snapsToCentre(CGPoint(x: 1280 + 24, y: 10), in: wide))
        XCTAssertTrue(SubtitleLayout.snapsToCentre(CGPoint(x: 1280 - 24, y: 900), in: wide))
        XCTAssertFalse(SubtitleLayout.snapsToCentre(CGPoint(x: 1280 - 25, y: 10), in: wide))
        let guide = SubtitleLayout.centreGuideRect(in: wide)
        XCTAssertEqual(guide.midX, wide.visibleFrame.midX)
        XCTAssertEqual(guide.width, SubtitleLayout.centreGuideWidth)
        XCTAssertEqual(guide.minY, wide.visibleFrame.minY)
        XCTAssertEqual(guide.height, wide.visibleFrame.height)

        let small = SubtitleScreen(id: 2, frame: CGRect(x: 0, y: 0, width: 1024, height: 640),
                                   visibleFrame: CGRect(x: 0, y: 0, width: 1024, height: 640))
        XCTAssertEqual(SubtitleLayout.maxTextWidth(screen: small), 614.4, accuracy: 1e-9)
    }

    func testRoundTrips() {
        let anchor = CGPoint(x: 777.7, y: 333.3)
        let back = SubtitleLayout.anchor(SubtitleLayout.normalized(anchor, in: wide), in: wide)
        XCTAssertEqual(back.x, anchor.x, accuracy: 1e-9)
        XCTAssertEqual(back.y, anchor.y, accuracy: 1e-9)
        let frame = SubtitleLayout.windowFrame(anchor: anchor, size: CGSize(width: 600, height: 200))
        XCTAssertEqual(SubtitleLayout.anchor(fromWindowFrame: frame), anchor)
        XCTAssertEqual(frame.minY, anchor.y - SubtitleMetrics.edge)
    }

    func testResolve() {
        let a = SubtitleScreen(id: 10, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875))
        let b = SubtitleScreen(id: 20, frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080), visibleFrame: CGRect(x: 1440, y: 0, width: 1920, height: 1080))
        let position = SubtitlePosition(x: 0.3, y: 0.2)
        var placement = SubtitlePlacement(lastDisplayId: 20, positions: [20: position])
        var resolved = SubtitleLayout.resolve(screens: [a, b], placement: placement, preferredDisplayId: 10, mainDisplayId: 10)
        XCTAssertEqual(resolved?.screen.id, 20)
        XCTAssertEqual(resolved?.position, position)

        placement = SubtitlePlacement(lastDisplayId: 99, positions: [10: position])
        resolved = SubtitleLayout.resolve(screens: [a, b], placement: placement, preferredDisplayId: 10, mainDisplayId: 20)
        XCTAssertEqual(resolved?.screen.id, 10, "disconnected last display → preferred")
        XCTAssertEqual(resolved?.position, position)
        resolved = SubtitleLayout.resolve(screens: [a, b], placement: placement, preferredDisplayId: 77, mainDisplayId: 20)
        XCTAssertEqual(resolved?.screen.id, 20, "unknown preferred → main")
        XCTAssertNil(resolved?.position)
        resolved = SubtitleLayout.resolve(screens: [a, b], placement: placement, preferredDisplayId: 77, mainDisplayId: 78)
        XCTAssertEqual(resolved?.screen.id, 10, "→ first screen")
        XCTAssertNil(SubtitleLayout.resolve(screens: [], placement: placement, preferredDisplayId: 10, mainDisplayId: 10))

        XCTAssertEqual(SubtitleLayout.fallbackDisplayId(screens: [a, b], preferredDisplayId: 20, mainDisplayId: 10), 20)
        XCTAssertEqual(SubtitleLayout.fallbackDisplayId(screens: [a, b], preferredDisplayId: 5, mainDisplayId: 20), 20)
        XCTAssertEqual(SubtitleLayout.fallbackDisplayId(screens: [a, b], preferredDisplayId: nil, mainDisplayId: nil), 10)
        XCTAssertNil(SubtitleLayout.fallbackDisplayId(screens: [], preferredDisplayId: 1, mainDisplayId: 1))

        XCTAssertEqual(SubtitleLayout.screen(containing: CGPoint(x: 2000, y: 500), in: [a, b])?.id, 20)
        XCTAssertEqual(SubtitleLayout.screen(containing: CGPoint(x: -300, y: 500), in: [a, b])?.id, 10, "nearest centre")
        XCTAssertNil(SubtitleLayout.screen(containing: .zero, in: []))
    }

    func testRects() {
        let anchor = CGPoint(x: 1280, y: 156)
        let window = SubtitleLayout.windowFrame(anchor: anchor, size: CGSize(width: 1588, height: 200))
        let content = SubtitleLayout.contentRect(anchor: anchor, size: CGSize(width: 300, height: 82))
        XCTAssertEqual(content, CGRect(x: 1130, y: 156, width: 300, height: 82))
        let bar = SubtitleLayout.barRect(anchor: anchor, contentRect: content, windowFrame: window)
        XCTAssertEqual(bar, CGRect(x: 972.5, y: 246, width: 615, height: 32), "barMinWidth, barGap above the content")
        let wideContent = SubtitleLayout.contentRect(anchor: anchor, size: CGSize(width: 900, height: 82))
        XCTAssertEqual(SubtitleLayout.barRect(anchor: anchor, contentRect: wideContent, windowFrame: window).width, 615,
                       "fixed width: never follows the text")
        let tight = CGRect(x: 1000, y: 148, width: 400, height: 200)
        XCTAssertEqual(SubtitleLayout.barRect(anchor: anchor, contentRect: wideContent, windowFrame: tight).width, 384, "capped to the window")
        let local = SubtitleLayout.flippedLocalRect(bar, windowFrame: window)
        XCTAssertEqual(local, CGRect(x: bar.minX - window.minX, y: window.maxY - bar.maxY, width: 615, height: 32))
        XCTAssertTrue(SubtitleLayout.flippedLocalRect(.null, windowFrame: window).isNull)
    }

    func testStyleMetricsAndWidth() {
        // maxLines grows the reserved block (and the window) by one line pair per line.
        let one = SubtitleMetrics(fontScale: 1, maxLines: 1), three = SubtitleMetrics(fontScale: 1, maxLines: 3)
        XCTAssertEqual(metrics.maxLines, 2)
        XCTAssertEqual(one.textBlockMaxHeight, metrics.textBlockMaxHeight - 39 - 23)
        XCTAssertEqual(three.textBlockMaxHeight, metrics.textBlockMaxHeight + 39 + 23)
        XCTAssertEqual(three.windowHeight - metrics.windowHeight, 62)
        XCTAssertEqual(SubtitleMetrics(fontScale: 1, maxLines: 9).maxLines, 3, "clamped")
        // Width presets: narrow 45 %, standard 60 % (the old fixed value), wide 80 % (capped by the visible frame).
        XCTAssertEqual(SubtitleLayout.maxTextWidth(screen: wide, fraction: SubtitleWidth.narrow.fraction), 1152)
        XCTAssertEqual(SubtitleLayout.maxTextWidth(screen: wide, fraction: SubtitleWidth.standard.fraction), 1536)
        XCTAssertEqual(SubtitleLayout.maxTextWidth(screen: wide, fraction: SubtitleWidth.wide.fraction), 2048)
        let center = SubtitleLayout.defaultAnchor(screen: wide)
        XCTAssertEqual(SubtitleLayout.effectiveTextWidth(anchor: center, screen: wide, fraction: 0.8), 2048)
        // Near an edge every preset shrinks to the same room.
        let left = SubtitleLayout.clampAnchor(CGPoint(x: 200, y: 156.4), metrics: metrics, in: wide)
        XCTAssertEqual(SubtitleLayout.effectiveTextWidth(anchor: left, screen: wide, fraction: 0.8), 579)
        // A 3-line window still fits on screen after clamping.
        let top = SubtitleLayout.clampAnchor(CGPoint(x: 1280, y: 5000), metrics: three, in: wide)
        let frame = SubtitleLayout.windowFrame(anchor: top, size: SubtitleLayout.windowSize(metrics: three, textWidth: 1536))
        XCTAssertTrue(wide.visibleFrame.contains(frame), "\(frame)")
    }

    func testAlignedContentRect() {
        let anchor = CGPoint(x: 1280, y: 156)
        let size = CGSize(width: 300, height: 82)
        let textWidth: CGFloat = 1000 // column = 1000 + 2 × 18 = 1036, centred on the anchor
        XCTAssertEqual(SubtitleLayout.contentRect(anchor: anchor, size: size), CGRect(x: 1130, y: 156, width: 300, height: 82))
        XCTAssertEqual(SubtitleLayout.contentRect(anchor: anchor, size: size, alignment: .center, textWidth: textWidth),
                       CGRect(x: 1130, y: 156, width: 300, height: 82))
        let left = SubtitleLayout.contentRect(anchor: anchor, size: size, alignment: .left, textWidth: textWidth)
        XCTAssertEqual(left, CGRect(x: 762, y: 156, width: 300, height: 82))
        let right = SubtitleLayout.contentRect(anchor: anchor, size: size, alignment: .right, textWidth: textWidth)
        XCTAssertEqual(right, CGRect(x: 1498, y: 156, width: 300, height: 82))
        // The text's left (right) edge stays put as the caption grows.
        let grown = CGSize(width: 900, height: 82)
        XCTAssertEqual(SubtitleLayout.contentRect(anchor: anchor, size: grown, alignment: .left, textWidth: textWidth).minX, left.minX)
        XCTAssertEqual(SubtitleLayout.contentRect(anchor: anchor, size: grown, alignment: .right, textWidth: textWidth).maxX, right.maxX)
        // The block always stays inside the window (column ≤ window inner width), even next to a screen edge.
        let edgeAnchor = SubtitleLayout.clampAnchor(CGPoint(x: 200, y: 156.4), metrics: metrics, in: wide)
        let edgeWidth = SubtitleLayout.effectiveTextWidth(anchor: edgeAnchor, screen: wide)
        let window = SubtitleLayout.windowFrame(anchor: edgeAnchor, size: SubtitleLayout.windowSize(metrics: metrics, textWidth: edgeWidth))
        for alignment in SubtitleAlignment.allCases {
            let rect = SubtitleLayout.contentRect(anchor: edgeAnchor, size: CGSize(width: 200, height: 82), alignment: alignment, textWidth: edgeWidth)
            XCTAssertTrue(window.contains(rect), "\(alignment) \(rect) in \(window)")
            XCTAssertTrue(wide.visibleFrame.contains(rect), "\(alignment) on screen")
        }
        // The hover bar stays centred on the anchor whatever the alignment.
        XCTAssertEqual(SubtitleLayout.barRect(anchor: anchor, contentRect: left, windowFrame: window).midX, anchor.x)
    }

    func testFrozenBarOffset() {
        let window = CGRect(x: 0, y: 148, width: 1588, height: 200)
        let fresh = CGRect(x: 0, y: 246, width: 460, height: 32)
        XCTAssertEqual(SubtitleLayout.frozenBarOffset(nil, fresh: fresh, windowFrame: window), 98, "first value: where it appears")
        XCTAssertEqual(SubtitleLayout.frozenBarOffset(98, fresh: fresh.offsetBy(dx: 0, dy: 40), windowFrame: window), 98,
                       "caption changes do not move it")
        let smaller = CGRect(x: 0, y: 148, width: 1588, height: 120)
        XCTAssertEqual(SubtitleLayout.frozenBarOffset(98, fresh: fresh, windowFrame: smaller), 80, "kept inside a smaller window")
    }
}
final class SubtitleLineScaleTests: XCTestCase {
    func testDefaultsKeepTheLegacyGeometry() {
        let metrics = SubtitleMetrics(fontScale: 1, extraLines: 2)
        XCTAssertEqual(metrics.primaryFontSize, 30)
        XCTAssertEqual(metrics.secondaryFontSize, 17)
        XCTAssertEqual(metrics.sourceOnlyFontSize, 30)
        XCTAssertEqual(metrics.extraFontSize, 21.9, accuracy: 1e-9)
        XCTAssertEqual(metrics.primaryLineHeight, 39)
        XCTAssertEqual(metrics.secondaryLineHeight, 23)
        XCTAssertEqual(metrics.extraLineHeight, 29)
        XCTAssertEqual(metrics.lineGap, 4)
        XCTAssertEqual(metrics.textBlockMaxHeight, 210)
        XCTAssertEqual(metrics.windowHeight, 266)
    }

    func testIndependentScalesUseTheScreenBaseAndOverallScale() {
        let metrics = SubtitleMetrics(fontScale: 1.5, maxLines: 3, primaryBase: 36, extraLines: 2,
                                      sourceScale: 1.4, primaryScale: 0.6, extraScale: 2)
        XCTAssertEqual(metrics.primaryFontSize, 32.4, accuracy: 1e-9)
        XCTAssertEqual(metrics.secondaryFontSize, 42.84, accuracy: 1e-9)
        XCTAssertEqual(metrics.extraFontSize, 78.84, accuracy: 1e-9)
        XCTAssertEqual(metrics.primaryLineHeight, 42)
        XCTAssertEqual(metrics.secondaryLineHeight, 57)
        XCTAssertEqual(metrics.extraLineHeight, 103)
        XCTAssertEqual(metrics.extraStrokeWidth, 78.84 * 0.08, accuracy: 1e-9)
        XCTAssertEqual(metrics.lineGap, 78.84 * 4 / 30, accuracy: 1e-9)
        let plate = metrics.fixedPlateSize(textWidth: 480, display: .bilingual)
        XCTAssertEqual(plate.height, 3 * (42 + 57) + 2 * 103 + 3 * metrics.lineGap + 2 * SubtitleMetrics.platePadV,
                       accuracy: 1e-9)
        XCTAssertEqual(metrics.textBlockMaxHeight, plate.height)
        XCTAssertEqual(metrics.windowHeight, plate.height + 56)
        let screen = SubtitleScreen(id: 1, frame: CGRect(x: 0, y: 0, width: 1280, height: 720),
                                    visibleFrame: CGRect(x: 0, y: 0, width: 1280, height: 700))
        let layout = SubtitleLayout.effectiveLayout(metrics: metrics, in: screen)
        XCTAssertEqual(layout.extraLines, 0)
        XCTAssertEqual(layout.maxLines, 2)
        let fitted = metrics.withExtraLines(layout.extraLines).withMaxLines(layout.maxLines)
        XCTAssertLessThanOrEqual(fitted.windowHeight, screen.visibleFrame.height / 2)
        XCTAssertEqual(fitted.primaryFontSize, metrics.primaryFontSize)
        XCTAssertEqual(fitted.secondaryFontSize, metrics.secondaryFontSize)
        XCTAssertEqual(fitted.extraFontSize, metrics.extraFontSize)
    }

    func testSameSizeFollowsFinalPrimaryAndEqualTranslationSizeOnlyMatchesTranslations() {
        let same = SubtitleMetrics(fontScale: 1.6, extraLines: 2, sourceScale: 0.6, primaryScale: 1.5, extraScale: 2, sameSize: true)
        XCTAssertEqual(same.primaryFontSize, 72)
        XCTAssertEqual(same.secondaryFontSize, 72)
        XCTAssertEqual(same.sourceOnlyFontSize, 72)
        XCTAssertEqual(same.extraFontSize, 72)
        XCTAssertEqual(same.extraLineHeight, same.primaryLineHeight)
        XCTAssertEqual(same.withExtraLines(1).withMaxLines(1).secondaryFontSize, 72)
        let translations = SubtitleMetrics(fontScale: 1.6, extraLines: 2, equalTranslationSize: true,
                                            sourceScale: 0.6, primaryScale: 1.5, extraScale: 2)
        XCTAssertEqual(translations.extraFontSize, 72)
        XCTAssertEqual(translations.secondaryFontSize, 17 * 1.6 * 0.6, accuracy: 1e-9)
    }

    func testLayoutBudgetsOnlyTheActiveDisplayMode() {
        let screen = SubtitleScreen(id: 1, frame: CGRect(x: 0, y: 0, width: 1280, height: 720),
                                    visibleFrame: CGRect(x: 0, y: 0, width: 1280, height: 700))
        let translation = SubtitleMetrics(fontScale: 1, maxLines: 3, extraLines: 2, sourceScale: 2, display: .translation)
        let baseline = SubtitleMetrics(fontScale: 1, maxLines: 3, extraLines: 2, display: .translation)
        let translationFit = SubtitleLayout.effectiveLayout(metrics: translation, in: screen)
        XCTAssertEqual(translationFit.maxLines, 3)
        XCTAssertEqual(translationFit.extraLines, 2)
        XCTAssertEqual(translation.windowHeight, baseline.windowHeight)

        let bilingual = SubtitleMetrics(fontScale: 1, maxLines: 3, extraLines: 2, sourceScale: 2, display: .bilingual)
        let bilingualFit = SubtitleLayout.effectiveLayout(metrics: bilingual, in: screen)
        XCTAssertEqual(bilingualFit.maxLines, 3)
        XCTAssertEqual(bilingualFit.extraLines, 0)

        let source = SubtitleMetrics(fontScale: 1, maxLines: 3, extraLines: 2, sourceScale: 2, primaryScale: 2, extraScale: 2,
                                     display: .source)
        let sourceFit = SubtitleLayout.effectiveLayout(metrics: source, in: screen)
        XCTAssertEqual(sourceFit.maxLines, 3)
        XCTAssertEqual(sourceFit.extraLines, 0)
        XCTAssertEqual(source.windowHeight, source.withExtraLines(0).windowHeight)
    }

    func testSourceOnlyColumnAndClampsIgnoreThePrimaryScale() {
        let frame = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let screen = SubtitleScreen(id: 1, frame: frame, visibleFrame: frame)
        let metrics = SubtitleMetrics(fontScale: 1, primaryScale: 0.6, display: .source)
        let centre = SubtitleLayout.defaultAnchor(screen: screen)
        XCTAssertEqual(SubtitleLayout.effectiveTextWidth(anchor: centre, screen: screen,
                                                         primaryFontSize: metrics.columnFontSize), 768)
        let half = 768 / 2 + SubtitleMetrics.platePadH + SubtitleMetrics.edge
        let left = SubtitleLayout.clampAnchor(centre, metrics: metrics, in: screen, edgePinned: .left)
        let right = SubtitleLayout.clampAnchor(centre, metrics: metrics, in: screen, edgePinned: .right)
        XCTAssertEqual(left.x, frame.minX + half)
        XCTAssertEqual(right.x, frame.maxX - half)
    }

    func testScaleBoundsStepAndSourceOnlyPlate() throws {
        let parsed = try XCTUnwrap(SubtitleConfig(json: ["sourceScale": 3, "primaryScale": 0, "extraScale": 1.26, "sameSize": true]))
        XCTAssertEqual(parsed.sourceScale, 2)
        XCTAssertEqual(parsed.primaryScale, 0.6)
        XCTAssertEqual(parsed.extraScale, 1.3)
        XCTAssertEqual(parsed.sameSize, true)
        let invalid = try XCTUnwrap(SubtitleConfig(json: ["sourceScale": false, "primaryScale": Double.infinity, "extraScale": "1.5", "sameSize": 1]))
        XCTAssertEqual(invalid, SubtitleConfig())
        let metrics = SubtitleMetrics(fontScale: 1.6, sourceScale: 3, primaryScale: 0, extraScale: .nan, display: .source)
        XCTAssertEqual(metrics.sourceScale, 2)
        XCTAssertEqual(metrics.primaryScale, 0.6)
        XCTAssertEqual(metrics.extraScale, 1)
        XCTAssertEqual(metrics.sourceOnlyFontSize, 96)
        let source = metrics.fixedPlateSize(textWidth: 480, display: .source)
        XCTAssertEqual(source.height, 2 * 123 + 2 * SubtitleMetrics.platePadV)
        XCTAssertEqual(metrics.textBlockMaxHeight, source.height)
    }
}

final class SubtitleTextColorTests: XCTestCase {
    func testSubtitleTextColorAcceptsExplicitResetAndCanonicalRGB() throws {
        XCTAssertEqual(try XCTUnwrap(SubtitleConfig(json: ["textColor": "auto"])).textColor, .automatic)
        XCTAssertEqual(try XCTUnwrap(SubtitleConfig(json: ["textColor": "#000000"])).textColor,
                       .rgb(red: 0, green: 0, blue: 0))
        XCTAssertEqual(try XCTUnwrap(SubtitleConfig(json: ["textColor": "#FFFFFF"])).textColor,
                       .rgb(red: 255, green: 255, blue: 255))
        XCTAssertEqual(try XCTUnwrap(SubtitleConfig(json: ["textColor": "#3B82F6"])).textColor,
                       .rgb(red: 59, green: 130, blue: 246))
    }

    func testSubtitleTextColorIgnoresInvalidAndMissingValues() throws {
        XCTAssertNil(try XCTUnwrap(SubtitleConfig(json: [:])).textColor)
        for invalid: Any in [NSNull(), 123_456, true, "AUTO", "white", "FFFFFF", "#fff", "#ffffff",
                             "#FFFFFF00", "#+AB012", "#GG0000", " #FFFFFF", "#FFFFFF\n"] {
            let config = try XCTUnwrap(SubtitleConfig(json: ["textColor": invalid, "backdrop": true]))
            XCTAssertNil(config.textColor, "\(invalid)")
            XCTAssertEqual(config.backdrop, true)
        }
    }
}

final class SubtitleExtraMaxLinesTests: XCTestCase {
    func testExtraSlotLineCountsDecodeIndependently() throws {
        let second = try XCTUnwrap(SubtitleConfig(json: ["secondTranslationMaxLines": 2]))
        XCTAssertEqual(second.secondTranslationMaxLines, 2)
        XCTAssertNil(second.thirdTranslationMaxLines)

        let third = try XCTUnwrap(SubtitleConfig(json: ["secondTranslationMaxLines": true, "thirdTranslationMaxLines": 2]))
        XCTAssertNil(third.secondTranslationMaxLines)
        XCTAssertEqual(third.thirdTranslationMaxLines, 2)

        for invalid: Any in [0, 3, 1.5, "2", Double.greatestFiniteMagnitude] {
            let parsed = try XCTUnwrap(SubtitleConfig(json: [
                "secondTranslationMaxLines": invalid, "thirdTranslationMaxLines": invalid,
            ]))
            XCTAssertEqual(parsed, SubtitleConfig())
        }
    }

    func testExtraSlotsShortenBeforeAnExtraLanguageIsHidden() {
        let full = SubtitleMetrics(fontScale: 1, extraLines: 2, secondTranslationMaxLines: 2, thirdTranslationMaxLines: 2)
        let defaults = SubtitleMetrics(fontScale: 1, extraLines: 2)
        func fit(withHalfScreenHeight height: CGFloat) -> SubtitleMetrics {
            let frame = CGRect(x: 0, y: 0, width: 1_280, height: 2 * height)
            return SubtitleLayout.effectiveLayout(metrics: full, in: SubtitleScreen(id: 1, frame: frame, visibleFrame: frame))
        }

        XCTAssertEqual(full.textBlockMaxHeight, defaults.textBlockMaxHeight + 2 * full.extraLineHeight)
        let spacious = fit(withHalfScreenHeight: full.windowHeight)
        XCTAssertEqual(spacious.secondTranslationMaxLines, 2)
        XCTAssertEqual(spacious.thirdTranslationMaxLines, 2)

        let narrower = fit(withHalfScreenHeight: full.windowHeight - full.extraLineHeight + 1)
        XCTAssertEqual(narrower.extraLines, 2)
        XCTAssertEqual(narrower.secondTranslationMaxLines, 2)
        XCTAssertEqual(narrower.thirdTranslationMaxLines, 1)
        XCTAssertEqual(narrower.windowHeight, full.windowHeight - full.extraLineHeight)

        let tight = fit(withHalfScreenHeight: defaults.windowHeight)
        XCTAssertEqual(tight.extraLines, 2)
        XCTAssertEqual(tight.secondTranslationMaxLines, 1)
        XCTAssertEqual(tight.thirdTranslationMaxLines, 1)
        XCTAssertEqual(tight.maxLines, full.maxLines)

        let crampedLimit = defaults.windowHeight - 1
        let cramped = fit(withHalfScreenHeight: crampedLimit)
        XCTAssertEqual(cramped.extraLines, 1)
        XCTAssertEqual(cramped.secondTranslationMaxLines, 2)
        XCTAssertEqual(cramped.maxLines, full.maxLines)
        XCTAssertLessThanOrEqual(cramped.windowHeight, crampedLimit)

        let narrowerLimit = defaults.windowHeight - defaults.lineGap - 1
        let singleLine = fit(withHalfScreenHeight: narrowerLimit)
        XCTAssertEqual(singleLine.extraLines, 1)
        XCTAssertEqual(singleLine.secondTranslationMaxLines, 1)
        XCTAssertLessThanOrEqual(singleLine.windowHeight, narrowerLimit)
    }
}
