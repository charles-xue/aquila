import CoreGraphics
import Foundation
@testable import LunaAudioCore
import XCTest

/// 多语言字幕 (capability `captionLanguages`): rows with several translation languages, the island strip / cards,
/// the bottom subtitles' lines, metrics and fitting, and the fallback for rows without them (older pages).
final class CaptionLanguagesTests: XCTestCase {
    private func entry(_ language: String, _ label: String, _ text: String, done: Bool = true) -> [String: Any] {
        ["language": language, "label": label, "text": text, "done": done]
    }

    private func row(_ id: String = "r", source: String = "你好", translation: String = "Hello", done: Bool = true,
                     extras: [CaptionTranslation] = []) -> CaptionRow {
        let translations = extras.isEmpty ? [] : [CaptionTranslation(language: "en", label: "英", text: translation, done: done)] + extras
        return CaptionRow(id: id, source: source, translation: translation, sourceDone: true, translationDone: done,
                          translations: translations)
    }

    private let ja = CaptionTranslation(language: "ja", label: "日", text: "こんにちは", done: true)
    private let ko = CaptionTranslation(language: "ko", label: "韩", text: "안녕하세요", done: true)

    // MARK: decoding

    func testCapabilityName() {
        XCTAssertEqual(HelperCapability.captionLanguages, "captionLanguages")
    }

    func testDecodesTranslationsLenientlyPrimaryFirst() throws {
        let json: [String: Any] = [
            "id": "u1", "source": "你好", "translation": "Hello", "sourceDone": true, "translationDone": true,
            "translations": [
                entry("en", "英", "Hello"), "garbage", ["label": "no language"], entry("ja", "日", "こんにちは"),
                entry("ja", "x", "dup"), entry("ko", "韩", "", done: false), entry("fr", "法", "Bonjour"),
            ],
        ]
        let row = try XCTUnwrap(CaptionRow(json: json))
        XCTAssertEqual(row.translations.map(\.language), ["en", "ja", "ko"], "malformed and duplicate entries skipped, at most 3")
        XCTAssertEqual(row.primaryLabel, "英")
        XCTAssertEqual(row.extraTranslations, [CaptionTranslation(language: "ja", label: "日", text: "こんにちは", done: true),
                                               CaptionTranslation(language: "ko", label: "韩", text: "", done: false)])
    }

    func testOlderAndSingleLanguageRowsArePlainRows() throws {
        let plain = try XCTUnwrap(CaptionRow(json: ["id": "u1", "source": "你好", "translation": "Hello", "sourceDone": true, "translationDone": true]))
        XCTAssertEqual(plain.translations, [])
        XCTAssertNil(plain.primaryLabel)
        let single = try XCTUnwrap(CaptionRow(json: ["id": "u1", "translation": "Hello", "translations": [entry("en", "英", "Hello")]]))
        XCTAssertEqual(single.translations, [], "one language alone is a plain row")
        let bad = try XCTUnwrap(CaptionRow(json: ["id": "u1", "translation": "Hello", "translations": "nope"]))
        XCTAssertEqual(bad.translations, [])
        // The first entry is the primary: when it is malformed the row stays plain (ja is never taken for the primary).
        let noPrimary = try XCTUnwrap(CaptionRow(json: ["id": "u1", "translation": "Hello", "translations": [
            ["label": "英", "text": "Hello"], entry("ja", "日", "こんにちは"), entry("ko", "韩", "안녕"),
        ]]))
        XCTAssertEqual(noPrimary.translations, [])
        // A long label is capped at 16 characters.
        XCTAssertEqual(CaptionTranslation(language: "en", label: String(repeating: "长", count: 30), text: "", done: false).label.count, 16)
    }

