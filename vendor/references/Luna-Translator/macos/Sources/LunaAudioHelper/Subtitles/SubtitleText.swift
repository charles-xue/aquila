// Outlined subtitle text (CoreText, two passes: a contrast stroke with a
// soft shadow, then the fill) and the shared measurer. The measurer is
// the single source of truth for text sizes: the view draws with it and the
// controller uses it to compute the hover / hit rects synchronously.
// 第8条: a caption longer than maxLines shows its newest whole wrapped lines (no "…"): appending text only
// changes the last line, and when a new line starts everything rolls up by exactly one line (a short slide).

import AppKit
import CoreText
import LunaAudioCore
import SwiftUI

struct CaptionTextAppearance {
    static let defaultOutline = NSColor.black.withAlphaComponent(0.88)

    let fill: NSColor
    let outline: NSColor

    init?(_ color: SubtitleTextColor) {
        guard case let .rgb(red, green, blue) = color else { return nil }
        let r = CGFloat(red) / 255
        let g = CGFloat(green) / 255
        let b = CGFloat(blue) / 255
        fill = NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        let luminance = 0.2126 * Self.linear(r) + 0.7152 * Self.linear(g) + 0.0722 * Self.linear(b)
        // Around 0.18 the contrast ratios against black and white cross.
        outline = luminance < 0.18 ? NSColor.white.withAlphaComponent(0.88) : Self.defaultOutline
    }

    private static func linear(_ component: CGFloat) -> CGFloat {
        component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
    }
}

/// Default line cap per caption line (the newest whole lines are kept); the style's
/// maxLines (1…3, SubtitleMetrics.maxLines) replaces it.
let subtitleMaxLines = SubtitleConfig.defaultMaxLines

extension SubtitleAlignment {
    var ctAlignment: CTTextAlignment {
        switch self {
        case .left: return .left
        case .center: return .center
        case .right: return .right
        }
    }

