// Island SwiftUI views, derived from SaySo NotchView.swift (closed pill +
// opened panel, NotchShape radii, spring animations, ScrollingTranscriptText)
// and Meeting/MeetingLiveView.swift (transcript cards, 重点关注 star with the
// yellow highlight). SaySo black palette; Luna green for primary actions.

import LunaAudioCore
import SwiftUI

struct IslandView: View {
    @ObservedObject var model: IslandViewModel

    /// 第22条: top centre keeps the notch ears; a corner island is a fully rounded card (IslandOutline).
    private var shape: IslandOutline {
        IslandOutline(ears: model.placement.isCentred, isOpen: model.isOpen)
    }

    var body: some View {
        let size = model.currentSize
        let placement = model.placement
        let corner = !placement.isCentred
        VStack(spacing: 0) {
            layout
                .frame(width: size.width, height: size.height, alignment: .top)
                .background(IslandTokens.background)
                .clipShape(shape)
                // A corner card is drawn over app windows (light ones too): a hairline border and a light shadow
                // even when closed. Top centre keeps today's open-only shadow.
                .overlay(shape.stroke(corner ? IslandTokens.border : .clear, lineWidth: 1))
                .shadow(color: model.isOpen ? .black.opacity(0.7) : (corner ? .black.opacity(0.35) : .clear), radius: corner && !model.isOpen ? 4 : 6)
                .animation(model.isOpen ? IslandTokens.openAnimation : IslandTokens.closeAnimation, value: model.isOpen)
                .animation(IslandTokens.openAnimation, value: size)
                .contentShape(Rectangle())
                .onTapGesture { model.tap() }
        }
        // 第22条: the same rect as IslandGeometry.islandRect (hit testing), relative to the full-width panel whose
        // top is the screen top.
        .padding(.top, model.geometry.topOffset)
        .padding(.horizontal, corner ? IslandPlacement.cornerSideInset : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: IslandLayoutAnchor.alignment(placement))
        .preferredColorScheme(.dark)
    }

    private var layout: some View {
        VStack(alignment: .leading, spacing: 0) {
            IslandHeader(model: model)
                .frame(height: model.geometry.headerHeight)
            if model.isOpen {
                IslandOpenedContent(model: model)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.92, anchor: IslandLayoutAnchor.unitPoint(model.placement))
                            .combined(with: .opacity).animation(.easeOut(duration: 0.3)),
                        removal: .opacity.animation(.easeOut(duration: 0.15))
                    ))
            } else {
                CaptionStrip(lines: model.stripLines, fontScale: model.fontScale, locale: model.locale,
                             equalTranslationSize: model.equalTranslationSize, textColor: model.textColor)
                    .padding(.top, 2)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, model.isOpen ? IslandTokens.openedTopRadius + 4 : model.closedPadding)
    }
}

// MARK: - header (the notch row)

struct IslandHeader: View {
    @ObservedObject var model: IslandViewModel

    var body: some View {
        HStack(spacing: 0) {
            leading
            Spacer(minLength: model.geometry.notchGap + 8)
            trailing
        }
    }

