import AppKit
import LunaAudioCore
@testable import LunaAudioHelper
import XCTest

/// 第24条: a rolling caption block draws only inside its own slot (never into the neighbouring block or past
/// the window edge) and its clip edges are soft (no hard "underline" seam through glyphs), at rest and at
/// every point of the 0.2 s slide, at the smallest and the largest font scale, with 1–3 lines.
@MainActor
final class SubtitleScrollClipTests: XCTestCase {
    private struct Bitmap {
        let pixels: [UInt8]
        let width: Int
        let height: Int
        let scale: CGFloat
        let margin: CGFloat

        func alpha(row: Int, column: Int) -> CGFloat { CGFloat(pixels[(row * width + column) * 4 + 3]) / 255 }
        /// The view-coordinate y span of a pixel row.
        func span(row: Int) -> ClosedRange<CGFloat> { (CGFloat(row) / scale - margin) ... (CGFloat(row + 1) / scale - margin) }
        func span(column: Int) -> ClosedRange<CGFloat> { (CGFloat(column) / scale - margin) ... (CGFloat(column + 1) / scale - margin) }
    }

    /// Draws the view into a bitmap `margin` points larger than its bounds on every side (the context itself
    /// does not clip, unlike a window), at `scale` pixels per point.
    private func render(_ view: OutlinedTextNSView, margin: CGFloat, scale: CGFloat = 2) -> Bitmap {
        let width = Int(((view.bounds.width + 2 * margin) * scale).rounded(.up))
        let height = Int(((view.bounds.height + 2 * margin) * scale).rounded(.up))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            // Flipped like the view: memory row 0 is view y = -margin.
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: margin, y: margin)
            let previous = NSGraphicsContext.current
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            view.draw(view.bounds)
            NSGraphicsContext.current = previous
        }
        return Bitmap(pixels: pixels, width: width, height: height, scale: scale, margin: margin)
    }

    private struct Case {
        let fontScale: Double
        let maxLines: Int
        let primary: Bool
    }

    /// A view that has just rolled up by one line (slide began at `began`), sized like SubtitleView lays it out.
    private func rolledView(_ c: Case, began: CFTimeInterval, now: @escaping () -> CFTimeInterval) -> OutlinedTextNSView {
        let metrics = SubtitleMetrics(fontScale: c.fontScale, maxLines: c.maxLines)
        let font = c.primary ? SubtitleTextMeasurer.primaryFont(metrics) : SubtitleTextMeasurer.secondaryFont(metrics)
        let lineHeight = c.primary ? metrics.primaryLineHeight : metrics.secondaryLineHeight
        let stroke = c.primary ? metrics.primaryStrokeWidth : metrics.secondaryStrokeWidth
        let width: CGFloat = 520
        let view = OutlinedTextNSView()
        var clock = began - 1
        view.clock = { clock }
        func show(_ text: String) {
            view.configure(text: text, font: font, fillColor: .white, strokeWidth: stroke, lineHeight: lineHeight,
                           maxWidth: width, maxLines: c.maxLines, alignment: .center)
        }
        // Latin descenders and CJK, long enough to roll at every scale.
        var text = String(repeating: "今天我们讨论 gypsy jog 的同声传译效果，", count: 2 * c.maxLines + 2)
        show(text)
        XCTAssertGreaterThan(view.visibleStart, 0, "the caption already rolls")
        // Grow (as live captions do) until a new line starts and the block rolls up by one line.
        clock = began
        for _ in 0 ..< 400 where view.slide == nil {
            text += "字"
            show(text)
        }
        XCTAssertEqual(view.slide?.lines, 1, "\(c): rolled up by one line")
        XCTAssertEqual(view.slide?.began, began)
        view.clock = now
        let fitted = SubtitleTextMeasurer.fitted(text, font: font, lineHeight: lineHeight, width: width, maxLines: c.maxLines)
        let size = SubtitleTextMeasurer.size(fitted, font: font, lineHeight: lineHeight, width: width, stroke: stroke)
        view.frame = CGRect(origin: .zero, size: size)
        return view
    }

    private var cases: [Case] {
        var all: [Case] = []
        for scale in [SubtitleConfig.fontScaleRange.lowerBound, 1, SubtitleConfig.fontScaleRange.upperBound] {
            for lines in [1, 2, 3] {
                all.append(Case(fontScale: scale, maxLines: lines, primary: true))
                all.append(Case(fontScale: scale, maxLines: lines, primary: false))
            }
        }
        return all
    }

    /// Eased slide progress p → clock time.
    private func time(forProgress p: CGFloat) -> CFTimeInterval {
        CFTimeInterval(1 - (1 - p).squareRoot()) * OutlinedTextNSView.slideDuration
    }

    func testSubtitleTextColorDrawsBlackFillWithLightOutline() throws {
        let appearance = try XCTUnwrap(CaptionTextAppearance(.rgb(red: 0, green: 0, blue: 0)))
        let text = "Caption"
        let font = NSFont.systemFont(ofSize: 40, weight: .semibold)
        let width: CGFloat = 230
        let lineHeight: CGFloat = 52
        let stroke: CGFloat = 3.6
        let size = SubtitleTextMeasurer.size(text, font: font, lineHeight: lineHeight, width: width, stroke: stroke)
        let view = OutlinedTextNSView(frame: CGRect(origin: .zero, size: size))
        view.configure(text: text, font: font, fillColor: appearance.fill, strokeWidth: stroke, lineHeight: lineHeight,
                       maxWidth: width, maxLines: 1, alignment: .center, strokeColor: appearance.outline)
        let bitmap = render(view, margin: 4)
        let pixels = bitmap.pixels
        let starts = stride(from: 0, to: pixels.count, by: 4)
        XCTAssertTrue(starts.contains { pixels[$0 + 3] >= 240 && pixels[$0] < 15 })
        XCTAssertTrue(starts.contains { pixels[$0 + 3] >= 120 && pixels[$0] > 100 })
        XCTAssertNil(CaptionTextAppearance(.automatic))
        XCTAssertEqual(CaptionTextAppearance(.rgb(red: 255, green: 255, blue: 255))?.outline,
                       CaptionTextAppearance.defaultOutline)
    }

    func testRollingBlockNeverInksOutsideItsSlotAndHasNoSeam() throws {
        let began: CFTimeInterval = 500
        // p = 0 / 0.5 / 0.9 (eased progress), half the duration in time, and at rest after the slide.
        let moments: [(String, CFTimeInterval)] = [
            ("p=0", began), ("p=0.5", began + time(forProgress: 0.5)), ("p=0.9", began + time(forProgress: 0.9)),
            ("t=0.5", began + OutlinedTextNSView.slideDuration / 2), ("rest", began + OutlinedTextNSView.slideDuration + 0.05),
        ]
        var sawInkInSlideBand = false
        for c in cases {
            for (label, moment) in moments {
                let view = rolledView(c, began: began, now: { moment })
                let lineHeight = c.primary ? SubtitleMetrics(fontScale: c.fontScale).primaryLineHeight
                    : SubtitleMetrics(fontScale: c.fontScale).secondaryLineHeight
                let bitmap = render(view, margin: 2 * lineHeight)
                let clip = view.textClipRect
                XCTAssertGreaterThan(clip.height, 0)
                // The clip is the laid-out slot (bounds minus the inset, SubtitleView's `laidOut`) plus at most
                // `edgeAllowance`, so the gap check below (testNeighbouringBlocksClipRectsStayApart) covers it.
                let inset = SubtitleTextMeasurer.inset(stroke: view.strokeWidth)
                let allowance = OutlinedTextNSView.edgeAllowance(fontSize: view.font.pointSize)
                XCTAssertGreaterThanOrEqual(clip.minY, inset - allowance - 0.0001, "\(c): top allowance")
                XCTAssertLessThanOrEqual(clip.maxY, view.bounds.height - inset + allowance + 0.0001, "\(c): bottom allowance")
                var ink: CGFloat = 0
                var outside: CGFloat = 0
                var topEdge: CGFloat = 0, bottomEdge: CGFloat = 0
                for row in 0 ..< bitmap.height {
                    let y = bitmap.span(row: row)
                    let rowOutside = y.upperBound <= clip.minY || y.lowerBound >= clip.maxY
                    // The first whole pixel rows inside each clip edge.
                    let atTop = y.lowerBound >= clip.minY && y.lowerBound < clip.minY + 1 / bitmap.scale
                    let atBottom = y.upperBound <= clip.maxY && y.upperBound > clip.maxY - 1 / bitmap.scale
                    for column in 0 ..< bitmap.width {
                        let a = bitmap.alpha(row: row, column: column)
                        guard a > 0 else { continue }
                        ink = max(ink, a)
                        let x = bitmap.span(column: column)
                        if rowOutside || x.upperBound <= clip.minX || x.lowerBound >= clip.maxX { outside = max(outside, a) }
                        if atTop { topEdge = max(topEdge, a) }
                        if atBottom { bottomEdge = max(bottomEdge, a) }
                        if label == "t=0.5", !rowOutside,
                           y.lowerBound > clip.minY + 1, y.upperBound < clip.minY + 0.25 * lineHeight { sawInkInSlideBand = true }
                    }
                }
                XCTAssertGreaterThan(ink, 0.5, "\(c) \(label): something is drawn")
                XCTAssertEqual(outside, 0, "\(c) \(label): no ink outside the slot (+ allowance)")
                XCTAssertLessThanOrEqual(topEdge, 0.2, "\(c) \(label): soft top edge, no seam")
                XCTAssertLessThanOrEqual(bottomEdge, 0.2, "\(c) \(label): soft bottom edge, no seam")
            }
        }
        XCTAssertTrue(sawInkInSlideBand, "mid-slide, text crosses the top fade band (the test is not vacuous)")
    }

    func testSlideFadeGrowsInAndSettlesBack() {
        let lineHeight: CGFloat = 39
        XCTAssertEqual(OutlinedTextNSView.slideFadeStrength(progress: 0, rolledLines: 1, lineHeight: lineHeight), 0)
        XCTAssertEqual(OutlinedTextNSView.slideFadeStrength(progress: 1, rolledLines: 1, lineHeight: lineHeight), 0)
        XCTAssertEqual(OutlinedTextNSView.slideFadeStrength(progress: 0.5, rolledLines: 1, lineHeight: lineHeight), 1)
        XCTAssertEqual(OutlinedTextNSView.slideFadeStrength(progress: 0.5, rolledLines: 0, lineHeight: lineHeight), 0, "not sliding")
        XCTAssertEqual(OutlinedTextNSView.slideDuration, 0.2, "第24条 decision 1A: the 0.2 s slide stays")
    }

    /// The two blocks' clip rects never meet: secondary's bottom allowance + primary's top allowance fit in the gap
    /// (so the translation cannot draw over the source, nor the source onto the translation), on every screen size.
    func testNeighbouringBlocksClipRectsStayApart() {
        for base in [SubtitleMetrics.defaultPrimaryBase, 38] as [CGFloat] {
            var scale = SubtitleConfig.fontScaleRange.lowerBound
            while scale <= SubtitleConfig.fontScaleRange.upperBound + 0.001 {
                let metrics = SubtitleMetrics(fontScale: scale, primaryBase: base)
                let primary = min(SubtitleTextMeasurer.inset(stroke: metrics.primaryStrokeWidth),
                                  OutlinedTextNSView.edgeAllowance(fontSize: metrics.primaryFontSize))
                let secondary = min(SubtitleTextMeasurer.inset(stroke: metrics.secondaryStrokeWidth),
                                    OutlinedTextNSView.edgeAllowance(fontSize: metrics.secondaryFontSize))
                XCTAssertLessThanOrEqual(primary + secondary, metrics.lineGap + 0.0001, "base \(base) scale \(scale)")
                scale += SubtitleConfig.fontScaleStep
            }
        }
    }

    func testMaximumLineScalesFitTheirFixedSlots() {
        let metrics = SubtitleMetrics(fontScale: 1.6, maxLines: 3, primaryBase: 38, extraLines: 2,
                                      sourceScale: 2, primaryScale: 2, extraScale: 2, sameSize: true)
        let text = String(repeating: "今天讨论字幕的大小和位置。 Descenders: gypsy jog. ", count: 6)
        let roles = [
            (SubtitleTextMeasurer.primaryFont(metrics), metrics.primaryLineHeight, metrics.maxLines),
            (SubtitleTextMeasurer.secondaryFont(metrics), metrics.secondaryLineHeight, metrics.maxLines),
            (SubtitleTextMeasurer.extraFont(metrics), metrics.extraLineHeight, 1),
            (SubtitleTextMeasurer.primaryFont(metrics, sourceOnly: true), metrics.sourceOnlyLineHeight, metrics.maxLines),
        ]
        for (font, lineHeight, maxLines) in roles {
            let width: CGFloat = 540
            let fitted = SubtitleTextMeasurer.fitted(text, font: font, lineHeight: lineHeight, width: width, maxLines: maxLines)
            let size = SubtitleTextMeasurer.textSize(fitted, font: font, lineHeight: lineHeight, width: width)
            XCTAssertGreaterThan(size.height, 0)
            XCTAssertLessThanOrEqual(size.height, CGFloat(maxLines) * lineHeight)
            XCTAssertLessThanOrEqual(2 * OutlinedTextNSView.edgeAllowance(fontSize: font.pointSize), metrics.lineGap + 0.0001)
        }
    }
}
