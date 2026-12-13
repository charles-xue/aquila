import CoreGraphics
@testable import LunaAudioCore
import XCTest

/// Screen-size adaptation of the bottom subtitles and the island (2026-11-17 「不同尺寸屏幕 字幕 尺寸 的适配」).
final class ScreenAdaptationTests: XCTestCase {
    /// A screen with a 24 pt menu bar and a 70 pt Dock at the bottom.
    private func screen(_ width: CGFloat, _ height: CGFloat, id: UInt32 = 1) -> SubtitleScreen {
        SubtitleScreen(id: id, frame: CGRect(x: 0, y: 0, width: width, height: height),
                       visibleFrame: CGRect(x: 0, y: 70, width: width, height: height - 70 - 24))
    }

    // MARK: font base

    func testPrimaryBasePerScreenHeight() {
        let table: [(CGFloat, CGFloat)] = [(640, 30), (800, 30), (900, 30), (982, 31.5), (1117, 33.5), (1080, 33), (1260, 35.5), (1440, 38),
                                           (2160, 38)]
        for (height, base) in table {
            XCTAssertEqual(SubtitleLayout.primaryBase(screenHeight: height), base, "\(height)")
        }
        XCTAssertEqual(SubtitleLayout.primaryBase(screenHeight: 0), 30, "never below 30")
    }

    func testPrimaryBaseForAScreenTreatsPortraitAsItsLandscapeWidth() {
        // ≥ 3:2 landscape screens keep the height's base.
        let landscape: [(CGFloat, CGFloat)] = [(1280, 800), (1440, 900), (1512, 982), (1728, 1117), (1920, 1080), (1920, 1260),
                                               (2560, 1080), (2560, 1440), (3440, 1440), (3840, 2160)]
        for (w, h) in landscape {
            XCTAssertEqual(SubtitleLayout.primaryBase(screenSize: CGSize(width: w, height: h)), SubtitleLayout.primaryBase(screenHeight: h),
                           "\(w)x\(h)")
        }
        // Portrait: the column is a fraction of the narrow width, so no big-screen font.
        XCTAssertEqual(SubtitleLayout.primaryBase(screenSize: CGSize(width: 1080, height: 1920)), 30)
        XCTAssertEqual(SubtitleLayout.primaryBase(screenSize: CGSize(width: 1440, height: 2560)), 31, "as a 1440x960 screen")
        XCTAssertEqual(SubtitleLayout.primaryBase(screenSize: CGSize(width: 2160, height: 3840)), 38)
    }

    func testPinnedAlignmentCycleAlwaysChangesTheDrawnAlignment() {
        XCTAssertEqual(SubtitleAlignment.center.effective(edgePinned: .left), .left)
        XCTAssertEqual(SubtitleAlignment.center.effective(edgePinned: .right), .right)
        XCTAssertEqual(SubtitleAlignment.right.effective(edgePinned: .left), .right, "a picked alignment wins")
        XCTAssertEqual(SubtitleAlignment.center.effective(edgePinned: nil), .center)
        for edge in [SubtitleEdge.left, .right] {
            for start in [SubtitleAlignment.left, .center, .right] {
                var a = start
                for _ in 0..<4 {
                    let next = a.next(edgePinned: edge)
                    XCTAssertNotEqual(next.effective(edgePinned: edge), a.effective(edgePinned: edge), "\(edge) \(a)")
                    a = next
                }
            }
        }
        // Not pinned: the plain 左 → 中 → 右 cycle.
        XCTAssertEqual(SubtitleAlignment.left.next(edgePinned: nil), .center)
        XCTAssertEqual(SubtitleAlignment.center.next(edgePinned: nil), .right)
        XCTAssertEqual(SubtitleAlignment.right.next(edgePinned: nil), .left)
    }

