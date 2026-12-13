// 会后确认 (batch 2 F2, `terms.analyze`, capability `sessionTerms`): the Mac port of the App's
// SessionTermRecognition.m. NLTagger (NaturalLanguage) tags personal, place and organization names in each
// finished source sentence on this Mac; nothing is sent anywhere. The client layer
// sessionTermDiscovery) turns the result into dictionary candidates and pre-fills this session's translation.
//
// Differences from the App: every entity carries its category (人名 / 地名 / 机构名 in the page), and Chinese
// personal and place names the tagger found also get their pinyin (the App only romanizes sentences that are a bare list
// of names), so the page can find "Zhining Lin" for 林芷宁 in the English translation.
import Foundation
import LunaAudioCore
import NaturalLanguage

enum SessionTermRecognition {
    struct Entity: Equatable {
        let text: String
        let kind: SessionTermKind
    }

    struct Result: Equatable {
        /// The row's language: the page's, or the recognizer's estimate for "auto" ("" when unsure).
        let language: String
        let entities: [Entity]
        /// Chinese name → plain lowercase pinyin ("lin zhi ning").
        let romanizations: [String: String]

        var json: [String: Any] {
            [
                "language": language,
                "terms": entities.map(\.text),
                "entities": entities.map { ["text": $0.text, "kind": $0.kind.rawValue] },
                "romanizations": romanizations,
            ]
        }
    }

    private static let kinds: [NLTag: SessionTermKind] = [
        .personalName: .person,
        .placeName: .place,
        .organizationName: .organization,
    ]

    static func analyze(_ rows: [SessionTermRequestRow]) -> [Result] {
        rows.map { row in autoreleasepool { analyze(row) } }
    }

    static func analyze(_ row: SessionTermRequestRow) -> Result {
        let text = row.text
        let language = resolvedLanguage(row)
        let base = language.split(separator: "-").first.map(String.init) ?? ""
        let tagLanguage: NLLanguage? = base.isEmpty ? nil
            : base == "zh" ? ((language.contains("Hant") || language.hasSuffix("-TW")) ? .traditionalChinese : .simplifiedChinese)
            : NLLanguage(rawValue: base)
        var entities: [Entity] = []
        // No availableTagSchemes gate (the App has one): macOS 14–15 list no NameType for zh-Hans yet tag Chinese
        // names fine; a language without a name model simply yields no name tags.
        if !text.isEmpty, let tagLanguage {
            let tagger = NLTagger(tagSchemes: [.nameType])
            tagger.string = text
            let range = text.startIndex ..< text.endIndex
            tagger.setLanguage(tagLanguage, range: range)
            tagger.enumerateTags(in: range, unit: .word, scheme: .nameType,
                                 options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, tokenRange in
                if let tag, let kind = kinds[tag] {
                    let entity = Entity(text: String(text[tokenRange]), kind: kind)
                    if !entities.contains(entity) { entities.append(entity) }
                }
                return true
            }
        }
        var romanizations: [String: String] = [:]
        if base == "zh" {
            // People and places: their pinyin is how an English translation usually writes them (杭州 → Hangzhou).
            let tagged = entities.filter { $0.kind != .organization }.map(\.text)
            for name in row.nameSpellings + tagged where name.count <= 4 && name.count >= 2 && text.contains(name) {
                if let pinyin = pinyin(name) { romanizations[name] = pinyin }
            }
        }
        return Result(language: language, entities: entities, romanizations: romanizations)
    }

    /// The page's language, or for "auto" the App's thresholds: a short Chinese utterance needs 0.95, a sentence of
    /// 8+ characters 0.80; a list of Chinese names counts as Chinese at 0.85.
    static func resolvedLanguage(_ row: SessionTermRequestRow) -> String {
        guard row.language == "auto" else { return row.language }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(row.text)
        let detected = recognizer.dominantLanguage?.rawValue
        let scores = recognizer.languageHypotheses(withMaximum: 5)
        let confidence = detected.flatMap { scores[NLLanguage(rawValue: $0)] } ?? 0
        let shortChinese = row.text.count >= 2 && (detected?.hasPrefix("zh") ?? false) && confidence >= 0.95
        let chineseScore = (scores[.simplifiedChinese] ?? 0) + (scores[.traditionalChinese] ?? 0)
        if !row.nameSpellings.isEmpty && chineseScore >= 0.85 { return "zh" }
        return (shortChinese || (row.text.count >= 8 && confidence >= 0.80)) ? (detected ?? "") : ""
    }

    /// 林芷宁 → "lin zhi ning" (Mandarin to Latin, tones folded).
    static func pinyin(_ name: String) -> String? {
        guard let latin = name.applyingTransform(.mandarinToLatin, reverse: false) else { return nil }
        let plain = latin.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX")).lowercased()
        return plain.isEmpty ? nil : plain
    }
}
