// Bottom-subtitles SwiftUI views: outlined film-style text (no background by
// default, optional translucent plate), the 已暂停 / lock pills, the styled
// preview sample, the hover bar (⠿ 移动 drag, 原文/译文/双语, A− A+, 背景, 对齐, ◐,
// 暂停/继续 + 结束 or the meeting microphone + 离开会议, 🔒, ✕), the paused marker (第9条)
// and the 解锁 capsule of locked subtitles (第11条).
// #10: `opacity` fades the caption as one composited layer; the bar and the toast stay opaque.
// Style: the text aligns left / centre / right inside a column of fixed width
// (textWidth + plate padding) centred on the anchor, so it does not jitter as captions grow.

import AppKit
import LunaAudioCore
import SwiftUI

struct SubtitleRootView: View {
    struct Hooks {
        var dragBegan: () -> Void = {}
        var dragReturned: () -> Void = {}
        var reset: () -> Void = {}
    }

    @ObservedObject var model: SubtitleViewModel
    var hooks: Hooks

    var body: some View {
        let metrics = model.metrics
        // The text sits on the window bottom (top-docked: it hangs under the bar's place and grows downward,
        // SubtitleLayout.topDockedContentTop); the bar is an overlay at the controller's frozen inset (it never
        // moves with the text).
        // #10 方案 7: the one-time move hint sits in the bar's place (above the text, or at the top when top-docked).
        VStack(spacing: 0) {
            if model.topDocked {
                Spacer().frame(height: SubtitleMetrics.edge)
                if showsMoveHint {
                    moveHintRow
                } else if showsPausedBadge {
                    pausedBadgeRow
                } else {
                    Spacer().frame(height: SubtitleMetrics.barHeight)
                }
                Spacer().frame(height: SubtitleMetrics.barGap)
            } else {
                Spacer(minLength: 0)
                if showsMoveHint {
                    moveHintRow
                    Spacer().frame(height: SubtitleMetrics.barGap)
                } else if showsPausedBadge {
                    pausedBadgeRow
                    Spacer().frame(height: SubtitleMetrics.barGap)
                }
            }
            content(metrics: metrics)
                .compositingGroup()
                .opacity(model.visibleContent == .toast ? 1 : model.opacity)
                .animation(.easeInOut(duration: 0.15), value: model.opacity)
            if model.topDocked {
                Spacer(minLength: 0)
            } else {
                Spacer().frame(height: SubtitleMetrics.edge)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) {
            if model.barVisible && !model.locked {
                SubtitleHoverBar(model: model, hooks: hooks)
                    .frame(width: model.barWidth, height: SubtitleMetrics.barHeight)
                    .padding(.top, model.barTopInset)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .topLeading) {
            // 第11条: drawn exactly where the controller's hit rect is (SubtitleLayout.unlockRect).
            if model.locked && model.unlockVisible {
                SubtitleUnlockButton(label: Strings.text(SubtitleContent.unlockLabel, model.locale)) { model.unlock() }
                    .frame(width: model.unlockFrameLocal.width, height: model.unlockFrameLocal.height)
                    .offset(x: model.unlockFrameLocal.minX, y: model.unlockFrameLocal.minY)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.12), value: model.barVisible)
        .animation(.easeInOut(duration: 0.12), value: model.unlockVisible)
        .animation(.easeInOut(duration: 0.2), value: model.moveHintVisible)
        .environment(\.colorScheme, .dark)
    }

    private var showsMoveHint: Bool { model.moveHintVisible && !model.barVisible && !model.locked }
    /// 第9条: paused with the caption kept: a small click-through 已暂停 in the bar's place (not under the bar
    /// or the 解锁 capsule).
    private var showsPausedBadge: Bool {
        model.pausedBadge && model.contentShowing && !model.barVisible && !(model.locked && model.unlockVisible)
    }

    /// Lined up with the text (the column follows the alignment); faded with the caption, never takes clicks.
    private var pausedBadgeRow: some View {
        SubtitleBadge(symbol: "pause.fill", text: SubtitleContent.pausedLabel(model.locale))
            .padding(.horizontal, model.effectiveAlignment == .center ? 0 : SubtitleMetrics.platePadH)
            .frame(width: model.textWidth + 2 * SubtitleMetrics.platePadH, height: SubtitleMetrics.barHeight,
                   alignment: model.effectiveAlignment.badgeAlignment)
            .opacity(model.opacity)
            .allowsHitTesting(false)
            .transition(.opacity)
    }

    /// Left-aligned where the bar's ⠿ 移动 handle appears on hover; click-through (the window has no hit rect then).
    private var moveHintRow: some View {
        HStack(spacing: 0) {
            SubtitleMoveHint(text: Strings.text("拖这里可以移动字幕", model.locale))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(width: model.barTargetWidth, height: SubtitleMetrics.barHeight)
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    @ViewBuilder
    private func content(metrics: SubtitleMetrics) -> some View {
        switch model.visibleContent {
        case .paused:
            SubtitlePill(text: SubtitleContent.pausedLabel(model.locale))
        case .preview:
            styled(SubtitleContent.previewSample(model.locale, display: model.display, extraLanguages: model.requestedExtraLines), metrics: metrics)
        case .toast:
            SubtitlePill(text: SubtitleContent.lockedToast(model.locale))
        case .text:
            if let lines = model.lines {
                styled(lines, metrics: metrics)
                    .opacity(model.contentShowing ? 1 : 0)
                    .animation(model.contentShowing ? .easeOut(duration: 0.15) : .easeIn(duration: 0.6), value: model.contentShowing)
            }
        case .none:
            EmptyView()
        }
    }

    /// The text block placed in its column (SubtitleLayout.contentRect does the same math for the hit rect).
    private func styled(_ lines: SubtitleLines, metrics: SubtitleMetrics) -> some View {
        SubtitleTextBlock(lines: lines, metrics: metrics, textWidth: model.textWidth, backdrop: model.backdrop,
                          backdropOpacity: model.backdropOpacity, alignment: model.effectiveAlignment,
                          fixedBackdrop: model.fixedBackdrop, display: model.display, textColor: model.textColor)
            .frame(width: model.textWidth + 2 * SubtitleMetrics.platePadH, alignment: model.fixedBackdrop ? .center : model.effectiveAlignment.frameAlignment)
            .animation(.easeInOut(duration: 0.15), value: model.effectiveAlignment)
    }
}

private struct SubtitleTextBlock: View {
    let lines: SubtitleLines
    let metrics: SubtitleMetrics
    let textWidth: CGFloat
    let backdrop: Bool
    let backdropOpacity: Double
    let alignment: SubtitleAlignment
    let fixedBackdrop: Bool
    let display: IslandDisplay
    let textColor: SubtitleTextColor

    private var innerWidth: CGFloat { fixedBackdrop ? max(1, textWidth - 2 * SubtitleMetrics.platePadH) : textWidth }

    private var slotAlignment: Alignment {
        switch alignment {
        case .left: return .topLeading
        case .center: return .top
        case .right: return .topTrailing
        }
    }

    @ViewBuilder
    private func slot<Content: View>(_ height: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        if fixedBackdrop {
            content().frame(width: innerWidth, height: height, alignment: slotAlignment)
        } else {
            content()
        }
    }

    /// 多语言字幕: extra languages this screen has no room for (SubtitleLayout.effectiveLayout).
    private var hiddenExtras: Int { max(0, lines.extras.count - metrics.extraLines) }

    var body: some View {
        let sourceOnly = display == .source
        let primaryLineHeight = sourceOnly ? metrics.sourceOnlyLineHeight : metrics.primaryLineHeight
        VStack(alignment: alignment.horizontal, spacing: metrics.lineGap) {
            if lines.secondary != nil || (fixedBackdrop && display == .bilingual) {
                slot(CGFloat(metrics.maxLines) * metrics.secondaryLineHeight) {
                    if let secondary = lines.secondary {
                        OutlinedText(
                            text: secondary, font: SubtitleTextMeasurer.secondaryFont(metrics),
                            fillColor: NSColor(white: 0.86, alpha: 1), strokeWidth: metrics.secondaryStrokeWidth,
                            lineHeight: metrics.secondaryLineHeight, maxWidth: innerWidth,
                            maxLines: metrics.maxLines, alignment: alignment, textColor: textColor
                        ).laidOut
                    } else {
                        Color.clear
                    }
                }
            }
            slot(CGFloat(metrics.maxLines) * primaryLineHeight) {
                if let primary = lines.primary {
                    // D13: no 「AI 合成声音」 tag (legal approved 2026-11-17); the line uses the whole column.
                    OutlinedText(
                        text: primary, font: SubtitleTextMeasurer.primaryFont(metrics, sourceOnly: sourceOnly), fillColor: .white,
                        strokeWidth: sourceOnly ? metrics.sourceOnlyStrokeWidth : metrics.primaryStrokeWidth, lineHeight: primaryLineHeight,
                        maxWidth: innerWidth, maxLines: metrics.maxLines, alignment: alignment, textColor: textColor
                    ).laidOut
                } else if fixedBackdrop || lines.reservePrimary {
                    Color.clear.frame(width: 1, height: primaryLineHeight)
                }
            }
            // Each extra keeps its newest lines. A pending one keeps one line on a content-sized plate.
            // Extras that do not fit are counted in 「+N」.
            ForEach(0..<(fixedBackdrop && display != .source ? metrics.extraLines : min(lines.extras.count, metrics.extraLines)), id: \.self) { index in
                let extra = index < lines.extras.count ? lines.extras[index] : ""
                slot(metrics.extraSlotHeight(at: index)) {
                    if extra.isEmpty {
                        Color.clear.frame(width: 1, height: metrics.extraLineHeight)
                    } else {
                        OutlinedText(
                            text: extra, font: SubtitleTextMeasurer.extraFont(metrics),
                            fillColor: NSColor(white: 0.94, alpha: 1), strokeWidth: metrics.extraStrokeWidth,
                            lineHeight: metrics.extraLineHeight, maxWidth: innerWidth,
                            maxLines: metrics.maxLines(forExtraAt: index), alignment: alignment, textColor: textColor
                        ).laidOut
                    }
                }
            }
        }
        .padding(.horizontal, SubtitleMetrics.platePadH)
        .padding(.vertical, SubtitleMetrics.platePadV)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.black.opacity(backdrop ? backdropOpacity : 0))
        )
        .overlay(alignment: alignment == .right ? .topLeading : .topTrailing) {
            if hiddenExtras > 0 {
                SubtitleHiddenLanguages(count: hiddenExtras)
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: backdrop)
        .animation(.easeInOut(duration: 0.15), value: backdropOpacity)
    }
}

/// 多语言字幕: 「+N」, the extra languages hidden for lack of room (small, in the plate's free top corner).
private struct SubtitleHiddenLanguages: View {
    let count: Int

    var body: some View {
        Text("+\(count)")
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(.white.opacity(0.9))
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(Capsule().fill(Color.black.opacity(0.55)))
            .accessibilityLabel(Text("+\(count)"))
    }
}

/// #10 方案 7: 「⠿ 拖这里可以移动字幕」 (opaque like the bar; the caption opacity does not apply).
private struct SubtitleMoveHint: View {
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Text("⠿").font(.system(size: 13, weight: .bold))
            Text(text).font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize()
        }
        .foregroundColor(.white)
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(Capsule().fill(Color.black.opacity(0.72)))
        .overlay(Capsule().stroke(Color.white.opacity(0.35), lineWidth: 0.5))
        .accessibilityElement(children: .combine)
    }
}

/// 第9条 已暂停 marker: a small capsule with a symbol (sizes from SubtitleTextMeasurer.badgeSize).
private struct SubtitleBadge: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(spacing: SubtitleTextMeasurer.badgeSpacing) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold))
                .frame(width: SubtitleTextMeasurer.badgeSymbolWidth)
            Text(text).font(Font(SubtitleTextMeasurer.badgeFont)).lineLimit(1).fixedSize()
        }
        .foregroundColor(.white)
        .padding(.horizontal, SubtitleTextMeasurer.badgePadH)
        .frame(height: SubtitleTextMeasurer.badgeHeight)
        .background(Capsule().fill(Color.black.opacity(0.62)))
        .accessibilityElement(children: .combine)
    }
}