    func testMetricsKeepTheDefaultBaseAndScaleWithAnother() {
        let plain = SubtitleMetrics(fontScale: 1)
        XCTAssertEqual(plain.primaryBase, 30)
        XCTAssertEqual(plain.primaryFontSize, 30)
        XCTAssertEqual(plain.secondaryFontSize, 17)
        XCTAssertEqual(plain.primaryLineHeight, 39)
        XCTAssertEqual(plain.secondaryLineHeight, 23)
        XCTAssertEqual(plain.lineGap, 4)
        XCTAssertEqual(plain.windowHeight, 200)
        XCTAssertEqual(plain, SubtitleMetrics(fontScale: 1, maxLines: 2, primaryBase: 30))

        let big = SubtitleMetrics(fontScale: 1.2, primaryBase: 38)
        XCTAssertEqual(big.primaryFontSize, 45.6, accuracy: 1e-9)
        XCTAssertEqual(big.secondaryFontSize, 38 * 17 / 30 * 1.2, accuracy: 1e-9)
        XCTAssertEqual(big.lineGap, 4 * 38 / 30 * 1.2, accuracy: 1e-9)
        XCTAssertEqual(big.withMaxLines(3), SubtitleMetrics(fontScale: 1.2, maxLines: 3, primaryBase: 38))
    }

    // MARK: em-capped column

    func testMaxTextWidthIsCappedInEms() {
        // (width, height) → narrow / standard / wide at fontScale 1 with the screen's base.
        let table: [(CGFloat, CGFloat, [CGFloat])] = [
            (1024, 640, [460.8, 614.4, 819.2]),
            (1280, 800, [576, 768, 1024]),
            (1440, 900, [648, 864, 1152]),
            (1512, 982, [680.4, 907.2, 1209.6]),
            (1728, 1117, [777.6, 1036.8, 1382.4]),
            (1920, 1080, [792, 1056, 1452]),
            (2240, 1260, [852, 1136, 1562]),
            (2560, 1440, [912, 1216, 1672]),
            (3440, 1440, [912, 1216, 1672]),
        ]
        for (width, height, expected) in table {
            let s = screen(width, height)
            let pf = SubtitleMetrics(fontScale: 1, primaryBase: SubtitleLayout.primaryBase(screenHeight: height)).primaryFontSize
            for (preset, value) in zip(SubtitleWidth.allCases, expected) {
                XCTAssertEqual(SubtitleLayout.maxTextWidth(screen: s, fraction: preset.fraction, primaryFontSize: pf), value, accuracy: 1e-6,
                               "\(width)x\(height) \(preset)")
            }
        }
        // nil keeps the plain fraction (2560x1080 fixture).
        let fixture = SubtitleScreen(id: 1, frame: CGRect(x: 0, y: 0, width: 2560, height: 1080),
                                     visibleFrame: CGRect(x: 0, y: 70, width: 2560, height: 985))
        XCTAssertEqual(SubtitleWidth.allCases.map { SubtitleLayout.maxTextWidth(screen: fixture, fraction: $0.fraction) }, [1152, 1536, 2048])
        // The cap follows A± (characters per line stay about the same) and never goes below 420.
        XCTAssertEqual(SubtitleLayout.maxTextWidth(screen: screen(2560, 1440), fraction: 0.6, primaryFontSize: 38 * 1.2), 1459.2, accuracy: 1e-6)
        XCTAssertEqual(SubtitleLayout.maxTextWidth(screen: screen(2560, 1440), fraction: 0.45, primaryFontSize: 10), 420)
        XCTAssertEqual(SubtitleWidth.emCap(fraction: 0.3), 16, accuracy: 1e-9, "a non-preset fraction: 32 em per 60 %")
    }

    func testEffectiveTextWidthNearAnEdgeStaysReadable() {
        let s = screen(3440, 1440)
        let metrics = SubtitleMetrics(fontScale: 1, primaryBase: 38)
        let left = SubtitleLayout.clampAnchor(CGPoint(x: 0, y: 200), metrics: metrics, in: s)
        let width = SubtitleLayout.effectiveTextWidth(anchor: left, screen: s, fraction: 0.8, primaryFontSize: 38)
        XCTAssertGreaterThanOrEqual(width, SubtitleMetrics.minTextWidth)
        XCTAssertEqual(width, 579, "near the edge the room decides, as before")
        let center = SubtitleLayout.effectiveTextWidth(anchor: CGPoint(x: s.visibleFrame.midX, y: 200), screen: s, fraction: 0.8, primaryFontSize: 38)
        XCTAssertEqual(center, 1672)
    }