    /// Left of the notch: the status dot and the timer.
    var leading: some View {
        // 第19条 窄 (closed): a slightly smaller timer so h:mm:ss fits beside the notch.
        let compact = model.compactHeader && !model.isOpen
        return HStack(spacing: compact ? 5 : 6) {
            // A meeting is live while my microphone is closed: the dot and the timer keep going.
            StatusDot(status: model.snapshot.meetingLive ? .recording : model.snapshot.status, locale: model.locale)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(CaptionPresentation.formatElapsed(ms: CaptionPresentation.liveElapsedMs(
                    model.snapshot, receivedAt: model.receivedAt, now: context.date
                )))
                .font(.system(size: compact ? 11 : 12, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundColor(IslandTokens.textPrimary)
            }
        }
    }

    /// Right of the notch: status / microphone capsule / 原文·译文·双语, and the 译音 icon.
    var trailing: some View {
        HStack(spacing: 6) {
            if let microphone = model.snapshot.effectiveMicrophone {
                if model.isOpen {
                    Text(CaptionPresentation.statusLabel(model.snapshot, locale: model.locale))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(IslandTokens.textSecondary)
                }
                MicrophoneCapsule(microphone: microphone, locale: model.locale, compact: model.compactHeader)
            } else if model.isOpen {
                Text(CaptionPresentation.statusLabel(model.snapshot.status, locale: model.locale))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(IslandTokens.textSecondary)
            } else if model.compactHeader {
                // 第19条 窄: an icon instead of 原文/译文/双语 (the label stays in the tooltip / VoiceOver).
                Image(systemName: IslandDisplaySymbol.name(model.display))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(IslandTokens.textSecondary)
                    .help(CaptionPresentation.displayLabel(model.display, locale: model.locale))
                    .accessibilityLabel(CaptionPresentation.displayLabel(model.display, locale: model.locale))
            } else {
                Text(CaptionPresentation.displayLabel(model.display, locale: model.locale))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(IslandTokens.textSecondary)
            }
            Image(systemName: model.snapshot.ttsEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(model.snapshot.ttsEnabled ? IslandTokens.brand : IslandTokens.textTertiary)
                .help(Strings.text(model.snapshot.ttsEnabled ? "译音已开启" : "译音已关闭", model.locale))
        }
    }
}

/// Meeting microphone state (iOS PiP capsule): 已开麦 green, 已闭麦 grey, 全体禁言中 orange, 已举手 brand outline.
struct MicrophoneCapsule: View {
    let microphone: MeetingMicrophone
    var locale: UILocale = .zhHans
    /// 第19条 窄: the symbol only (the label stays for VoiceOver).
    var compact = false

    private var colors: (foreground: Color, fill: Color) {
        switch microphone {
        case .on: return (IslandTokens.brand, IslandTokens.brand.opacity(0.18))
        case .off: return (IslandTokens.textSecondary, IslandTokens.card)
        case .locked: return (Color.orange, Color.orange.opacity(0.16))
        case .requested: return (IslandTokens.brand, IslandTokens.card)
        }
    }

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: microphone.symbol).font(.system(size: 9, weight: .semibold))
            if !compact {
                Text(microphone.label(locale)).font(.system(size: 10, weight: .semibold)).lineLimit(1)
            }
        }
        .foregroundColor(colors.foreground)
        .padding(.horizontal, compact ? 5 : 7)
        .padding(.vertical, 2)
        .background(Capsule().fill(colors.fill))
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Strings.format("麦克风：{0}", locale, microphone.label(locale)))
    }
}

/// 第19条 窄: the compact closed header's symbol for 原文 / 译文 / 双语.
enum IslandDisplaySymbol {
    static func name(_ display: IslandDisplay) -> String {
        switch display {
        case .source: return "quote.bubble"
        case .translation: return "character.bubble"
        case .bilingual: return "text.bubble"
        }
    }
}

private struct StatusDot: View {
    let status: IslandStatus
    let locale: UILocale
    @State private var pulse = false

    private var color: Color {
        switch status {
        case .recording, .error: return IslandTokens.recording
        case .paused: return Color.orange
        case .connecting, .processing: return IslandTokens.textSecondary
        case .idle, .finished: return IslandTokens.textTertiary
        }
    }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .opacity(status == .recording && pulse ? 0.35 : 1)
            .animation(status == .recording ? .easeInOut(duration: 0.8).repeatForever(autoreverses: true) : .default, value: pulse)
            .onAppear { pulse = true }
            .accessibilityLabel(CaptionPresentation.statusLabel(status, locale: locale))
    }
}

// MARK: - closed caption strip

