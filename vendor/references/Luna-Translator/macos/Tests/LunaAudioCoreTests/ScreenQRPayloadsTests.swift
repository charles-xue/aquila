import Foundation
@testable import LunaAudioCore
import XCTest

final class ScreenQRPayloadsTests: XCTestCase {
    private func parse(_ json: String) throws -> ControlCommand {
        try ControlParser.parse(Data(json.utf8)).command
    }

    func testScanCommandParsesExcludedPids() throws {
        XCTAssertEqual(try parse(#"{"cmd":"qr.scanScreens","id":3,"excludePids":[501,"x",77]}"#), .scanScreenQr(excludePids: [501, 77]))
        XCTAssertEqual(try parse(#"{"cmd":"qr.scanScreens"}"#), .scanScreenQr(excludePids: []))
    }

    func testPayloadsAreCleanedDeduplicatedAndCapped() {
        XCTAssertEqual(ScreenQRPayloads.normalize([" 123456789\n", "123456789", "", "a\u{0}b", String(repeating: "x", count: ScreenQRPayloads.maxCharacters + 1)]),
                       ["123456789", "ab"])
        let many = (0 ..< 20).map { "code-\($0)" }
        XCTAssertEqual(ScreenQRPayloads.normalize(many), Array(many.prefix(ScreenQRPayloads.limit)))
    }
}
