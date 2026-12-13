@testable import LunaAudioCore
import XCTest

/// `terms.analyze` parsing (会后确认, capability `sessionTerms`).
final class SessionTermsTests: XCTestCase {
    private func parse(_ json: String) throws -> ControlCommand {
        try ControlParser.parse(Data(json.utf8)).command
    }

    func testParsesRowsWithDefaults() throws {
        let command = try parse(#"{"id":7,"cmd":"terms.analyze","rows":[{"text":"林芷宁、周以安。","language":"zh","nameSpellings":["林芷宁","周以安","太长的一个名字",3]},{"text":"Meet Brian Lee."},{"text":"x","language":""}]}"#)
        XCTAssertEqual(command, .analyzeSessionTerms(rows: [
            SessionTermRequestRow(text: "林芷宁、周以安。", language: "zh", nameSpellings: ["林芷宁", "周以安"]),
            SessionTermRequestRow(text: "Meet Brian Lee.", language: "auto"),
            SessionTermRequestRow(text: "x", language: "auto"),
        ]))
        XCTAssertEqual(HelperCapability.sessionTerms, "sessionTerms")
    }

    func testRefusesMalformedOrOversizedRequests() {
        XCTAssertThrowsError(try parse(#"{"cmd":"terms.analyze"}"#))
        XCTAssertThrowsError(try parse(#"{"cmd":"terms.analyze","rows":[{"language":"zh"}]}"#))
        XCTAssertThrowsError(try parse(#"{"cmd":"terms.analyze","rows":[{"text":"a","language":"zh;rm"}]}"#))
        let many = Array(repeating: #"{"text":"a"}"#, count: SessionTermRows.maxRows + 1).joined(separator: ",")
        XCTAssertThrowsError(try parse(#"{"cmd":"terms.analyze","rows":[\#(many)]}"#))
        let long = String(repeating: "长", count: SessionTermRows.maxTextCharacters + 1)
        XCTAssertThrowsError(try parse(#"{"cmd":"terms.analyze","rows":[{"text":"\#(long)"}]}"#))
        XCTAssertNoThrow(try parse(#"{"cmd":"terms.analyze","rows":[{"text":"a","language":"zh-Hant"}]}"#))
    }
}