    var horizontal: HorizontalAlignment {
        switch self {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }

    var frameAlignment: Alignment {
        switch self {
        case .left: return .bottomLeading
        case .center: return .bottom
        case .right: return .bottomTrailing
        }
    }

    /// A badge in the bar's slot, lined up with the text.
    var badgeAlignment: Alignment {
        switch self {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }
}

@MainActor
enum SubtitleTextMeasurer {
    static let maxLines = subtitleMaxLines
    /// Extra room around the glyphs for the stroke + shadow (each side).
    static func inset(stroke: CGFloat) -> CGFloat { stroke + 4 }

    static func primaryFont(_ m: SubtitleMetrics, sourceOnly: Bool = false) -> NSFont {
        .systemFont(ofSize: sourceOnly ? m.sourceOnlyFontSize : m.primaryFontSize, weight: .medium)
    }
    /// Medium + a thinner outline keeps dense CJK legible over white at 17 pt.
    static func secondaryFont(_ m: SubtitleMetrics) -> NSFont { .systemFont(ofSize: m.secondaryFontSize, weight: .medium) }
    /// 多语言字幕: an extra language's line.
    static func extraFont(_ m: SubtitleMetrics) -> NSFont { .systemFont(ofSize: m.extraFontSize, weight: .medium) }
    static let pillFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    static let pillPadH: CGFloat = 12, pillPadV: CGFloat = 5

    /// Line breaks do not depend on the alignment, so measuring may use the default; drawing passes the style's.
    static func attributed(_ text: String, font: NSFont, lineHeight: CGFloat,
                           alignment textAlignment: SubtitleAlignment = .center) -> NSAttributedString {
        var alignment = textAlignment.ctAlignment
        var lineBreak = CTLineBreakMode.byWordWrapping
        var height = lineHeight
        let style: CTParagraphStyle = withUnsafeBytes(of: &alignment) { a in
            withUnsafeBytes(of: &lineBreak) { b in
                withUnsafeBytes(of: &height) { h in
                    let settings = [
                        CTParagraphStyleSetting(spec: .alignment, valueSize: a.count, value: a.baseAddress!),
                        CTParagraphStyleSetting(spec: .lineBreakMode, valueSize: b.count, value: b.baseAddress!),
                        CTParagraphStyleSetting(spec: .minimumLineHeight, valueSize: h.count, value: h.baseAddress!),
                        CTParagraphStyleSetting(spec: .maximumLineHeight, valueSize: h.count, value: h.baseAddress!),
                    ]
                    return CTParagraphStyleCreate(settings, settings.count)
                }
            }
        }
        return NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): style,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ])
    }

    static func lineCount(_ text: String, font: NSFont, lineHeight: CGFloat, width: CGFloat) -> Int {
        guard !text.isEmpty else { return 0 }
        let setter = CTFramesetterCreateWithAttributedString(attributed(text, font: font, lineHeight: lineHeight))
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: max(1, width), height: 100_000), transform: nil)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), path, nil)
        return CFArrayGetCount(CTFrameGetLines(frame))
    }

    /// UTF-16 offsets where each wrapped line of `text` starts (first is 0; empty text → []).
    static func lineStarts(_ text: String, font: NSFont, lineHeight: CGFloat, width: CGFloat) -> [Int] {
        guard !text.isEmpty else { return [] }
        let setter = CTFramesetterCreateWithAttributedString(attributed(text, font: font, lineHeight: lineHeight))
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: max(1, width), height: 1_000_000), transform: nil)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), path, nil)
        guard let lines = CTFrameGetLines(frame) as? [CTLine] else { return [0] }
        return lines.map { CTLineGetStringRange($0).location }
    }

    /// The wrapped lines of a caption and the first one shown (the newest `maxLines` whole lines).
    struct Roll: Equatable {
        /// UTF-16 offsets of every wrapped line's start.
        var starts: [Int]
        /// UTF-16 offset of the first line shown (0 when everything fits).
        var visibleStart: Int
    }

    private struct FitKey: Hashable { let text: String; let fontSize: CGFloat; let lineHeight: CGFloat; let width: CGFloat; let maxLines: Int }
    private static var rollCache: [FitKey: Roll] = [:]
    private static var rollOrder: [FitKey] = []

    /// The caption's lines and the first one to show so that the newest whole lines fit in `maxLines` (LRU 32).
    /// The kept part starts at a line start, so it wraps exactly as it did inside the whole text; if a
    /// line-break rule (kinsoku) still makes it longer, the next line start is used.
    static func roll(_ text: String, font: NSFont, lineHeight: CGFloat, width: CGFloat, maxLines: Int = subtitleMaxLines) -> Roll {
        let key = FitKey(text: text, fontSize: font.pointSize, lineHeight: lineHeight, width: width, maxLines: maxLines)
        if let hit = rollCache[key] {
            if let index = rollOrder.firstIndex(of: key) { rollOrder.remove(at: index) }
            rollOrder.append(key)
            return hit
        }
        let starts = lineStarts(text, font: font, lineHeight: lineHeight, width: width)
        var visible = 0
        let limit = max(1, maxLines)
        if starts.count > limit {
            var index = starts.count - limit
            visible = starts[index]
            while index < starts.count - 1,
                  lineCount(suffix(text, fromUTF16: starts[index]), font: font, lineHeight: lineHeight, width: width) > limit {
                index += 1
                visible = starts[index]
            }
        }
        let result = Roll(starts: starts, visibleStart: visible)
        rollCache[key] = result
        rollOrder.append(key)
        if rollOrder.count > 32 { rollCache.removeValue(forKey: rollOrder.removeFirst()) }
        return result
    }

    /// `text` from a UTF-16 offset (a CoreText line start, so on a character boundary).
    static func suffix(_ text: String, fromUTF16 offset: Int) -> String {
        guard offset > 0 else { return text }
        let utf16 = text.utf16
        guard offset < utf16.count, let index = utf16.index(utf16.startIndex, offsetBy: offset, limitedBy: utf16.endIndex) else { return "" }
        return String(text[index...])
    }

    /// The text, or its newest whole wrapped lines (no "…"), so that it fits in `maxLines` lines.
    static func fitted(_ text: String, font: NSFont, lineHeight: CGFloat, width: CGFloat, maxLines: Int = subtitleMaxLines) -> String {
        suffix(text, fromUTF16: roll(text, font: font, lineHeight: lineHeight, width: width, maxLines: maxLines).visibleStart)
    }

    /// Size of the (already fitted) text block itself, without the stroke inset.
    static func textSize(_ fitted: String, font: NSFont, lineHeight: CGFloat, width: CGFloat) -> CGSize {
        guard !fitted.isEmpty else { return .zero }
        let setter = CTFramesetterCreateWithAttributedString(attributed(fitted, font: font, lineHeight: lineHeight))
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            setter, CFRange(location: 0, length: 0), nil,
            CGSize(width: max(1, width), height: CGFloat.greatestFiniteMagnitude), nil
        )
        return CGSize(width: min(width, size.width.rounded(.up) + 1), height: size.height.rounded(.up))
    }

    /// Size of the drawing view: text + (stroke + 4) on each side.
    static func size(_ fitted: String, font: NSFont, lineHeight: CGFloat, width: CGFloat, stroke: CGFloat) -> CGSize {
        let text = textSize(fitted, font: font, lineHeight: lineHeight, width: width)
        let pad = inset(stroke: stroke)
        return CGSize(width: (text.width + 2 * pad).rounded(.up), height: (text.height + 2 * pad).rounded(.up))
    }

    static func singleLineWidth(_ text: String, font: NSFont) -> CGFloat {
        (NSAttributedString(string: text, attributes: [.font: font]).size().width).rounded(.up)
    }

    static var pillHeight: CGFloat {
        (pillFont.ascender - pillFont.descender + pillFont.leading).rounded(.up) + 2 * pillPadV
    }

    static func pillSize(_ text: String) -> CGSize {
        CGSize(width: singleLineWidth(text, font: pillFont) + 2 * pillPadH, height: pillHeight)
    }

    /// 第11条 解锁 capsule and 第9条 已暂停 marker: a 12 pt label after an 11 pt symbol, 26 pt high.
    static let badgeFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    static let badgeHeight: CGFloat = 26
    static let badgeSymbolWidth: CGFloat = 14
    static let badgePadH: CGFloat = 10
    static let badgeSpacing: CGFloat = 4

    static func badgeSize(_ label: String) -> CGSize {
        CGSize(width: badgePadH + badgeSymbolWidth + badgeSpacing + singleLineWidth(label, font: badgeFont) + badgePadH,
               height: badgeHeight)
    }

    static func unlockCapsuleSize(_ locale: UILocale) -> CGSize {
        badgeSize(Strings.text(SubtitleContent.unlockLabel, locale))
    }

    /// Whole text-block size (incl. plate padding, line gap, reserved primary line). No 「AI 合成声音」 tag (D13).
    /// Uses metrics.maxLines, like the drawing (OutlinedText), so hit rects match the glyphs.
    /// The preview draws SubtitleContent.previewSample (for `display`, 第20条) with the current style.
    static func blockSize(content: SubtitleVisibleContent, lines: SubtitleLines?, metrics: SubtitleMetrics,
                          textWidth: CGFloat, locale: UILocale = .zhHans, display: IslandDisplay = .bilingual, fixedBackdrop: Bool = false) -> CGSize {
        switch content {
        case .none: return .zero
        case .paused: return pillSize(SubtitleContent.pausedLabel(locale))
        case .preview:
            return blockSize(content: .text, lines: SubtitleContent.previewSample(locale, display: display, extraLanguages: metrics.extraLines),
                             metrics: metrics, textWidth: textWidth, locale: locale, display: display, fixedBackdrop: fixedBackdrop)
        case .toast: return pillSize(SubtitleContent.lockedToast(locale))
        case .text:
            guard let lines else { return .zero }
            if fixedBackdrop { return metrics.fixedPlateSize(textWidth: textWidth, display: display) }
            var width: CGFloat = 0, height: CGFloat = 0
            if let secondary = lines.secondary {
                let font = secondaryFont(metrics)
                let fit = fitted(secondary, font: font, lineHeight: metrics.secondaryLineHeight, width: textWidth, maxLines: metrics.maxLines)
                let size = textSize(fit, font: font, lineHeight: metrics.secondaryLineHeight, width: textWidth)
                width = max(width, size.width)
                height += size.height
            }
            var primaryHeight: CGFloat?
            if let primary = lines.primary {
                let sourceOnly = display == .source
                let font = primaryFont(metrics, sourceOnly: sourceOnly)
                let lineHeight = sourceOnly ? metrics.sourceOnlyLineHeight : metrics.primaryLineHeight
                let fit = fitted(primary, font: font, lineHeight: lineHeight, width: textWidth, maxLines: metrics.maxLines)
                let size = textSize(fit, font: font, lineHeight: lineHeight, width: textWidth)
                width = max(width, size.width)
                primaryHeight = size.height
            } else if lines.reservePrimary {
                primaryHeight = metrics.primaryLineHeight
            }
            if let primaryHeight {
                if lines.secondary != nil { height += metrics.lineGap }
                height += primaryHeight
            }
            // A pending translation keeps one line in a content-sized plate.
            for (index, extra) in lines.extras.prefix(metrics.extraLines).enumerated() {
                if height > 0 { height += metrics.lineGap }
                if extra.isEmpty {
                    height += metrics.extraLineHeight
                    continue
                }
                let font = extraFont(metrics)
                let fit = fitted(extra, font: font, lineHeight: metrics.extraLineHeight, width: textWidth,
                                 maxLines: metrics.maxLines(forExtraAt: index))
                let size = textSize(fit, font: font, lineHeight: metrics.extraLineHeight, width: textWidth)
                width = max(width, size.width)
                height += size.height
            }
            guard width > 0 || height > 0 else { return .zero }
            return CGSize(width: width + 2 * SubtitleMetrics.platePadH, height: height + 2 * SubtitleMetrics.platePadV)
        }
    }
}

