import Foundation
@testable import LunaAudioCore
import XCTest

final class StringsTests: XCTestCase {
    private let placeholder = try! NSRegularExpression(pattern: "\\{\\d+\\}")

    private func placeholders(_ text: String) -> [String] {
        placeholder.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .map { String(text[Range($0.range, in: text)!]) }.sorted()
    }

    func testEveryRowHasFourTranslationsWithTheSourcePlaceholders() {
        for (key, row) in Strings.table {
            XCTAssertEqual(row.count, 4, key)
            for value in row {
                XCTAssertFalse(value.isEmpty, key)
                XCTAssertEqual(placeholders(value), placeholders(key), "\(key) → \(value)")
            }
        }
    }

    /// Every fixed label the island and the bottom subtitles show has a row (no Chinese left in English).
    func testEveryFixedLabelIsTranslated() {
        var sources: [String] = []
        sources += [CaptionOrigin.system, .microphone].map(\.label)
        for microphone in MeetingMicrophone.allCases { sources += [microphone.label, microphone.buttonLabel, microphone.buttonHelp] }
        sources += [IslandStatus.idle, .connecting, .recording, .paused, .processing, .finished, .error].map { CaptionPresentation.statusLabel($0) }
        sources.append(CaptionPresentation.statusLabel(CaptionSnapshot(status: .recording, kind: .meeting)))
        sources += IslandDisplay.allCases.map { CaptionPresentation.displayLabel($0) }
        sources += SubtitleAlignment.allCases.map(\.label)
        sources += [CaptionPresentation.translationPending, CaptionPresentation.listening, CaptionPresentation.emptyHint,
                    CaptionPresentation.islandPreviewLabel,
                    SubtitleContent.pausedLabel, SubtitleContent.previewLabel, SubtitleContent.lockedToast]
        // Island menu / pin (#6 / D7 / D8) and the hover bar's 「⠿ 移动」 / ◐ (#10).
        sources += IslandWidth.allCases.map(\.label)
        // 第22条: the island menu's 悬浮窗位置.
        sources += IslandPlacement.allCases.map(\.label) + ["悬浮窗位置"]
        sources += ["隐藏顶部悬浮窗", "改用底部字幕", "固定展开", "取消固定", "悬浮窗宽度", "更多", "移动", "字幕透明度：{0}"]
        // 第9条 (暂停/继续/结束 on the hover bar) and 第11条 (解锁 on hover).
        sources += ["暂停", "继续", "结束", "再点一次结束", "离开会议（会先在主窗口确认）", SubtitleContent.unlockLabel]
        let han = try! NSRegularExpression(pattern: "\\p{Han}")
        for source in sources {
            XCTAssertNotNil(Strings.table[source], "missing row: \(source)")
            for locale in [UILocale.en, .ko] { // Japanese legitimately uses kanji
                let text = Strings.text(source, locale)
                XCTAssertEqual(han.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text)), 0, "\(locale.rawValue): \(text)")
            }
        }
    }

    /// D13: the desktop surfaces no longer draw 「AI 合成声音」, so the helper has no row for it.
    func testSyntheticTagIsGone() {
        XCTAssertNil(Strings.table["AI 合成声音"])
        XCTAssertEqual(CaptionPresentation.islandPreviewLine(.en), CaptionLine(text: "Top captions will appear here", role: .primary, done: true))
        XCTAssertEqual(CaptionPresentation.islandPreviewLine().text, "顶部字幕会显示在这里")
        // 第20条: the island sample follows 字幕显示 (the same pair as the bottom sample).
        XCTAssertEqual(CaptionPresentation.islandPreviewLines(display: .bilingual),
                       [CaptionLine(text: "This is how your subtitles will look", role: .secondary, done: true),
                        CaptionLine(text: "顶部字幕会显示在这里", role: .primary, done: true)])
        XCTAssertEqual(CaptionPresentation.islandPreviewLines(display: .source),
                       [CaptionLine(text: "This is how your subtitles will look", role: .primary, done: true)])
        XCTAssertEqual(CaptionPresentation.islandPreviewLines(display: .translation, locale: .en),
                       [CaptionPresentation.islandPreviewLine(.en)])
    }

    func testLookupAndFallback() {
        XCTAssertEqual(Strings.text("已暂停", .zhHans), "已暂停")
        XCTAssertEqual(Strings.text("已暂停", .zhHant), "已暫停")
        XCTAssertEqual(Strings.text("已暂停", .en), "Paused")
        XCTAssertEqual(Strings.text("已暂停", .ja), "一時停止中")
        XCTAssertEqual(Strings.text("已暂停", .ko), "일시정지됨")
        XCTAssertEqual(Strings.text("没有这一行", .en), "没有这一行", "unknown keys show the source")
        XCTAssertEqual(Strings.format("字幕对齐：{0}", .en, SubtitleAlignment.left.label(.en)), "Caption alignment: Left")
        XCTAssertEqual(SubtitleContent.previewSample(.en).primary, "Bottom captions will appear here")
        XCTAssertEqual(SubtitleContent.previewSample(.zhHans), SubtitleContent.previewSample)
        // 第20条: the bottom sample follows 字幕显示 too.
        XCTAssertEqual(SubtitleContent.previewSample(.zhHans, display: .bilingual), SubtitleContent.previewSample)
        let source = SubtitleContent.previewSample(.zhHans, display: .source)
        XCTAssertNil(source.secondary)
        XCTAssertEqual(source.primary, SubtitleContent.previewSourceSample)
        XCTAssertFalse(source.primaryIsTranslation)
        let translation = SubtitleContent.previewSample(.en, display: .translation)
        XCTAssertNil(translation.secondary)
        XCTAssertEqual(translation.primary, "Bottom captions will appear here")
        XCTAssertEqual(CaptionPresentation.cardLines(CaptionRow(id: "a", source: "Hi", translation: "", sourceDone: true, translationDone: false),
                                                     display: .translation, locale: .en).map(\.text), ["Translating…"])
        XCTAssertEqual(MeetingMicrophone.requested.buttonHelp(.en), "Hand raised, waiting for the host")
        XCTAssertEqual(CaptionPresentation.statusLabel(CaptionSnapshot(status: .paused, kind: .meeting), locale: .ja), "会議中")
    }

    func testIslandConfigLocaleIsOptionalAndLenient() throws {
        XCTAssertNil(try IslandConfig(json: ["visible": true]).locale, "older shells send none: the helper keeps 简体中文")
        XCTAssertEqual(try IslandConfig(json: ["visible": true, "locale": "zh-Hant"]).locale, .zhHant)
        XCTAssertNil(try IslandConfig(json: ["visible": true, "locale": "fr"]).locale, "an unknown locale is ignored, never an error")
        XCTAssertNil(try IslandConfig(json: ["visible": true, "locale": 3]).locale)
        XCTAssertEqual(UILocale.allCases.map(\.rawValue), ["zh-Hans", "zh-Hant", "en", "ja", "ko"])
    }

    func testLocaleContractFixture() throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
        let data = try Data(contentsOf: fixtures.appendingPathComponent("island-config-locale.json"))
        guard case let .islandConfig(config) = try ControlParser.parse(data).command else { return XCTFail() }
        XCTAssertEqual(config.locale, .ja)
        XCTAssertEqual(config.display, .translation)
        XCTAssertEqual(config.surface, .island)
    }
}