    func testSnapshotExtraLanguageCount() throws {
        let snapshot = try CaptionSnapshot(json: ["status": "recording", "display": "bilingual", "rows": [
            ["id": "a", "translation": "A"],
            ["id": "b", "translation": "B", "translations": [entry("en", "英", "B"), entry("ja", "日", "ビ"), entry("ko", "韩", "비")]],
        ]])
        XCTAssertEqual(snapshot.extraLanguageCount, 2)
        XCTAssertEqual(CaptionSnapshot(rows: [row()]).extraLanguageCount, 0)
    }

    // MARK: island

    func testStripStacksEveryLanguageWithItsLabel() {
        let lines = CaptionPresentation.stripLines(rows: [row(extras: [ja, ko])], display: .bilingual)
        XCTAssertEqual(lines, [
            CaptionLine(text: "你好", role: .secondary, done: true),
            CaptionLine(text: "Hello", role: .primary, done: true, label: "英"),
            CaptionLine(text: "こんにちは", role: .primary, done: true, label: "日", extra: true),
            CaptionLine(text: "안녕하세요", role: .primary, done: true, label: "韩", extra: true),
        ], "原文 → 主要 → 其他, at most 4 lines")
        let translation = CaptionPresentation.stripLines(rows: [row(extras: [ja])], display: .translation)
        XCTAssertEqual(translation.map(\.text), ["Hello", "こんにちは"])
        XCTAssertEqual(CaptionPresentation.stripLines(rows: [row(extras: [ja])], display: .source).map(\.text), ["你好"], "原文 has no translations")
    }

    func testStripPendingExtraShowsTranslatingAndEndedEmptyIsDropped() {
        let pending = CaptionTranslation(language: "ja", label: "日", text: "", done: false)
        let ended = CaptionTranslation(language: "ko", label: "韩", text: "  ", done: true)
        let lines = CaptionPresentation.stripLines(rows: [row(extras: [pending, ended])], display: .bilingual, locale: .zhHans)
        XCTAssertEqual(lines.last, CaptionLine(text: "翻译中…", role: .pending, done: false, label: "日", extra: true))
        XCTAssertEqual(lines.count, 3)
    }

    func testStripWithoutTranslationsIsUnchanged() {
        let plain = CaptionRow(id: "r", source: "你好", translation: "Hello", sourceDone: true, translationDone: true)
        XCTAssertEqual(CaptionPresentation.stripLines(rows: [plain], display: .bilingual), [
            CaptionLine(text: "你好", role: .secondary, done: true),
            CaptionLine(text: "Hello", role: .primary, done: true),
        ])
        XCTAssertEqual(CaptionPresentation.cardLines(plain, display: .bilingual).compactMap(\.label), [])
    }

    func testStripHeightsGrowPerExtraLanguage() {
        XCTAssertEqual(CaptionPresentation.stripMaxLinesHeight(extraLanguages: 0), 34, "today's 15 + 19")
        XCTAssertEqual(CaptionPresentation.stripMaxLinesHeight(extraLanguages: 1), 51)
        XCTAssertEqual(CaptionPresentation.stripMaxLinesHeight(extraLanguages: 2), 68)
        XCTAssertEqual(CaptionPresentation.stripMaxLinesHeight(extraLanguages: 5), 68, "capped at 2 extras")
        let lines = CaptionPresentation.stripLines(rows: [row(extras: [ja, ko])], display: .bilingual)
        XCTAssertEqual(lines.reduce(0) { $0 + CaptionPresentation.stripLineHeight($1) }, CaptionPresentation.stripMaxLinesHeight(extraLanguages: 2))
    }

    func testCardsStackTheSameLanguages() {
        let lines = CaptionPresentation.cardLines(row(extras: [ja, CaptionTranslation(language: "ko", label: "韩", text: "", done: false)]), display: .bilingual)
        XCTAssertEqual(lines.map(\.text), ["你好", "Hello", "こんにちは", "翻译中…"])
        XCTAssertEqual(lines.map(\.label), [nil, "英", "日", "韩"])
        XCTAssertEqual(CaptionPresentation.cardLines(row(extras: [ja]), display: .source).count, 1)
    }