/// Draws fitted, aligned (default centred), outlined text. Never takes the mouse.
/// 第8条: when a growing caption starts a new line, the shown lines roll up by whole lines with a 0.2 s
/// upward slide; text leaving the top fades out over the stroke inset instead of a "…".
/// 第24条: everything is clipped to the view's own text slot (plus `edgeAllowance` above and below, at most
/// half the gap to the neighbouring block), so a sliding block never draws into the other one or past the
/// window edge; both clip edges are soft (destinationOut gradients that reach full erasure exactly at the
/// edge), and while a slide runs they widen to `slideFadeFraction` of a line, so lines leaving or entering
/// fade out before the edge instead of being cut by a hard seam.
final class OutlinedTextNSView: NSView {
    static let slideDuration: CFTimeInterval = 0.2
    /// 第24条: the soft edge while sliding, in line heights (full erasure at the clip edge → none inside).
    static let slideFadeFraction: CGFloat = 0.3
    /// 第24条: how far (in line heights) the content must have moved, or still has to move, before the
    /// sliding fade is at full strength, so the bands grow in from the resting look and settle back into it.
    static let slideFadeRamp: CGFloat = 0.1

    /// 第24条: ink may reach this far above / below the text slot. SubtitleMetrics.lineGap is
    /// 4/30 of the primary font size, so 2/30 of a block's own font size keeps two neighbouring blocks'
    /// clip rects apart (the secondary font is smaller than the primary).
    static func edgeAllowance(fontSize: CGFloat) -> CGFloat { fontSize * 2 / 30 }

