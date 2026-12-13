import AppKit
@testable import LunaAudioHelper
import SwiftUI
import XCTest

/// Mac upgrade decision U6: the island, the meeting mini window and the bottom-subtitle bar stay dark; their accent is
/// the iOS phase-2 brand green #3CAF85 (was the dark-mode #7FBF80).
final class AccentColorHostTests: XCTestCase {
    func testBrandAccentIsTheNewGreen() throws {
        XCTAssertEqual(IslandTokens.brandRGB.red, 0x3C)
        XCTAssertEqual(IslandTokens.brandRGB.green, 0xAF)
        XCTAssertEqual(IslandTokens.brandRGB.blue, 0x85)
        let color = try XCTUnwrap(NSColor(IslandTokens.brand).usingColorSpace(.sRGB))
        XCTAssertEqual(Int((color.redComponent * 255).rounded()), 0x3C)
        XCTAssertEqual(Int((color.greenComponent * 255).rounded()), 0xAF)
        XCTAssertEqual(Int((color.blueComponent * 255).rounded()), 0x85)
    }

    func testSurfacesStayDark() throws {
        // Only the accent changed: the island background and its cards are unchanged.
        let background = try XCTUnwrap(NSColor(IslandTokens.background).usingColorSpace(.sRGB))
        XCTAssertEqual(background.redComponent + background.greenComponent + background.blueComponent, 0, accuracy: 0.001)
        let card = try XCTUnwrap(NSColor(IslandTokens.card).usingColorSpace(.sRGB))
        XCTAssertEqual(Int((card.redComponent * 255).rounded()), 24)
    }

    /// WCAG relative luminance of an sRGB color.
    private func luminance(_ rgb: (Double, Double, Double)) -> Double {
        func channel(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(rgb.0) + 0.7152 * channel(rgb.1) + 0.0722 * channel(rgb.2)
    }

    private func contrast(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        let (la, lb) = (luminance(a), luminance(b))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    private func rgb(_ color: Color) throws -> (Double, Double, Double) {
        let c = try XCTUnwrap(NSColor(color).usingColorSpace(.sRGB))
        return (Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
    }

    /// `tint` of the brand at `opacity` over `base`.
    private func tinted(_ opacity: Double, over base: (Double, Double, Double)) -> (Double, Double, Double) {
        let brand = (Double(IslandTokens.brandRGB.red) / 255, Double(IslandTokens.brandRGB.green) / 255, Double(IslandTokens.brandRGB.blue) / 255)
        return (brand.0 * opacity + base.0 * (1 - opacity), brand.1 * opacity + base.1 * (1 - opacity), brand.2 * opacity + base.2 * (1 - opacity))
    }

    func testSelectedTintedControlsReadWhite() throws {
        // 背景 / 麦克风 (subtitle bar), 译音 / 固定 (island): white on the green tint, never green on green.
        XCTAssertEqual(try rgb(IslandTokens.onBrandTint).0, 1, accuracy: 0.001)
        XCTAssertEqual(try rgb(IslandTokens.onBrandTint).1, 1, accuracy: 0.001)
        XCTAssertEqual(try rgb(IslandTokens.onBrandTint).2, 1, accuracy: 0.001)
        let white = (1.0, 1.0, 1.0)
        // Island buttons sit on the #181818 card tone; the subtitle bar on near-black (darkest case of its backdrop).
        let islandFill = tinted(IslandTokens.brandTintOpacity, over: try rgb(IslandTokens.card))
        let barFill = tinted(IslandTokens.subtitleBrandTintOpacity, over: (0, 0, 0))
        XCTAssertGreaterThanOrEqual(contrast(white, islandFill), 4.5)
        XCTAssertGreaterThanOrEqual(contrast(white, barFill), 4.5)
        // The old foreground (the brand itself on its tint) is what failed.
        let brand = (Double(IslandTokens.brandRGB.red) / 255, Double(IslandTokens.brandRGB.green) / 255, Double(IslandTokens.brandRGB.blue) / 255)
        XCTAssertLessThan(contrast(brand, islandFill), contrast(white, islandFill))
    }
}