    // MARK: corner presets

    func testCornerPresetsPinTheWholeColumnToTheEdge() {
        let big = screen(2560, 1440)
        let metrics = SubtitleMetrics(fontScale: 1, primaryBase: 38)
        let anchor = SubtitleLayout.clampAnchor(SubtitleLayout.anchor(SubtitlePosition(x: 0, y: 0.08), in: big), metrics: metrics, in: big,
                                                edgePinned: .left, fraction: SubtitleWidth.wide.fraction)
        let width = SubtitleLayout.effectiveTextWidth(anchor: anchor, screen: big, fraction: SubtitleWidth.wide.fraction, primaryFontSize: 38)
        XCTAssertEqual(width, 1672)
        XCTAssertEqual(anchor.x - width / 2 - SubtitleMetrics.platePadH, big.visibleFrame.minX + SubtitleMetrics.edge, accuracy: 1e-9)

        let laptop = screen(1440, 900)
        let m30 = SubtitleMetrics(fontScale: 1)
        let right = SubtitleLayout.clampAnchor(CGPoint(x: 1440, y: 100), metrics: m30, in: laptop, edgePinned: .right,
                                               fraction: SubtitleWidth.standard.fraction)
        let rightWidth = SubtitleLayout.effectiveTextWidth(anchor: right, screen: laptop, primaryFontSize: 30)
        XCTAssertEqual(rightWidth, 864)
        XCTAssertEqual(right.x + rightWidth / 2 + SubtitleMetrics.platePadH, laptop.visibleFrame.maxX - SubtitleMetrics.edge, accuracy: 1e-9)

        // A column narrower than the hover bar: the bar's clamp still applies.
        let small = screen(1280, 800)
        let narrow = SubtitleLayout.clampAnchor(CGPoint(x: 0, y: 100), metrics: m30, in: small, edgePinned: .left,
                                                fraction: SubtitleWidth.narrow.fraction)
        XCTAssertEqual(narrow.x, 315.5)
        // Unpinned raw points keep the bar clamp (SubtitleLayoutTests: 315.5).
        let wide = SubtitleScreen(id: 1, frame: CGRect(x: 0, y: 0, width: 2560, height: 1080), visibleFrame: CGRect(x: 0, y: 70, width: 2560, height: 985))
        XCTAssertEqual(SubtitleLayout.clampAnchor(CGPoint(x: 200, y: 156.4), metrics: m30, in: wide).x, 315.5)
        XCTAssertEqual(SubtitleLayout.clampAnchor(CGPoint(x: 200, y: 156.4), metrics: m30, in: wide, fraction: 0.8).x, 315.5)

        XCTAssertEqual(SubtitlePosition(x: 0, y: 0.1).edgePin, .left)
        XCTAssertEqual(SubtitlePosition(x: 1, y: 0.1).edgePin, .right)
        XCTAssertNil(SubtitlePosition(x: 0.001, y: 0.1).edgePin)
        XCTAssertEqual(SubtitleEdge.left.alignment, .left)
        XCTAssertEqual(SubtitleEdge.right.alignment, .right)
    }

    // MARK: edge sentinels

