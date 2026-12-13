import LunaAudioCore
@testable import LunaAudioHelper
import XCTest

/// NLTagger on this Mac (会后确认). The tagger's models ship with macOS; these sentences are tagged the same way on
/// macOS 13–15 (the App's recognizer sees the same results on iOS).
final class SessionTermRecognitionTests: XCTestCase {
    func testTagsEnglishPeoplePlacesAndOrganizations() {
        let result = SessionTermRecognition.analyze(SessionTermRequestRow(
            text: "Tim Cook met Satya Nadella in London to talk about Microsoft and Apple.", language: "en"))
        XCTAssertEqual(result.language, "en")
        let kinds = Dictionary(result.entities.map { ($0.text, $0.kind) }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(kinds["Tim Cook"], .person)
        XCTAssertEqual(kinds["Satya Nadella"], .person)
        XCTAssertEqual(kinds["London"], .place)
        XCTAssertEqual(kinds["Microsoft"], .organization)
        XCTAssertTrue(result.romanizations.isEmpty)
        let json = result.json
        XCTAssertEqual(json["terms"] as? [String], result.entities.map(\.text))
        XCTAssertEqual((json["entities"] as? [[String: String]])?.first?["kind"], result.entities.first?.kind.rawValue)
    }

    func testTagsChineseNamesAndRomanizesThem() {
        let result = SessionTermRecognition.analyze(SessionTermRequestRow(
            text: "习近平和李克强在北京会见了联合国秘书长。", language: "zh"))
        XCTAssertEqual(result.language, "zh")
        let people = result.entities.filter { $0.kind == .person }.map(\.text)
        XCTAssertFalse(people.isEmpty, "NLTagger tags Chinese personal names: \(result.entities)")
        for name in people where name.count <= 4 {
            XCTAssertNotNil(result.romanizations[name])
        }
        XCTAssertTrue(result.entities.contains(SessionTermRecognition.Entity(text: "北京", kind: .place)), "\(result.entities)")
        XCTAssertEqual(result.romanizations["北京"], "bei jing")
        XCTAssertNil(result.romanizations["联合国"], "organizations keep no pinyin")
    }

    func testNameListsAreRomanizedEvenWhenUntagged() {
        let result = SessionTermRecognition.analyze(SessionTermRequestRow(text: "林芷宁、周以安。", language: "auto", nameSpellings: ["林芷宁", "周以安"]))
        XCTAssertEqual(result.language, "zh")
        XCTAssertEqual(result.romanizations["林芷宁"], "lin zhi ning")
        XCTAssertEqual(result.romanizations["周以安"], "zhou yi an")
    }

    func testUnsureAutoLanguageTagsNothing() {
        let result = SessionTermRecognition.analyze(SessionTermRequestRow(text: "ok", language: "auto"))
        XCTAssertEqual(result.language, "")
        XCTAssertTrue(result.entities.isEmpty)
    }

    func testCapabilityIsAdvertised() {
        XCTAssertTrue(HelperSession.capabilities(qrScreen: false).contains(HelperCapability.sessionTerms))
    }
}
