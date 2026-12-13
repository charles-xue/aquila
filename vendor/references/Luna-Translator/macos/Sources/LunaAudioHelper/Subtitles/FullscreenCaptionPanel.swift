import AppKit
import LunaAudioCore
import SwiftUI

@MainActor
final class FullscreenCaptionPanel: NSPanel {
    private let model = FullscreenCaptionModel()
    var onExit: (() -> Void)?

    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .screenSaver
        becomesKeyOnlyIfNeeded = true
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        acceptsMouseMovedEvents = true
        isExcludedFromWindowsMenu = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = FullscreenCaptionHost(rootView: FullscreenCaptionView(model: model, onExit: { [weak self] in self?.onExit?() }))
        setFrame(frame, display: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53 {
            onExit?()
            return
        }
        // Clicking the presentation makes Escape work here without activating the helper app.
        if event.type == .leftMouseDown, !isKeyWindow { makeKey() }
        super.sendEvent(event)
    }

    func update(_ snapshot: CaptionSnapshot, locale: UILocale, screenFrame: CGRect, equalTranslationSize: Bool,
                textColor: SubtitleTextColor) {
        let layout = FullscreenCaptionLayout(screenFrame: screenFrame)
        if frame != screenFrame { setFrame(screenFrame, display: true) }
        let content = FullscreenCaptionModel.Content(rows: FullscreenCaptionLayout.recent(snapshot),
                                                     display: snapshot.display, layout: layout, locale: locale,
                                                     equalTranslationSize: equalTranslationSize, textColor: textColor)
        if model.content != content { model.content = content }
        if !isVisible { orderFrontRegardless() }
    }
}

private final class FullscreenCaptionHost: NSHostingView<FullscreenCaptionView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
private final class FullscreenCaptionModel: ObservableObject {
    struct Content: Equatable {
        var rows: [CaptionRow] = []
        var display: IslandDisplay = .bilingual
        var layout = FullscreenCaptionLayout(screenFrame: .zero)
        var locale: UILocale = .zhHans
        var equalTranslationSize = false
        var textColor: SubtitleTextColor = .automatic
    }
    @Published var content = Content()
}

private struct FullscreenCaptionView: View {
    @ObservedObject var model: FullscreenCaptionModel
    var onExit: () -> Void
    @State private var hovering = false

    var body: some View {
        let content = model.content
        ZStack(alignment: .topTrailing) {
            Color.black
            ViewThatFits(in: .vertical) {
                captionRows(content.rows[...], content: content)
                captionRows(content.rows.suffix(2), content: content)
                captionRows(content.rows.suffix(1), content: content)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if hovering {
                Button(Strings.text("退出全屏字幕", content.locale), action: onExit)
                    .controlSize(.large)
                    .padding(24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .environment(\.colorScheme, .dark)
    }

    private func captionRows(_ rows: ArraySlice<CaptionRow>, content: FullscreenCaptionModel.Content) -> some View {
        let size = content.layout.fontSize
        let extraSize = content.equalTranslationSize ? size : size * SubtitleMetrics.extraFontRatio
        let width = content.layout.textWidth
        return VStack(spacing: size * 0.24) {
            ForEach(rows) { row in
                VStack(spacing: size * 0.08) {
                    if content.display != .translation, !row.source.isEmpty {
                        let sourceOnly = content.display == .source
                        caption(row.source, size: sourceOnly ? size : size * 0.58, width: width,
                                color: sourceOnly ? .white : NSColor(white: 0.78, alpha: 1), maxLines: sourceOnly ? 2 : 1,
                                textColor: content.textColor)
                    }
                    if content.display != .source, !row.translation.isEmpty {
                        caption(row.translation, size: size, width: width, color: .white, maxLines: 2, textColor: content.textColor)
                    }
                    ForEach(Array(FullscreenCaptionLayout.extraLines(for: row, display: content.display).enumerated()), id: \.offset) { _, text in
                        caption(text, size: extraSize, width: width, color: .white, maxLines: 1, textColor: content.textColor)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func caption(_ text: String, size: CGFloat, width: CGFloat, color: NSColor, maxLines: Int,
                         textColor: SubtitleTextColor) -> some View {
        let outlineWidth = textColor == .automatic ? 0 : size * 0.09
        return OutlinedText(text: text, font: .systemFont(ofSize: size, weight: .medium), fillColor: color, strokeWidth: outlineWidth,
                     lineHeight: FullscreenCaptionLayout.lineHeight(for: size), maxWidth: max(1, width),
                     maxLines: maxLines, alignment: .center, textColor: textColor).laidOut
    }
}