private struct CaptionStrip: View {
    let lines: [CaptionLine]
    let fontScale: CGFloat
    let locale: UILocale
    let equalTranslationSize: Bool
    let textColor: SubtitleTextColor

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if lines.isEmpty {
                Text(CaptionPresentation.listening(locale))
                    .font(.system(size: 12 * fontScale))
                    .foregroundColor(IslandTokens.textTertiary)
                    .lineLimit(1)
                    .frame(height: 17 * fontScale)
            } else {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    let appearance = line.role == .pending ? nil : CaptionTextAppearance(textColor)
                    HStack(spacing: 5 * fontScale) {
                        // 多语言字幕: each language's line starts with its tag.
                        if let label = line.label {
                            LanguageTag(text: label, fontScale: fontScale)
                        }
                        TailText(
                            text: line.text,
                            font: stripFont(line),
                            color: stripColor(line),
                            appearance: appearance
                        )
                    }
                    .frame(height: CaptionPresentation.stripLineHeight(line, equalTranslationSize: equalTranslationSize) * fontScale)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 第20条: the 「翻译中…」 placeholder (.pending) is grey italic like the opened cards, at the primary height.
    /// 多语言字幕: an extra language's line is 12 pt (its pending placeholder 11 pt italic).
    private func stripFont(_ line: CaptionLine) -> Font {
        if line.role == .secondary { return .system(size: 11 * fontScale) }
        let size = CaptionPresentation.translationFontSize(expanded: false, extra: line.extra,
                                                            pending: line.role == .pending, equal: equalTranslationSize)
        return line.role == .pending ? .system(size: size * fontScale).italic() : .system(size: size * fontScale, weight: .medium)
    }

    private func stripColor(_ line: CaptionLine) -> Color {
        switch line.role {
        case .primary: return IslandTokens.textPrimary.opacity(line.extra ? 0.86 : line.done ? 1 : 0.88)
        case .secondary: return IslandTokens.textSecondary
        case .pending: return IslandTokens.textTertiary
        }
    }
}

/// 多语言字幕: the small language tag (英 / EN) before a caption line on the island.
struct LanguageTag: View {
    let text: String
    let fontScale: CGFloat

    var body: some View {
        Text(text)
            .font(.system(size: 9.5 * fontScale, weight: .semibold))
            .foregroundColor(IslandTokens.textSecondary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 4 * fontScale)
            .frame(height: 14 * fontScale)
            .background(RoundedRectangle(cornerRadius: 3 * fontScale).fill(IslandTokens.surface))
            .accessibilityHidden(true)
    }
}

/// One line that keeps its newest characters visible (SaySo
/// ScrollingTranscriptText): overflow scrolls off to the left, no ellipsis.
private struct TailText: View {
    let text: String
    let font: Font
    let color: Color
    let appearance: CaptionTextAppearance?
    @State private var textWidth: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            Text(text)
                .font(font)
                .foregroundColor(appearance.map { Color(nsColor: $0.fill) } ?? color)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .background(GeometryReader { inner in
                    Color.clear.preference(key: TailWidthKey.self, value: inner.size.width)
                })
                .captionContrastShadow(appearance)
                .offset(x: -max(0, textWidth - geo.size.width))
                .animation(.linear(duration: 0.12), value: textWidth)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
                .clipped()
        }
        .onPreferenceChange(TailWidthKey.self) { textWidth = $0 }
    }
}

private extension View {
    @ViewBuilder
    func captionContrastShadow(_ appearance: CaptionTextAppearance?) -> some View {
        if let appearance {
            let outline = Color(nsColor: appearance.outline)
            self.shadow(color: outline, radius: 0.8, x: 0, y: -0.5)
                .shadow(color: outline, radius: 0.8, x: 0, y: 0.5)
        } else {
            self
        }
    }
}

private struct TailWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

// MARK: - opened panel