/// 第11条: 🔓 解锁 on locked subtitles (the bar's dark capsule; the caption opacity does not apply).
struct SubtitleUnlockButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: SubtitleTextMeasurer.badgeSpacing) {
                Image(systemName: "lock.open.fill").font(.system(size: 11, weight: .semibold))
                    .frame(width: SubtitleTextMeasurer.badgeSymbolWidth)
                Text(label).font(Font(SubtitleTextMeasurer.badgeFont)).lineLimit(1).fixedSize()
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Capsule().fill(Color.black.opacity(0.72)))
            .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct SubtitlePill: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(.white)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, SubtitleTextMeasurer.pillPadH)
            .padding(.vertical, SubtitleTextMeasurer.pillPadV)
            .background(Capsule().fill(Color.black.opacity(0.62)))
    }
}

// MARK: - hover bar

struct SubtitleHoverBar: View {
    @ObservedObject var model: SubtitleViewModel
    let hooks: SubtitleRootView.Hooks

    var body: some View {
        HStack(spacing: 5) {
            DragHandle(onDragBegan: hooks.dragBegan, onDragReturned: hooks.dragReturned, onReset: hooks.reset, locale: model.locale)
                .frame(width: DragHandleNSView.width(label: text("移动")), height: 26)
                .help(Strings.text("拖动调整位置，双击复位", model.locale))
            SubtitleDisplayPicker(selection: model.display, locale: model.locale) { model.pickDisplay($0) }
            Divider().frame(height: 16).overlay(Color.white.opacity(0.18))
            BarButton(selected: false, help: text("缩小字号")) { model.stepFont(-1) } label: { Text("A−") }
                .disabled(!model.canShrink)
                .accessibilityLabel(text("缩小字号"))
            BarButton(selected: false, help: text("放大字号")) { model.stepFont(1) } label: { Text("A+") }
                .disabled(!model.canGrow)
                .accessibilityLabel(text("放大字号"))
            BarButton(selected: model.backdrop, help: text("半透明背景")) { model.toggleBackdrop() } label: { Text(text("背景")).lineLimit(1).fixedSize() }
                .accessibilityLabel(text("半透明背景"))
                .accessibilityAddTraits(model.backdrop ? .isSelected : [])
            // The drawn alignment (a pinned 居中 shows as its edge), so the button matches the text.
            BarButton(selected: false, help: alignmentHelp) { model.cycleAlignment() } label: {
                Image(systemName: Self.alignmentSymbol(model.effectiveAlignment)).font(.system(size: 12, weight: .semibold))
            }
            .accessibilityLabel(alignmentHelp)
            BarButton(selected: model.opacity < 0.999, help: opacityHelp) { model.cycleOpacity() } label: {
                Image(systemName: "circle.lefthalf.filled").font(.system(size: 12, weight: .semibold))
            }
            .accessibilityLabel(opacityHelp)
            Divider().frame(height: 16).overlay(Color.white.opacity(0.18))
            if let microphone = model.meetingMicrophone {
                // Meeting: 关麦 / 开麦 / 举手 (the bar is meetingBarExtraWidth wider for it).
                BarButton(selected: microphone == .on, help: microphone.buttonHelp(model.locale)) { model.toggleMicrophone() } label: {
                    Image(systemName: microphone.symbol).font(.system(size: 12, weight: .semibold))
                }
                .disabled(microphone.action == nil)
                .accessibilityLabel(Strings.format("{0}，{1}", model.locale, microphone.label(model.locale), microphone.buttonHelp(model.locale)))
                // 第9条: 离开会议 (the main window confirms first).
                BarButton(selected: false, help: text("离开会议（会先在主窗口确认）")) { model.leaveMeeting() } label: {
                    Image(systemName: "rectangle.portrait.and.arrow.right").font(.system(size: 12, weight: .semibold))
                }
                .disabled(!model.canStop)
                .accessibilityLabel(text("离开会议（会先在主窗口确认）"))
            } else {
                // 第9条: 暂停 / 继续 and 结束 (two taps), icon-only so the bar keeps one width per locale.
                let paused = model.snapshot.status == .paused
                BarButton(selected: false, help: text(paused ? "继续" : "暂停")) { model.togglePause() } label: {
                    Image(systemName: paused ? "play.fill" : "pause.fill").font(.system(size: 11, weight: .bold))
                }
                .disabled(!model.canTogglePause)
                .accessibilityLabel(text(paused ? "继续" : "暂停"))
                BarButton(selected: false, tint: model.confirmingStop ? .confirm : .danger,
                          help: text(model.confirmingStop ? "再点一次结束" : "结束")) { model.tapStop() } label: {
                    Image(systemName: "stop.fill").font(.system(size: 10, weight: .bold))
                }
                .disabled(!model.canStop)
                .accessibilityLabel(text(model.confirmingStop ? "再点一次结束" : "结束"))
            }
            BarButton(selected: false, help: text("锁定位置，不再显示控制条")) { model.lock() } label: {
                Image(systemName: "lock").font(.system(size: 12, weight: .semibold))
            }
            .accessibilityLabel(text("锁定位置，不再显示控制条"))
            BarButton(selected: false, help: text("关闭底部字幕")) { model.close() } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
            }
            .accessibilityLabel(text("关闭底部字幕"))
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // #10: the bar's empty space drags too (no double-click reset there; buttons win the hit test).
        .background(DragArea(onDragBegan: hooks.dragBegan, onDragReturned: hooks.dragReturned))
        .background(Capsule().fill(Color.black.opacity(0.72)))
        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.5))
        .font(.system(size: 13, weight: .medium))
        .foregroundColor(.white)
    }

    private func text(_ source: String) -> String { Strings.text(source, model.locale) }

    private var opacityHelp: String {
        Strings.format("字幕透明度：{0}", model.locale, "\(Int((model.opacity * 100).rounded()))%")
    }

    private var alignmentHelp: String { Self.alignmentHelp(model.effectiveAlignment, locale: model.locale) }

    /// The 对齐 button's tooltip / accessibility label for the drawn alignment.
    static func alignmentHelp(_ alignment: SubtitleAlignment, locale: UILocale) -> String {
        Strings.format("字幕对齐：{0}", locale, alignment.label(locale))
    }

    static func alignmentSymbol(_ alignment: SubtitleAlignment) -> String {
        switch alignment {
        case .left: return "text.alignleft"
        case .center: return "text.aligncenter"
        case .right: return "text.alignright"
        }
    }
}