    private(set) var text = ""
    private(set) var font = NSFont.systemFont(ofSize: 30)
    private(set) var fillColor = NSColor.white
    private(set) var strokeColor = CaptionTextAppearance.defaultOutline
    private(set) var strokeWidth: CGFloat = 2.7
    private(set) var lineHeight: CGFloat = 39
    private(set) var maxWidth: CGFloat = 600
    private(set) var maxLines = subtitleMaxLines
    private(set) var alignment = SubtitleAlignment.center
    /// UTF-16 offset of the first line shown.
    private(set) var visibleStart = 0
    /// A roll-up in progress: drawn from `from` (lines above the new first line), sliding up by `lines`.
    private(set) var slide: (from: Int, lines: Int, began: CFTimeInterval)?
    private var slideTimer: Timer?
    /// Tests: the animation clock.
    var clock: () -> CFTimeInterval = CACurrentMediaTime

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // Drawn by hand, so expose the caption to VoiceOver explicitly.
    override func isAccessibilityElement() -> Bool { !text.isEmpty }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityLabel() -> String? { text }
    override func accessibilityValue() -> Any? { text }

    func configure(text: String, font: NSFont, fillColor: NSColor, strokeWidth: CGFloat, lineHeight: CGFloat,
                   maxWidth: CGFloat, maxLines: Int, alignment: SubtitleAlignment,
                   strokeColor: NSColor = CaptionTextAppearance.defaultOutline) {
        let sameLayout = font == self.font && abs(lineHeight - self.lineHeight) < 0.01 && abs(maxWidth - self.maxWidth) < 0.01
            && maxLines == self.maxLines
        let previousText = self.text
        // A roll during a running slide starts from the lines that slide was heading to (the rest snaps).
        let previousStart = visibleStart
        self.text = text
        self.font = font
        self.fillColor = fillColor
        self.strokeColor = strokeColor
        self.strokeWidth = strokeWidth
        self.lineHeight = lineHeight
        self.maxWidth = maxWidth
        self.maxLines = maxLines
        self.alignment = alignment
        let roll = SubtitleTextMeasurer.roll(text, font: font, lineHeight: lineHeight, width: maxWidth, maxLines: maxLines)
        if !sameLayout {
            endSlide()
        } else if roll.visibleStart != previousStart {
            if let rolled = Self.rolledLines(from: previousText, start: previousStart, to: text, roll: roll, maxLines: maxLines) {
                slide = (previousStart, rolled, clock())
                startSlideTimer()
            } else {
                endSlide() // another caption, a revised head, or rolled back: no animation
            }
        }
        // Same first line: text only grew on the last line, a running slide carries on.
        visibleStart = roll.visibleStart
    }

