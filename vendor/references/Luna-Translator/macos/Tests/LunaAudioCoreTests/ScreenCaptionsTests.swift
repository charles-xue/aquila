import XCTest
@testable import LunaAudioCore

final class ScreenCaptionsTests: XCTestCase {
    func testEqualTranslationMetricsDriveTheHeightLimitAndKeepOriginalSize() {
        let base = SubtitleMetrics(fontScale: 1.6, maxLines: 3, extraLines: 2)
        let equal = SubtitleMetrics(fontScale: 1.6, maxLines: 3, extraLines: 2, equalTranslationSize: true)
        XCTAssertEqual(equal.extraFontSize, equal.primaryFontSize)
        XCTAssertEqual(equal.extraLineHeight, equal.primaryLineHeight)
        XCTAssertEqual(equal.secondaryFontSize, base.secondaryFontSize)
        let screen = SubtitleScreen(id: 1, frame: CGRect(x: 0, y: 0, width: 1280, height: 980),
                                    visibleFrame: CGRect(x: 0, y: 0, width: 1280, height: 960))
        XCTAssertEqual(SubtitleLayout.effectiveLayout(metrics: base, in: screen).extraLines, 2)
        XCTAssertEqual(SubtitleLayout.effectiveLayout(metrics: equal, in: screen).extraLines, 1)
        for expanded in [false, true] {
            XCTAssertEqual(CaptionPresentation.translationFontSize(expanded: expanded, extra: true, pending: false, equal: true),
                           CaptionPresentation.translationFontSize(expanded: expanded, extra: false, pending: false, equal: false))
        }
        XCTAssertEqual(CaptionPresentation.stripMaxLinesHeight(extraLanguages: 2, equalTranslationSize: true), 72)
    }

    func testFixedPlateReservesSlotsAndTheWholePlateIsTheHitRect() {
        let metrics = SubtitleMetrics(fontScale: 1, maxLines: 3, extraLines: 2)
        let size = metrics.fixedPlateSize(textWidth: 480, display: .bilingual)
        XCTAssertEqual(size.width, 480)
        XCTAssertEqual(size.height, metrics.textBlockMaxHeight)
        XCTAssertEqual(metrics.fixedPlateSize(textWidth: 480, display: .translation).height,
                       size.height - 3 * metrics.secondaryLineHeight - metrics.lineGap)
        XCTAssertEqual(metrics.fixedPlateSize(textWidth: 480, display: .source).height,
                       3 * metrics.primaryLineHeight + 2 * SubtitleMetrics.platePadV)
        let anchor = CGPoint(x: 500, y: 72)
        let bottom = SubtitleLayout.contentRect(anchor: anchor, size: size)
        XCTAssertTrue(bottom.contains(CGPoint(x: 265, y: 76)))
        XCTAssertEqual(bottom.minY, 72)
        XCTAssertEqual(SubtitleLayout.contentRect(anchor: anchor, size: size, topEdge: 700).maxY, 700)
    }

    func testProjectionPromotesAssignedTextAndCompletionAndFallsBackForUnavailableLanguage() throws {
        let snapshot = try CaptionSnapshot(json: [
            "sessionId": "meeting-1", "status": "recording", "stackedExtraCount": 2,
            "screenLanguages": ["ko", "ja"],
            "rows": [
                ["id": "1", "source": "source", "sourceDone": true, "translation": "Hello", "translationDone": true,
                 "translations": [["language": "en", "text": "Hello"], ["language": "de", "text": "Hallo"]],
                 "screenTranslations": [["language": "ko", "text": "안녕하세요", "done": false]],
                 "screenSource": ["language": "zh", "text": "你好"]]
            ]
        ])
        let assigned = SubtitleScreenOverride.project(snapshot, language: "ko")
        XCTAssertEqual(assigned.rows.first?.translation, "안녕하세요")
        XCTAssertEqual(assigned.rows.first?.translationDone, false)
        XCTAssertEqual(assigned.rows.first?.source, "你好")
        XCTAssertEqual(assigned.extraLanguageCount, 0)
        XCTAssertEqual(assigned.stackedExtraCount, 0)
        XCTAssertEqual(SubtitleScreenOverride.project(snapshot, language: "ja").rows.first?.translation, "")
        XCTAssertEqual(SubtitleScreenOverride.project(snapshot, language: "fr"), snapshot)
        XCTAssertEqual(SubtitleScreenOverride.project(snapshot, language: nil), snapshot)
    }