private struct BarButton<Label: View>: View {
    /// `danger`: a red symbol (结束); `confirm`: the red-filled capsule of the second tap (确认结束).
    enum Tint { case plain, danger, confirm }

    let selected: Bool
    var tint: Tint = .plain
    let help: String
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @Environment(\.isEnabled) private var isEnabled

    private static var red: Color { Color(red: 0.96, green: 0.35, blue: 0.35) }

    private var fill: Color {
        switch tint {
        case .confirm: return Self.red
        case .plain, .danger: return selected ? IslandTokens.brand.opacity(IslandTokens.subtitleBrandTintOpacity) : Color.white.opacity(0.08)
        }
    }

    private var foreground: Color {
        switch tint {
        case .confirm: return .white
        case .danger: return Self.red
        // U6 contrast: white on the green tint (the tint marks the selection).
        case .plain: return selected ? IslandTokens.onBrandTint : .white
        }
    }

    var body: some View {
        Button(action: action) {
            label()
                .frame(minWidth: 24)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Capsule().fill(fill))
                .foregroundColor(foreground)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.35)
        .help(help)
    }
}

/// 原文 / 译文 / 双语 (a restyled copy of the island's DisplayPicker).
private struct SubtitleDisplayPicker: View {
    let selection: IslandDisplay
    let locale: UILocale
    let onSelect: (IslandDisplay) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(IslandDisplay.allCases, id: \.self) { display in
                let selected = display == selection
                Button { if !selected { onSelect(display) } } label: {
                    Text(CaptionPresentation.displayLabel(display, locale: locale))
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundColor(selected ? .black : .white.opacity(0.8))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(selected ? IslandTokens.brand : Color.clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(CaptionPresentation.displayLabel(display, locale: locale))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(Color.white.opacity(0.08)))
    }
}

// MARK: - drag handle

private struct DragHandle: NSViewRepresentable {
    let onDragBegan: () -> Void
    let onDragReturned: () -> Void
    let onReset: () -> Void
    let locale: UILocale