    func testPersistedPositionKeepsEdgesAsSentinels() {
        let s = SubtitleScreen(id: 1, frame: CGRect(x: 0, y: 0, width: 2560, height: 1080), visibleFrame: CGRect(x: 0, y: 70, width: 2560, height: 985))
        let metrics = SubtitleMetrics(fontScale: 1)
        let top = SubtitleLayout.clampAnchor(CGPoint(x: 1280, y: 5000), metrics: metrics, in: s, topInset: 54)
        XCTAssertEqual(SubtitleLayout.persistedPosition(anchor: top, metrics: metrics, in: s, topInset: 54).y, 1)
        XCTAssertEqual(SubtitleLayout.persistedPosition(anchor: CGPoint(x: 1280, y: top.y - 20), metrics: metrics, in: s, topInset: 54).y, 1,
                       "within the top-dock tolerance")
        let bottom = SubtitleLayout.clampAnchor(CGPoint(x: 1280, y: -100), metrics: metrics, in: s)
        XCTAssertEqual(SubtitleLayout.persistedPosition(anchor: bottom, metrics: metrics, in: s).y, 0)
        let free = CGPoint(x: 1000, y: 400)
        XCTAssertEqual(SubtitleLayout.persistedPosition(anchor: free, metrics: metrics, in: s), SubtitleLayout.normalized(free, in: s))

        // x: against a side clamp, or within 24 pt of the edge-pinned column's anchor.
        let left = SubtitleLayout.clampAnchor(CGPoint(x: 0, y: 400), metrics: metrics, in: s)
        XCTAssertEqual(SubtitleLayout.persistedPosition(anchor: left, metrics: metrics, in: s).x, 0)
        let right = SubtitleLayout.clampAnchor(CGPoint(x: 9999, y: 400), metrics: metrics, in: s)
        XCTAssertEqual(SubtitleLayout.persistedPosition(anchor: right, metrics: metrics, in: s).x, 1)
        let pinned = SubtitleLayout.clampAnchor(CGPoint(x: 0, y: 400), metrics: metrics, in: s, edgePinned: .left, fraction: 0.6)
        let drift = CGPoint(x: pinned.x + 10, y: 400)
        XCTAssertEqual(SubtitleLayout.persistedPosition(anchor: drift, metrics: metrics, in: s, pinnedEdge: .left, fraction: 0.6).x, 0,
                       "a pinned column dragged up or down stays pinned")
        XCTAssertNotEqual(SubtitleLayout.persistedPosition(anchor: CGPoint(x: pinned.x + 60, y: 400), metrics: metrics, in: s,
                                                           pinnedEdge: .left, fraction: 0.6).x, 0)
        // The drift band only keeps an existing pin: a free drop there (never pinned, or pinned to the other
        // edge) is saved as is.
        XCTAssertEqual(SubtitleLayout.persistedPosition(anchor: drift, metrics: metrics, in: s, fraction: 0.6),
                       SubtitleLayout.normalized(drift, in: s))
        XCTAssertEqual(SubtitleLayout.persistedPosition(anchor: drift, metrics: metrics, in: s, pinnedEdge: .right, fraction: 0.6),
                       SubtitleLayout.normalized(drift, in: s))
        let rightPinned = SubtitleLayout.clampAnchor(CGPoint(x: 9999, y: 400), metrics: metrics, in: s, edgePinned: .right, fraction: 0.6)
        let rightDrift = CGPoint(x: rightPinned.x - 10, y: 400)
        XCTAssertEqual(SubtitleLayout.persistedPosition(anchor: rightDrift, metrics: metrics, in: s, pinnedEdge: .right, fraction: 0.6).x, 1)
        XCTAssertEqual(SubtitleLayout.persistedPosition(anchor: rightDrift, metrics: metrics, in: s, fraction: 0.6),
                       SubtitleLayout.normalized(rightDrift, in: s))

        // Re-projected after the window got shorter (2 → 1 lines) the top sentinel stays top-docked.
        let one = SubtitleMetrics(fontScale: 1, maxLines: 1)
        let again = SubtitleLayout.clampAnchor(SubtitleLayout.anchor(SubtitlePosition(x: 0.5, y: 1), in: s), metrics: one, in: s, topInset: 54)
        XCTAssertTrue(SubtitleLayout.isTopDocked(again, metrics: one, in: s, topInset: 54))
    }

    // MARK: line trim