    func testScreenOnlyMeetingRowShowsOnItsAssignedScreenBeforeThePrimaryArrives() throws {
        let snapshot = try CaptionSnapshot(json: [
            "sessionId": "meeting-1", "kind": "meeting", "status": "recording", "display": "translation",
            "screenLanguages": ["ja", "ko"],
            "rows": [
                ["id": "previous", "translation": "Previous primary"],
                ["id": "preview", "source": "", "translation": "", "speaker": "Bob",
                 "screenTranslations": [["language": "ja", "text": "こんにちは", "done": true]]],
            ]
        ])
        let assigned = SubtitleScreenOverride.project(snapshot, language: "ja")
        XCTAssertEqual(SubtitleContent.lines(rows: assigned.rows, display: .translation)?.rowId, "preview")
        XCTAssertEqual(FullscreenCaptionLayout.recent(assigned).map(\.translation), ["こんにちは"])
        let pending = SubtitleScreenOverride.project(snapshot, language: "ko")
        XCTAssertTrue(FullscreenCaptionLayout.recent(pending).isEmpty)
        for fallback: String? in [nil, "fr"] {
            let primary = SubtitleScreenOverride.project(snapshot, language: fallback)
            XCTAssertEqual(primary.rows.map(\.id), ["previous"])
        }
    }

    func testFullscreenUsesTheWholeFrameAndPicksTheNewestReadableRows() {
        let frame = CGRect(x: -1440, y: 130, width: 1440, height: 900)
        let layout = FullscreenCaptionLayout(screenFrame: frame)
        XCTAssertEqual(layout.frame, frame)
        XCTAssertEqual(layout.textWidth, 1209.6, accuracy: 0.01)
        XCTAssertEqual(layout.fontSize, 61)
        let rows = (1...5).map { CaptionRow(id: String($0), source: "原文", translation: $0 == 5 ? "" : "translation",
                                             sourceDone: true, translationDone: true) }
        var snapshot = CaptionSnapshot(sessionId: "meeting-1", status: .recording, display: .translation, rows: rows)
        XCTAssertTrue(FullscreenCaptionLayout.isLive(snapshot))
        XCTAssertEqual(FullscreenCaptionLayout.recent(snapshot).map(\.id), ["2", "3", "4"])
        snapshot.display = .bilingual
        XCTAssertEqual(FullscreenCaptionLayout.recent(snapshot).map(\.id), ["3", "4", "5"])
        snapshot.status = .finished
        XCTAssertFalse(FullscreenCaptionLayout.isLive(snapshot))
    }

    func testFullscreenRendersReadableExtrasInOrderForThePrimaryAndUnavailableAssignments() throws {
        let snapshot = try CaptionSnapshot(json: [
            "sessionId": "meeting-1", "status": "recording", "display": "bilingual", "screenLanguages": ["ko"],
            "rows": [
                ["id": "1", "source": "你好", "translation": "Hello",
                 "translations": [["language": "en", "text": "Hello"], ["language": "de", "text": "Hallo"], ["language": "ja", "text": "こんにちは"]],
                 "screenTranslations": [["language": "ko", "text": "안녕하세요"]]],
                ["id": "2", "translations": [["language": "en", "text": ""], ["language": "de", "text": "Noch da"], ["language": "ja", "text": ""]]],
            ]
        ])
        for fallback: String? in [nil, "fr"] {
            let primary = SubtitleScreenOverride.project(snapshot, language: fallback)
            let rows = FullscreenCaptionLayout.recent(primary)
            XCTAssertEqual(rows.map(\.id), ["1", "2"])
            XCTAssertEqual(rows.map { FullscreenCaptionLayout.extraLines(for: $0, display: .bilingual) }, [["Hallo", "こんにちは"], ["Noch da"]])
            XCTAssertEqual(rows.map { FullscreenCaptionLayout.extraLines(for: $0, display: .translation) }, [["Hallo", "こんにちは"], ["Noch da"]])
            XCTAssertTrue(rows.allSatisfy { FullscreenCaptionLayout.extraLines(for: $0, display: .source).isEmpty })
        }
        let assigned = SubtitleScreenOverride.project(snapshot, language: "ko")
        XCTAssertEqual(assigned.rows.first?.translation, "안녕하세요")
        XCTAssertTrue(FullscreenCaptionLayout.recent(assigned).allSatisfy { FullscreenCaptionLayout.extraLines(for: $0, display: assigned.display).isEmpty })
    }

    func testFullScreenExitAndConfigDecodeBySessionAndUuid() throws {
        let uuid = "A1000000-0000-0000-0000-000000000001"
        let config = try XCTUnwrap(SubtitleConfig(json: [
            "equalTranslationSize": true, "backdropSizing": "fixed",
            "screenOverrides": [uuid.lowercased(): ["mode": "fullscreen", "language": "ja"]],
            "fullscreenExit": ["sessionId": "meeting-1", "screens": [uuid.lowercased(), "invalid"]],
        ]))
        XCTAssertEqual(config.equalTranslationSize, true)
        XCTAssertEqual(config.backdropSizing, .fixed)
        XCTAssertEqual(config.screenOverrides?[uuid], SubtitleScreenOverride(language: "ja", mode: .fullscreen))
        XCTAssertEqual(config.fullscreenExit?.sessionId, "meeting-1")
        XCTAssertEqual(config.fullscreenExit?.screens, [uuid])
        let command = try JSONSerialization.data(withJSONObject: ["cmd": "island.exitFullscreen", "displayId": 3, "sessionId": "meeting-1"])
        XCTAssertEqual(try ControlParser.parse(command).command, .islandExitFullscreen(displayId: 3, sessionId: "meeting-1"))
    }
}