    func makeNSView(context: Context) -> DragHandleNSView { DragHandleNSView() }

    func updateNSView(_ view: DragHandleNSView, context: Context) {
        view.onDragBegan = onDragBegan
        view.onDragReturned = onDragReturned
        view.onReset = onReset
        view.label = Strings.text("移动", locale)
        view.helpText = Strings.text("拖动调整位置，双击复位", locale)
        view.toolTip = view.helpText
        view.needsDisplay = true
    }
}

/// The hover bar's background: a drag surface without the double-click reset, drawing nothing.
private struct DragArea: NSViewRepresentable {
    let onDragBegan: () -> Void
    let onDragReturned: () -> Void

    func makeNSView(context: Context) -> DragHandleNSView {
        let view = DragHandleNSView()
        view.style = .area
        return view
    }

    func updateNSView(_ view: DragHandleNSView, context: Context) {
        view.onDragBegan = onDragBegan
        view.onDragReturned = onDragReturned
    }
}

final class DragHandleNSView: NSView {
    /// `handle`: the 「⠿ 移动」 pill (double-click resets); `area`: the bar background (drag only, draws nothing).
    enum Style { case handle, area }

    var style = Style.handle
    var label = "移动"
    var onDragBegan: () -> Void = {}
    var onDragReturned: () -> Void = {}
    var onReset: () -> Void = {}