    /// How many whole lines a continuation of the same caption rolled up by (nil: not a roll-up, no slide).
    /// The lines that left the top must be unchanged and the old first line must still start a line.
    static func rolledLines(from previous: String, start: Int, to text: String, roll: SubtitleTextMeasurer.Roll, maxLines: Int) -> Int? {
        guard roll.visibleStart > start, roll.starts.contains(start) else { return nil }
        let old = Array(previous.utf16), new = Array(text.utf16)
        guard old.count >= roll.visibleStart, new.count >= roll.visibleStart,
              old[..<roll.visibleStart] == new[..<roll.visibleStart] else { return nil }
        let lines = roll.starts.filter { $0 >= start && $0 < roll.visibleStart }.count
        return (1 ... max(1, maxLines)).contains(lines) ? lines : nil
    }

    var slideActive: Bool {
        guard let slide else { return false }
        return clock() - slide.began < Self.slideDuration
    }

    /// 0 → 1 (eased) while a slide runs, 1 otherwise.
    var slideProgress: CGFloat {
        guard let slide else { return 1 }
        let t = min(1, max(0, (clock() - slide.began) / Self.slideDuration))
        return CGFloat(1 - (1 - t) * (1 - t))
    }

    private func startSlideTimer() {
        guard slideTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.needsDisplay = true
                if !self.slideActive { self.endSlide() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        slideTimer = timer
    }

    private func endSlide() {
        slideTimer?.invalidate()
        slideTimer = nil
        if slide != nil {
            slide = nil
            needsDisplay = true
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { endSlide() }
    }

    /// 第24条: the only area this view draws into (view coordinates): the text slot (bounds minus the stroke inset
    /// above and below) plus `edgeAllowance` on both sides vertically; horizontally the whole bounds.
    var textClipRect: CGRect {
        let inset = SubtitleTextMeasurer.inset(stroke: strokeWidth)
        let allowance = min(inset, Self.edgeAllowance(fontSize: font.pointSize))
        let y = inset - allowance
        return CGRect(x: 0, y: y, width: bounds.width, height: max(0, bounds.height - 2 * y))
    }

    /// 第24条: strength (0…1) of the sliding fade at the clip edges: 0 at rest and at both ends of a slide.
    static func slideFadeStrength(progress: CGFloat, rolledLines: CGFloat, lineHeight: CGFloat) -> CGFloat {
        let extra = rolledLines * lineHeight
        let ramp = max(0.001, slideFadeRamp * lineHeight)
        let moved = extra * progress, remaining = extra * (1 - progress)
        return min(1, max(0, min(moved, remaining) / ramp))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, !text.isEmpty else { return }
        let animating = slideActive
        let from = animating ? (slide?.from ?? visibleStart) : visibleStart
        let rolledLines = animating ? CGFloat(slide?.lines ?? 0) : 0
        let progress = slideProgress
        let shown = SubtitleTextMeasurer.suffix(text, fromUTF16: from)
        let attributed = SubtitleTextMeasurer.attributed(shown, font: font, lineHeight: lineHeight, alignment: alignment)
        let inset = SubtitleTextMeasurer.inset(stroke: strokeWidth)
        let setter = CTFramesetterCreateWithAttributedString(attributed)
        // CoreText coordinates (y up): the shown lines hang from the top inset; while sliding, the block starts
        // `rolledLines` lines lower (the old first line on top) and moves up into place.
        let extra = rolledLines * lineHeight
        let top = bounds.height - inset + extra * progress
        let height = max(1, bounds.height - 2 * inset + extra)
        let path = CGPath(rect: CGRect(x: inset, y: top - height, width: max(1, bounds.width - 2 * inset), height: height), transform: nil)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), path, nil)
        // 第24条: the clip is symmetric, so the same rect in the flipped and the CoreText coordinates.
        let clip = textClipRect
        guard clip.height > 0, clip.width > 0 else { return }

        context.saveGState()
        context.textMatrix = .identity
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        context.clip(to: clip)
        // The edge fades erase only this view's own ink.
        context.beginTransparencyLayer(in: clip, auxiliaryInfo: nil)

        // Pass 1: outline + soft shadow.
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -1), blur: 4, color: NSColor.black.withAlphaComponent(0.6).cgColor)
        context.setTextDrawingMode(.stroke)
        context.setLineWidth(strokeWidth)
        context.setLineJoin(.round)
        context.setLineCap(.round)
        context.setStrokeColor(strokeColor.cgColor)
        CTFrameDraw(frame, context)
        context.restoreGState()

        // Pass 2: fill.
        context.setTextDrawingMode(.fill)
        context.setFillColor(fillColor.cgColor)
        CTFrameDraw(frame, context)

        // Soft clip edges (instead of a "…" or a hard cut): at rest only the overflow outside the slot fades
        // out; while sliding the fade reaches `slideFadeFraction` of a line into the slot.
        let slot = (bottom: inset, top: bounds.height - inset)
        let restBand = max(0, slot.bottom - clip.minY)
        fadeEdges(context, clip: clip, depth: restBand, strength: 1)
        if animating {
            let strength = Self.slideFadeStrength(progress: progress, rolledLines: rolledLines, lineHeight: lineHeight)
            fadeEdges(context, clip: clip, depth: Self.slideFadeFraction * lineHeight, strength: strength)
        }
        context.endTransparencyLayer()
        context.restoreGState()
    }

    /// Erases a band `depth` deep inside the top and bottom clip edges: `strength` at the edge, nothing at `depth`.
    private func fadeEdges(_ context: CGContext, clip: CGRect, depth: CGFloat, strength: CGFloat) {
        guard depth > 0.01, strength > 0.001 else { return }
        let depth = min(depth, clip.height / 2)
        let colors = [NSColor.black.withAlphaComponent(strength).cgColor, NSColor.black.withAlphaComponent(0).cgColor] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else { return }
        context.saveGState()
        context.setBlendMode(.destinationOut)
        context.saveGState()
        context.clip(to: CGRect(x: clip.minX, y: clip.maxY - depth, width: clip.width, height: depth))
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: clip.maxY), end: CGPoint(x: 0, y: clip.maxY - depth),
                                   options: [.drawsBeforeStartLocation])
        context.restoreGState()
        context.clip(to: CGRect(x: clip.minX, y: clip.minY, width: clip.width, height: depth))
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: clip.minY), end: CGPoint(x: 0, y: clip.minY + depth),
                                   options: [.drawsBeforeStartLocation])
        context.restoreGState()
    }
}