struct IslandOpenedContent: View {
    @ObservedObject var model: IslandViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            controls
            cards
        }
        .padding(.top, 6)
        .padding(.bottom, 14)
    }

    private var status: IslandStatus { model.snapshot.status }

    @ViewBuilder
    var controls: some View {
        if let microphone = model.snapshot.effectiveMicrophone {
            meetingControls(microphone)
        } else {
            sessionControls
        }
    }

    /// Meeting: 开麦 / 关麦 / 举手, 离开会议… (the page asks for confirmation; nothing leaves from here), 返回会议.
    private func meetingControls(_ microphone: MeetingMicrophone) -> some View {
        HStack(spacing: 8) {
            Button { if let action = microphone.action { model.send(action) } } label: {
                Label(microphone.buttonLabel(model.locale), systemImage: microphone.symbol)
            }
            .buttonStyle(IslandButtonStyle(
                fill: microphone == .on ? IslandTokens.card : IslandTokens.brand,
                foreground: microphone == .on ? IslandTokens.textPrimary : .black
            ))
            .disabled(microphone.action == nil)
            .help(microphone.buttonHelp(model.locale))
            Button { model.send(.stop) } label: { Label(Strings.text("离开会议", model.locale), systemImage: "rectangle.portrait.and.arrow.right") }
                .buttonStyle(IslandButtonStyle(fill: IslandTokens.recording.opacity(0.22), foreground: IslandTokens.recording))
                .help(Strings.text("离开会议（会先在主窗口确认）", model.locale))
            Spacer(minLength: 4)
            DisplayPicker(selection: model.display, locale: model.locale) { model.send(.setDisplay($0)) }
            Button { model.send(.openMain) } label: { Label(Strings.text("返回会议", model.locale), systemImage: "macwindow") }
                .buttonStyle(IslandButtonStyle(fill: IslandTokens.card, foreground: IslandTokens.textPrimary))
                .help(Strings.text("返回会议", model.locale))
            windowButtons
        }
        .labelStyle(CompactLabelStyle(iconOnly: model.compactControls))
    }

    private var sessionControls: some View {
        HStack(spacing: 8) {
            if status == .paused {
                Button { model.send(.resume) } label: { Label(Strings.text("继续", model.locale), systemImage: "play.fill") }
                    .buttonStyle(IslandButtonStyle(fill: IslandTokens.brand, foreground: .black))
                    .help(Strings.text("继续", model.locale))
            } else {
                Button { model.send(.pause) } label: { Label(Strings.text("暂停", model.locale), systemImage: "pause.fill") }
                    .buttonStyle(IslandButtonStyle(fill: IslandTokens.card, foreground: IslandTokens.textPrimary))
                    .help(Strings.text("暂停", model.locale))
                    .disabled(status != .recording)
            }
            Button { model.tapStop() } label: {
                Label(Strings.text(model.confirmingStop ? "确认结束" : "结束", model.locale), systemImage: "stop.fill")
                    // 窄: 确认结束 keeps its words (the second tap must be deliberate).
                    .labelStyle(CompactLabelStyle(iconOnly: model.compactControls && !model.confirmingStop))
            }
            .buttonStyle(IslandButtonStyle(
                fill: model.confirmingStop ? IslandTokens.recording : IslandTokens.recording.opacity(0.22),
                foreground: model.confirmingStop ? .white : IslandTokens.recording
            ))
            .disabled(status == .idle || status == .finished)
            .help(Strings.text(model.confirmingStop ? "确认结束" : "结束", model.locale))
            Spacer(minLength: 4)
            DisplayPicker(selection: model.display, locale: model.locale) { model.send(.setDisplay($0)) }
            Button { model.send(.toggleTts) } label: {
                Label(Strings.text("译音", model.locale), systemImage: model.snapshot.ttsEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
            }
            .buttonStyle(IslandButtonStyle(
                fill: model.snapshot.ttsEnabled ? IslandTokens.brand.opacity(IslandTokens.brandTintOpacity) : IslandTokens.card,
                foreground: model.snapshot.ttsEnabled ? IslandTokens.onBrandTint : IslandTokens.textSecondary
            ))
            .help(Strings.text(model.snapshot.ttsEnabled ? "关闭译音播放" : "开启译音播放（请佩戴耳机）", model.locale))
            Button { model.send(.openMain) } label: { Image(systemName: "macwindow") }
                .buttonStyle(IslandButtonStyle(fill: IslandTokens.card, foreground: IslandTokens.textPrimary))
                .help(Strings.text("打开主窗口", model.locale))
            windowButtons
        }
        .labelStyle(CompactLabelStyle(iconOnly: model.compactControls))
    }

    /// D8 pin (keeps the island opened and on top; un-pin closes it) and the island menu (#6 / D7).
    private var windowButtons: some View {
        HStack(spacing: 4) {
            Button { model.togglePin() } label: {
                Image(systemName: model.pinned ? "pin.fill" : "pin")
                    .font(.system(size: 11, weight: .semibold))
                    .rotationEffect(.degrees(45))
                    .frame(width: 12)
            }
            .buttonStyle(IslandButtonStyle(
                fill: model.pinned ? IslandTokens.brand.opacity(IslandTokens.brandTintOpacity) : IslandTokens.card,
                foreground: model.pinned ? IslandTokens.onBrandTint : IslandTokens.textSecondary,
                horizontalPadding: 7
            ))
            .help(Strings.text(model.pinned ? "取消固定" : "固定展开", model.locale))
            .accessibilityLabel(Strings.text(model.pinned ? "取消固定" : "固定展开", model.locale))
            .accessibilityAddTraits(model.pinned ? .isSelected : [])
            if model.appMenuAvailable {
                // 第29条: the app menu (the same items as the menu-bar icon), popped by Electron at the pointer.
                Button { model.onShowAppMenu?() } label: {
                    Image(systemName: "gearshape").font(.system(size: 11, weight: .semibold)).frame(width: 12)
                }
                .buttonStyle(IslandButtonStyle(fill: IslandTokens.card, foreground: IslandTokens.textSecondary, horizontalPadding: 7))
                .help(Strings.text("设置", model.locale))
                .accessibilityLabel(Strings.text("设置", model.locale))
            }
            Button { model.onShowMenu?() } label: {
                Image(systemName: "ellipsis").font(.system(size: 11, weight: .semibold)).frame(width: 12)
            }
            .buttonStyle(IslandButtonStyle(fill: IslandTokens.card, foreground: IslandTokens.textSecondary, horizontalPadding: 7))
            .help(Strings.text("更多", model.locale))
            .accessibilityLabel(Strings.text("更多", model.locale))
        }
    }

    private var cards: some View {
        Group {
            if model.snapshot.rows.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "captions.bubble")
                        .font(.system(size: 20))
                        .foregroundColor(IslandTokens.textTertiary)
                    Text(status == .recording ? CaptionPresentation.listening(model.locale) : CaptionPresentation.emptyHint(model.locale))
                        .font(.system(size: 12))
                        .foregroundColor(IslandTokens.textTertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // #4 hardening: a plain VStack (≤ CaptionSnapshot.maxRows cards), no insertion
                // transition and no animated scrollTo; it only follows the newest row's text.
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(model.snapshot.rows) { row in
                                CaptionCard(
                                    row: row, display: model.display, fontScale: model.fontScale, locale: model.locale,
                                    equalTranslationSize: model.equalTranslationSize,
                                    textColor: model.textColor,
                                    highlighted: model.highlighted.contains(row.id),
                                    onStar: { model.toggleHighlight(row.id) }
                                )
                                .id(row.id)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onAppear {
                        if let last = model.snapshot.rows.last?.id { proxy.scrollTo(last, anchor: .bottom) }
                    }
                    .onChange(of: IslandCardsScroll.key(model.snapshot.rows)) { _ in
                        guard let last = model.snapshot.rows.last?.id else { return }
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        withTransaction(tx) { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

private struct CaptionCard: View {
    let row: CaptionRow
    let display: IslandDisplay
    let fontScale: CGFloat
    let locale: UILocale
    let equalTranslationSize: Bool
    let textColor: SubtitleTextColor
    let highlighted: Bool
    let onStar: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let origin = row.origin {
                    Badge(text: origin.label(locale), icon: origin == .system ? "desktopcomputer" : "mic.fill",
                          foreground: IslandTokens.textSecondary, fill: IslandTokens.surface)
                }
                // D13: no 「AI 合成声音」 tag on the desktop island (legal approved 2026-11-17).
                Spacer()
                Button(action: onStar) {
                    Image(systemName: highlighted ? "star.fill" : "star")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 16, height: 16)
                        .foregroundColor(highlighted ? IslandTokens.highlight : IslandTokens.textTertiary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(Strings.text(highlighted ? "取消重点关注" : "重点关注", locale))
            }
            ForEach(Array(CaptionPresentation.cardLines(row, display: display, locale: locale).enumerated()), id: \.offset) { _, line in
                let appearance = line.role == .pending ? nil : CaptionTextAppearance(textColor)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    // 多语言字幕: each language's line starts with its tag.
                    if let label = line.label {
                        LanguageTag(text: label, fontScale: fontScale)
                    }
                    Text(line.text)
                        .font(font(for: line))
                        .foregroundColor(appearance.map { Color(nsColor: $0.fill) } ?? color(for: line))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .captionContrastShadow(appearance)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(highlighted ? IslandTokens.highlight.opacity(0.16) : IslandTokens.card)
        )
        .overlay {
            if highlighted {
                RoundedRectangle(cornerRadius: 12).stroke(IslandTokens.highlight.opacity(0.45), lineWidth: 1)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: highlighted)
    }

    private func font(for line: CaptionLine) -> Font {
        if line.role == .secondary { return .system(size: 12 * fontScale) }
        let size = CaptionPresentation.translationFontSize(expanded: true, extra: line.extra,
                                                            pending: line.role == .pending, equal: equalTranslationSize)
        return line.role == .pending ? .system(size: size * fontScale).italic() : .system(size: size * fontScale, weight: .medium)
    }

    private func color(for line: CaptionLine) -> Color {
        switch line.role {
        case .primary: return IslandTokens.textPrimary.opacity(line.done ? 1 : 0.85)
        case .secondary: return IslandTokens.textSecondary
        case .pending: return IslandTokens.textTertiary
        }
    }
}

struct Badge: View {
    let text: String
    let icon: String
    let foreground: Color
    let fill: Color

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 9, weight: .semibold))
            Text(text).font(.system(size: 10, weight: .medium))
        }
        .foregroundColor(foreground)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(Capsule().fill(fill))
    }
}

/// 原文 / 译文 / 双语 segmented capsule.
private struct DisplayPicker: View {
    let selection: IslandDisplay
    let locale: UILocale
    let onSelect: (IslandDisplay) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(IslandDisplay.allCases, id: \.self) { display in
                let selected = display == selection
                Button { if !selected { onSelect(display) } } label: {
                    Text(CaptionPresentation.displayLabel(display, locale: locale))
                        .font(.system(size: 11, weight: selected ? .semibold : .regular))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundColor(selected ? .black : IslandTokens.textSecondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(selected ? IslandTokens.brand : Color.clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Capsule().fill(IslandTokens.card))
    }
}

private struct IslandButtonStyle: ButtonStyle {
    let fill: Color
    let foreground: Color
    var horizontalPadding: CGFloat = 10
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(foreground)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, 5)
            .background(Capsule().fill(fill))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
            .contentShape(Capsule())
    }
}

private struct CompactLabelStyle: LabelStyle {
    /// 第19条 窄: the opened control row shows icons only (the title stays for VoiceOver; tooltips explain).
    var iconOnly = false

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 10, weight: .semibold))
            if !iconOnly { configuration.title.lineLimit(1) }
        }
        .fixedSize()
    }
}

/// #4: the opened card list follows the newest row (its id and text length) without animation.
enum IslandCardsScroll {
    static func key(_ rows: [CaptionRow]) -> String {
        guard let last = rows.last else { return "" }
        return "\(last.id)|\(last.source.count)|\(last.translation.count)"
    }
}