    func testIslandPreviewWithExtraLanguages() {
        XCTAssertEqual(CaptionPresentation.islandPreviewLines(display: .bilingual, locale: .zhHans),
                       CaptionPresentation.islandPreviewLines(display: .bilingual, locale: .zhHans, extraLanguages: 0))
        let lines = CaptionPresentation.islandPreviewLines(display: .bilingual, locale: .zhHans, extraLanguages: 2)
        XCTAssertEqual(lines.count, 4)
        XCTAssertTrue(lines.suffix(2).allSatisfy(\.extra))
        XCTAssertEqual(CaptionPresentation.islandPreviewLines(display: .source, locale: .zhHans, extraLanguages: 2).count, 1)
    }

    // MARK: bottom subtitles

    func testSubtitleLinesCarryExtrasAndTheSignatureSeesThem() throws {
        let lines = try XCTUnwrap(SubtitleContent.lines(rows: [row(extras: [ja, ko])], display: .bilingual))
        XCTAssertEqual(lines.secondary, "你好")
        XCTAssertEqual(lines.primary, "Hello")
        XCTAssertEqual(lines.extras, ["こんにちは", "안녕하세요"])
        let pending = try XCTUnwrap(SubtitleContent.lines(rows: [row(extras: [CaptionTranslation(language: "ja", label: "日", text: "", done: false)])], display: .bilingual))
        XCTAssertNotEqual(lines.signature, pending.signature, "an extra changing restarts the 5 s fade")
        XCTAssertEqual(pending.extras, [""], "a pending extra keeps its line")
        XCTAssertEqual(try XCTUnwrap(SubtitleContent.lines(rows: [row(extras: [ja])], display: .translation)).extras, ["こんにちは"])
        XCTAssertEqual(try XCTUnwrap(SubtitleContent.lines(rows: [row(extras: [ja])], display: .source)).extras, [])
        // Without extras the signature is the one of before.
        let plain = SubtitleLines(rowId: "r", secondary: "a", primary: "b", primaryIsTranslation: true)
        XCTAssertEqual(plain.signature, "r\u{1}a\u{1}b")
    }

    func testBilingualHoldLooksOnlyAtThePrimary() {
        let now = Date(timeIntervalSince1970: 1000)
        let held = row("a", extras: [ja])
        // Newer row: no primary translation yet, but an extra language already has text.
        let newer = CaptionRow(id: "b", source: "新的一句", translation: "", sourceDone: true, translationDone: false, translations: [
            CaptionTranslation(language: "en", label: "英", text: "", done: false),
            CaptionTranslation(language: "ja", label: "日", text: "新しい文", done: false),
        ])
        var clock = SourceOnlyClock()
        clock.observe([held, newer], now: now)
        XCTAssertEqual(clock.since.keys.sorted(), ["b"], "source-only by the primary translation")
        let picked = SubtitleContent.lines(rows: [held, newer], display: .bilingual, now: now.addingTimeInterval(1), holdSince: clock.since)
        XCTAssertEqual(picked?.rowId, "a", "the held row stays up with its extras")
        XCTAssertEqual(picked?.extras, ["こんにちは"])
        let switched = SubtitleContent.lines(rows: [held, newer], display: .bilingual, now: now.addingTimeInterval(3), holdSince: clock.since)
        XCTAssertEqual(switched?.rowId, "b")
        XCTAssertEqual(switched?.extras, ["新しい文"])
    }

    func testMetricsKeepRoomForExtras() {
        let base = SubtitleMetrics(fontScale: 1, maxLines: 2)
        let two = SubtitleMetrics(fontScale: 1, maxLines: 2, extraLines: 2)
        XCTAssertEqual(two.extraFontSize, 30 * 0.73, accuracy: 1e-9)
        XCTAssertEqual(two.extraLineHeight, (30 * 0.73 * 1.3).rounded(.up))
        XCTAssertEqual(two.textBlockMaxHeight - base.textBlockMaxHeight, 2 * (two.lineGap + two.extraLineHeight), accuracy: 1e-9)
        XCTAssertEqual(base.withExtraLines(1).extraLines, 1)
        XCTAssertEqual(two.withMaxLines(1).extraLines, 2, "withMaxLines keeps the extras")
        XCTAssertEqual(SubtitleMetrics(fontScale: 1, extraLines: 9).extraLines, 2, "capped at 2 extras")
        XCTAssertEqual(base.extraLines, 0)
    }

