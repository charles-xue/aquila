import CoreGraphics
import CoreImage
@testable import LunaAudioHelper
import XCTest

/// Vision decoding of the screenshots qr.scanScreens takes (the capture itself needs a Screen Recording grant
/// and a signed build; it is verified by hand, see PROTOCOL.md).
final class ScreenQRTests: XCTestCase {
    /// A crisp QR code for `text`, `size` pixels square.
    private func qr(_ text: String, size: CGFloat = 240) throws -> CGImage {
        let filter = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator"))
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        let output = try XCTUnwrap(filter.outputImage)
        let scaled = output.transformed(by: CGAffineTransform(scaleX: size / output.extent.width, y: size / output.extent.height))
        return try XCTUnwrap(CIContext().createCGImage(scaled, from: scaled.extent))
    }

    /// A white "screen" with the given images drawn at (x, y-from-top).
    private func screen(width: Int = 1440, height: Int = 900, _ items: [(CGImage, CGFloat, CGFloat)]) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (image, x, top) in items {
            // CGContext's origin is the bottom left.
            context.draw(image, in: CGRect(x: x, y: CGFloat(height) - top - CGFloat(image.height), width: CGFloat(image.width), height: CGFloat(image.height)))
        }
        return try XCTUnwrap(context.makeImage())
    }

    func testDecodesAnInvitationOnAScreenshot() throws {
        let invite = "https://example.invalid/api/mobile/v1/meeting-invite/123456789"
        let image = try screen([(try qr(invite), 600, 300)])
        XCTAssertEqual(try ScreenQR.decode(image), [invite])
    }

    func testSeveralCodesComeBackInReadingOrder() throws {
        let image = try screen([
            (try qr("third"), 120, 560),
            (try qr("second"), 900, 80),
            (try qr("first"), 120, 80),
        ])
        XCTAssertEqual(try ScreenQR.decode(image), ["first", "second", "third"])
    }

    func testAScreenWithoutCodesDecodesNothing() throws {
        XCTAssertEqual(try ScreenQR.decode(try screen([])), [])
    }

    func testSupportFollowsTheOSVersion() {
        if #available(macOS 14.0, *) { XCTAssertTrue(ScreenQR.isSupported) } else { XCTAssertFalse(ScreenQR.isSupported) }
    }
}