    func testEffectiveMaxLinesTrimsOnShortScreens() {
        func vf(_ height: CGFloat) -> SubtitleScreen {
            SubtitleScreen(id: 1, frame: CGRect(x: 0, y: 0, width: 1280, height: height + 94),
                           visibleFrame: CGRect(x: 0, y: 70, width: 1280, height: height))
        }
        let big = SubtitleMetrics(fontScale: 1.6, maxLines: 3)
        XCTAssertEqual(big.windowHeight, 372.4, accuracy: 1e-9)
        XCTAssertEqual(SubtitleLayout.effectiveMaxLines(metrics: big, in: vf(705)), 2)
        XCTAssertEqual(SubtitleLayout.effectiveMaxLines(metrics: big, in: vf(806)), 3)
        XCTAssertEqual(SubtitleLayout.effectiveMaxLines(metrics: big, in: vf(560)), 2)
        XCTAssertEqual(SubtitleLayout.effectiveMaxLines(metrics: big, in: vf(100)), 1, "never below one line")
        XCTAssertEqual(SubtitleLayout.effectiveMaxLines(metrics: SubtitleMetrics(fontScale: 1, maxLines: 3), in: vf(705)), 3)
    }

    // MARK: island

    func testIslandPillGrowsOnlyOnBigNotchlessScreens() {
        let table: [(CGFloat, CGFloat)] = [(1280, 340), (1440, 340), (1920, 340), (2239, 340), (2240, 403), (2560, 460), (3440, 460)]
        for (width, base) in table {
            XCTAssertEqual(IslandMetrics.closedBaseWidth(screenWidth: width, hasNotch: false, notchWidth: 0, locale: .zhHans), base, "\(width)")
        }
        // Notched: unchanged (notch + 112 per side + locale extra).
        XCTAssertEqual(IslandMetrics.closedBaseWidth(screenWidth: 1512, hasNotch: true, notchWidth: 185, locale: .zhHans), 409)
        XCTAssertEqual(IslandMetrics.closedBaseWidth(screenWidth: 1728, hasNotch: true, notchWidth: 224, locale: .zhHans), 448)
        XCTAssertEqual(IslandMetrics.closedBaseWidth(screenWidth: 1728, hasNotch: true, notchWidth: 224, locale: .en), 552)
    }

    func testIslandOpenedListAndPanelFollowTheScreenHeight() {
        let lists: [(CGFloat, CGFloat)] = [(800, 330), (900, 330), (1117, 402.12), (1440, 518.4), (2160, 520)]
        for (height, list) in lists {
            XCTAssertEqual(IslandMetrics.openedListHeight(screenHeight: height, fontScale: 1), list, accuracy: 1e-6, "\(height)")
            XCTAssertEqual(IslandMetrics.openedListHeight(screenHeight: height, fontScale: 1.5), list * 1.5, accuracy: 1e-6)
            XCTAssertEqual(IslandMetrics.openedListHeight(screenHeight: height, fontScale: 2), list * 1.5, accuracy: 1e-6, "capped at 1.5×")
            for fs: CGFloat in [1, 1.5, 2] {
                let opened = IslandMetrics.openedHeight(screenHeight: height, headerHeight: 30, fontScale: fs)
                XCTAssertLessThanOrEqual(opened, 0.75 * height)
                let panel = IslandMetrics.panelHeight(screenHeight: height, openedHeight: opened)
                XCTAssertGreaterThanOrEqual(panel, opened, "\(height) fs \(fs)")
                XCTAssertLessThanOrEqual(panel, height)
            }
        }
        XCTAssertEqual(IslandMetrics.openedHeight(screenHeight: 900, headerHeight: 30, fontScale: 1), 30 + 52 + 330 + 14, "900 pt: unchanged")
        XCTAssertEqual(IslandMetrics.panelHeight(screenHeight: 900, openedHeight: 426), 820)
        XCTAssertEqual(IslandMetrics.panelHeight(screenHeight: 1440, openedHeight: 873.6), 913.6, accuracy: 1e-9)
        XCTAssertEqual(IslandMetrics.panelHeight(screenHeight: 640, openedHeight: 300), 640)
    }
}