    func testFittingHidesExtrasBeforeThePrimaryLosesLines() {
        // Without extras: effectiveMaxLines as before.
        let roomy = SubtitleScreen(id: 1, frame: CGRect(x: 0, y: 0, width: 1728, height: 1117), visibleFrame: CGRect(x: 0, y: 0, width: 1728, height: 1080))
        let full = SubtitleMetrics(fontScale: 1.6, maxLines: 3, extraLines: 2)
        let fit = SubtitleLayout.effectiveLayout(metrics: full, in: roomy)
        XCTAssertEqual(fit.maxLines, 3)
        XCTAssertEqual(fit.extraLines, 2, "everything fits on a large screen")

        let small = SubtitleScreen(id: 2, frame: CGRect(x: 0, y: 0, width: 1280, height: 800), visibleFrame: CGRect(x: 0, y: 0, width: 1280, height: 760))
        let plain = SubtitleMetrics(fontScale: 1.6, maxLines: 3)
        XCTAssertEqual(SubtitleLayout.effectiveLayout(metrics: plain, in: small).maxLines, SubtitleLayout.effectiveMaxLines(metrics: plain, in: small))
        XCTAssertEqual(SubtitleLayout.effectiveLayout(metrics: plain, in: small).extraLines, 0)

        // A size where the primary's 3 lines fit alone but not with both extras: extras go first.
        let limit = 0.5 * small.visibleFrame.height
        var found = false
        for fontScale in stride(from: 0.8, through: 1.6, by: 0.1) {
            let m = SubtitleMetrics(fontScale: fontScale, maxLines: 3, extraLines: 2)
            guard m.withExtraLines(0).windowHeight <= limit, m.windowHeight > limit else { continue }
            let fit = SubtitleLayout.effectiveLayout(metrics: m, in: small)
            XCTAssertEqual(fit.maxLines, 3, "the primary keeps its lines at fontScale \(fontScale)")
            XCTAssertLessThan(fit.extraLines, 2)
            XCTAssertLessThanOrEqual(m.withExtraLines(fit.extraLines).windowHeight, limit)
            found = true
        }
        XCTAssertTrue(found, "some font scale needs extras hidden on 1280x800")

        // Too tall even without extras: all extras hidden, then the primary trims.
        let tiny = SubtitleScreen(id: 3, frame: CGRect(x: 0, y: 0, width: 1024, height: 640), visibleFrame: CGRect(x: 0, y: 0, width: 1024, height: 600))
        let tight = SubtitleLayout.effectiveLayout(metrics: SubtitleMetrics(fontScale: 1.6, maxLines: 3, extraLines: 2), in: tiny)
        XCTAssertEqual(tight.extraLines, 0)
        XCTAssertEqual(tight.maxLines, SubtitleLayout.effectiveMaxLines(metrics: SubtitleMetrics(fontScale: 1.6, maxLines: 3), in: tiny))
    }

    func testPreviewSampleWithExtras() {
        XCTAssertEqual(SubtitleContent.previewSample(.zhHans, display: .bilingual, extraLanguages: 0), SubtitleContent.previewSample(.zhHans, display: .bilingual))
        XCTAssertEqual(SubtitleContent.previewSample(.zhHans, display: .bilingual, extraLanguages: 2).extras.count, 2)
        XCTAssertEqual(SubtitleContent.previewSample(.zhHans, display: .translation, extraLanguages: 1).extras.count, 1)
        XCTAssertEqual(SubtitleContent.previewSample(.zhHans, display: .source, extraLanguages: 2).extras, [])
    }
}