struct OutlinedText: NSViewRepresentable {
    let text: String
    let font: NSFont
    let fillColor: NSColor
    let strokeWidth: CGFloat
    let lineHeight: CGFloat
    let maxWidth: CGFloat
    var maxLines = subtitleMaxLines
    var alignment = SubtitleAlignment.center
    var textColor: SubtitleTextColor = .automatic

    func makeNSView(context: Context) -> OutlinedTextNSView {
        let view = OutlinedTextNSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = .clear
        // 第24条: second guard; draw(_:) already clips to textClipRect (inside the bounds).
        if #available(macOS 14, *) { view.clipsToBounds = true }
        return view
    }

    func updateNSView(_ view: OutlinedTextNSView, context: Context) {
        let appearance = CaptionTextAppearance(textColor)
        view.configure(text: text, font: font, fillColor: appearance?.fill ?? fillColor, strokeWidth: strokeWidth,
                       lineHeight: lineHeight, maxWidth: maxWidth, maxLines: maxLines, alignment: alignment,
                       strokeColor: appearance?.outline ?? CaptionTextAppearance.defaultOutline)
        view.invalidateIntrinsicContentSize()
        view.needsDisplay = true
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: OutlinedTextNSView, context: Context) -> CGSize? {
        MainActor.assumeIsolated {
            let fitted = SubtitleTextMeasurer.fitted(text, font: font, lineHeight: lineHeight, width: maxWidth, maxLines: maxLines)
            return SubtitleTextMeasurer.size(fitted, font: font, lineHeight: lineHeight, width: maxWidth, stroke: strokeWidth)
        }
    }
}

extension OutlinedText {
    /// Laid out at the text's own size; the stroke inset overflows into the plate padding.
    var laidOut: some View {
        padding(-SubtitleTextMeasurer.inset(stroke: strokeWidth))
    }
}