    static let glyphFont = NSFont.systemFont(ofSize: 15, weight: .bold)
    static let labelFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    static let glyph = "⠿"

    /// Width of the 「⠿ 移动」 pill for a (localised) label.
    static func width(label: String) -> CGFloat {
        let glyphWidth = NSAttributedString(string: glyph, attributes: [.font: glyphFont]).size().width
        let labelWidth = NSAttributedString(string: label, attributes: [.font: labelFont]).size().width
        return (8 + glyphWidth + 3 + labelWidth + 9).rounded(.up)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func isAccessibilityElement() -> Bool { style == .handle }
    override func accessibilityRole() -> NSAccessibility.Role? { .handle }
    var helpText = "拖动调整位置，双击复位"
    override func accessibilityLabel() -> String? { helpText }
    /// VoiceOver press = the double-click reset (dragging needs a pointer).
    override func accessibilityPerformPress() -> Bool {
        onReset()
        return true
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, style == .handle {
            onReset()
            return
        }
        onDragBegan()
        window?.performDrag(with: event)
        onDragReturned()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard style == .handle else { return }
        let pill = NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 2), xRadius: (bounds.height - 4) / 2, yRadius: (bounds.height - 4) / 2)
        NSColor.white.withAlphaComponent(0.12).setFill()
        pill.fill()
        let glyph = NSAttributedString(string: Self.glyph, attributes: [
            .font: Self.glyphFont, .foregroundColor: NSColor.white.withAlphaComponent(0.85),
        ])
        let text = NSAttributedString(string: label, attributes: [
            .font: Self.labelFont, .foregroundColor: NSColor.white.withAlphaComponent(0.9),
        ])
        let glyphSize = glyph.size(), textSize = text.size()
        let total = glyphSize.width + 3 + textSize.width
        var x = (bounds.width - total) / 2
        glyph.draw(at: NSPoint(x: x, y: (bounds.height - glyphSize.height) / 2))
        x += glyphSize.width + 3
        text.draw(at: NSPoint(x: x, y: (bounds.height - textSize.height) / 2))
    }
}
