import AppKit
import LunaAudioCore
@testable import LunaAudioHelper
import XCTest

@MainActor
final class SubtitlePreviewTests: XCTestCase {
    func testSelectedExtraLanguagesChangeTheMeasuredSampleBeforeCaptionsArrive() throws {
        let config = try XCTUnwrap(IslandConfig(json: [
            "visible": false, "previewHold": true, "subtitlePreviewExtraCount": 2,
        ]))
        let model = SubtitleViewModel()
        model.visibleContent = .preview
        func previewHeight() -> CGFloat {
            SubtitleTextMeasurer.blockSize(content: .preview, lines: nil, metrics: model.metrics,
                                            textWidth: model.textWidth, fixedBackdrop: model.fixedBackdrop).height
        }
        let primaryAndSource = previewHeight()
        model.previewExtraCount = config.subtitlePreviewExtraCount
        XCTAssertTrue(model.snapshot.rows.isEmpty)
        XCTAssertEqual(model.metrics.extraLines, 2)
        let withExtras = previewHeight()
        XCTAssertGreaterThan(withExtras, primaryAndSource)
        model.extraScale = 1.6
        XCTAssertGreaterThan(previewHeight(), withExtras)
        model.visibleContent = .text
        XCTAssertEqual(model.metrics.extraLines, 0)
    }

    func testWrappedExtrasAreMeasuredIndependentlyForTheHitRect() {
        let long = String(repeating: "An additional translation wraps in this subtitle column. ", count: 4)
        let metrics = SubtitleMetrics(fontScale: 1, extraLines: 2, secondTranslationMaxLines: 2, thirdTranslationMaxLines: 1)
        let initial = SubtitleLines(rowId: "1", secondary: nil, primary: "Primary", primaryIsTranslation: true,
                                    extras: ["Second", "Third"])
        func height(extras: [String], fixedBackdrop: Bool = false) -> CGFloat {
            var lines = initial
            lines.extras = extras
            return SubtitleTextMeasurer.blockSize(content: .text, lines: lines, metrics: metrics,
                                                  textWidth: 280, fixedBackdrop: fixedBackdrop).height
        }

        let baseline = height(extras: initial.extras)
        XCTAssertEqual(height(extras: [long, "Third"]), baseline + metrics.extraLineHeight)
        XCTAssertEqual(height(extras: ["Second", long]), baseline)
        XCTAssertEqual(height(extras: ["Second", ""], fixedBackdrop: true), metrics.textBlockMaxHeight)
    }
}

/// Bottom subtitles: fan-out, panel flags, hover / lock / echo / fade / placement.
/// Pointer, screens and clock are always injected (never the real cursor).
@MainActor
final class SubtitleHostTests: XCTestCase {
    private let screenA = SubtitleScreen(id: 101, frame: CGRect(x: 0, y: 0, width: 2560, height: 1080),
                                         visibleFrame: CGRect(x: 0, y: 70, width: 2560, height: 985))
    private let screenB = SubtitleScreen(id: 202, frame: CGRect(x: 2560, y: 0, width: 1920, height: 1080),
                                         visibleFrame: CGRect(x: 2560, y: 0, width: 1920, height: 1055))
    private var clock = Date(timeIntervalSince1970: 1_000_000)
    private var pointer = CGPoint(x: -10_000, y: -10_000)
    private var actions: [IslandAction] = []
    private var coordinators: [CaptionSurfaceCoordinator] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "no display")
    }

    override func tearDown() async throws {
        for coordinator in coordinators {
            coordinator.apply(IslandConfig(visible: false))
        }
        coordinators.removeAll()
    }

    private func drain(_ seconds: TimeInterval = 0.05) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func makeCoordinator(screens: [SubtitleScreen]? = nil, main: UInt32? = 101) -> CaptionSurfaceCoordinator {
        let coordinator = CaptionSurfaceCoordinator()
        let screens = screens ?? [screenA]
        coordinator.now = { [unowned self] in clock }
        coordinator.onAction = { [unowned self] in actions.append($0) }
        coordinator.configureSubtitles = { [unowned self] controller in
            controller.screensProvider = { screens }
            controller.mainDisplayIdProvider = { main }
            controller.mouseLocation = { [unowned self] in pointer }
            controller.model.now = { [unowned self] in clock }
            controller.revealDelay = 0
            controller.hideDelay = 0
            controller.fadeInDuration = 0
        }
        coordinators.append(coordinator)
        return coordinator
    }

    private func recording(_ rows: [CaptionRow]? = nil, status: IslandStatus = .recording, elapsed: Int = 1000) -> CaptionSnapshot {
        CaptionSnapshot(sessionId: "s", status: status, elapsedMs: elapsed, display: .bilingual, ttsEnabled: false, rows: rows ?? [
            CaptionRow(id: "1", source: "Hello everyone", translation: "大家好", sourceDone: true, translationDone: true),
        ])
    }

    private func center(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

    // 1
    func testFanOutFollowsSurface() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true))
        XCTAssertTrue(coordinator.island.isVisible)
        XCTAssertNil(coordinator.subtitles, "island-only never creates the subtitles")

        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertFalse(coordinator.island.isVisible)
        XCTAssertTrue(subtitles.isArmed)

        coordinator.apply(IslandConfig(visible: true, surface: .both))
        XCTAssertTrue(coordinator.island.isVisible)
        XCTAssertTrue(subtitles.isArmed)

        coordinator.apply(IslandConfig(visible: false))
        XCTAssertFalse(coordinator.island.isVisible)
        XCTAssertFalse(subtitles.isArmed)
        XCTAssertEqual(coordinator.surface, .both, "a config without surface keeps it")

        coordinator.apply(IslandConfig(visible: true))
        XCTAssertTrue(coordinator.island.isVisible)
        XCTAssertTrue(subtitles.isArmed)
    }

    // 2
    func testPanelFlags() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        let panel = subtitles.panelForTests
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(panel.styleMask.contains(.borderless))
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertEqual(panel.level, .statusBar)
        XCTAssertTrue(panel.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]))
        XCTAssertFalse(panel.hasShadow)
        XCTAssertFalse(panel.isOpaque)
        XCTAssertEqual(panel.backgroundColor, .clear)
        XCTAssertTrue(panel.isExcludedFromWindowsMenu)
        XCTAssertTrue(subtitles.panelIgnoresMouse)
        XCTAssertFalse(panel.isKeyWindow)
    }

    // 3
    func testRepeatedConfigsDoNotRefade() throws {
        let coordinator = makeCoordinator()
        let config = IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(backdrop: false, fontScale: 1))
        coordinator.apply(config)
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        subtitles.fadeInDuration = 0.05
        drain(0.1)
        XCTAssertEqual(subtitles.panelAlpha, 1)
        let frame = subtitles.panelFrame
        coordinator.apply(config)
        XCTAssertEqual(subtitles.panelAlpha, 1)
        XCTAssertEqual(subtitles.panelFrame, frame)
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(fontScale: 1.4)))
        XCTAssertEqual(subtitles.panelAlpha, 1, "a settings change never re-fades the panel")
        XCTAssertNotEqual(subtitles.panelFrame, frame)
        XCTAssertEqual(subtitles.model.fontScale, 1.4)
    }

    // 4
    func testHoverRevealsBarAndOnlyTheBarTakesTheMouse() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        coordinator.update(recording())
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertEqual(subtitles.model.visibleContent, .text)
        XCTAssertTrue(subtitles.model.contentShowing)
        XCTAssertFalse(subtitles.contentRect.isNull)

        pointer = center(subtitles.contentRect)
        subtitles.handleMouse(type: .mouseMoved)
        drain()
        XCTAssertTrue(subtitles.model.barVisible)
        XCTAssertFalse(subtitles.barRect.isNull)
        subtitles.handleMouse(type: .mouseMoved)
        XCTAssertTrue(subtitles.panelIgnoresMouse, "clicks on the text fall through")
        pointer = center(subtitles.barRect)
        subtitles.handleMouse(type: .mouseMoved)
        XCTAssertFalse(subtitles.panelIgnoresMouse, "the bar takes the mouse")

        // Race: the hide check re-reads the pointer when it fires.
        pointer = CGPoint(x: 10, y: 1000)
        subtitles.handleMouse(type: .mouseMoved)
        pointer = center(subtitles.barRect)
        drain()
        XCTAssertTrue(subtitles.model.barVisible, "pointer came back before the hide fired")

        pointer = CGPoint(x: 10, y: 1000)
        subtitles.handleMouse(type: .mouseMoved)
        drain()
        XCTAssertFalse(subtitles.model.barVisible)
        XCTAssertTrue(subtitles.panelIgnoresMouse)
    }

    // 5
    func testLock() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(locked: true)))
        coordinator.update(recording())
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        pointer = center(subtitles.contentRect)
        subtitles.handleMouse(type: .mouseMoved)
        drain()
        XCTAssertFalse(subtitles.model.barVisible, "locked: the bar never shows")
        XCTAssertTrue(subtitles.panelIgnoresMouse)

        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(locked: false)))
        subtitles.handleMouse(type: .mouseMoved)
        drain()
        XCTAssertTrue(subtitles.model.barVisible)
        actions.removeAll()
        subtitles.model.lock()
        XCTAssertEqual(actions, [.subtitlesLockChanged(true)])
        XCTAssertFalse(subtitles.model.barVisible)
        XCTAssertEqual(subtitles.model.visibleContent, .toast)
        XCTAssertTrue(subtitles.panelIgnoresMouse)
        pointer = center(subtitles.contentRect)
        subtitles.handleMouse(type: .mouseMoved)
        drain()
        XCTAssertFalse(subtitles.model.barVisible)
        // The in-flight config from before the lock (locked:false) is stale.
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(locked: false)))
        XCTAssertTrue(subtitles.model.locked)
        clock += 3
        subtitles.refreshContent()
        XCTAssertEqual(subtitles.model.visibleContent, .text, "the toast ends after 2.5 s")
        // Unlock from the tray / settings after the guard window.
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(locked: false)))
        XCTAssertFalse(subtitles.model.locked)
    }

    // 6
    func testCloseAndSurfaceEcho() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .both))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        actions.removeAll()
        // ✕ with 两者: the island stays (surface → island).
        subtitles.model.close()
        XCTAssertEqual(actions, [.subtitlesClose])
        XCTAssertEqual(coordinator.surface, .island)
        XCTAssertFalse(coordinator.captionsOff)
        XCTAssertTrue(coordinator.island.isVisible)
        XCTAssertFalse(subtitles.isArmed)
        XCTAssertFalse(subtitles.isShown)

        coordinator.apply(IslandConfig(visible: true, surface: .both))
        XCTAssertEqual(coordinator.surface, .island, "in-flight pre-close value is ignored")
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        XCTAssertEqual(coordinator.surface, .subtitles, "any other value applies at once")
        XCTAssertFalse(coordinator.island.isVisible)
        XCTAssertTrue(subtitles.isArmed)

        // 第10条: ✕ with 底部 only turns the captions off; the island never comes back.
        subtitles.model.close()
        XCTAssertEqual(coordinator.surface, .subtitles, "the position stays")
        XCTAssertTrue(coordinator.captionsOff)
        XCTAssertFalse(coordinator.island.isVisible)
        XCTAssertFalse(subtitles.isArmed)
        XCTAssertFalse(subtitles.isShown)
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        XCTAssertTrue(coordinator.captionsOff, "an in-flight config from before ✕ (no captionsOff = on) is stale")
        XCTAssertFalse(coordinator.island.isVisible)
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, captionsOff: true))
        XCTAssertTrue(coordinator.captionsOff, "Electron's echo confirms it")
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, captionsOff: false))
        XCTAssertFalse(coordinator.captionsOff, "after the echo, turning captions back on applies at once")
        XCTAssertTrue(subtitles.isArmed)
        XCTAssertFalse(coordinator.island.isVisible)
    }

    // 7
    func testFontAndBackdrop() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(fontScale: 1.2)))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        actions.removeAll()
        for _ in 0 ..< 5 { subtitles.model.stepFont(1) }
        XCTAssertEqual(subtitles.model.fontScale, 1.6, accuracy: 1e-9)
        XCTAssertEqual(actions.count, 4, "one event per real change, none once clamped")
        XCTAssertEqual(actions.last, .subtitlesFontScaleChanged(1.6))

        actions.removeAll()
        subtitles.model.toggleBackdrop()
        XCTAssertEqual(actions, [.subtitlesBackdropChanged(true)])
        XCTAssertTrue(subtitles.model.backdrop)
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(backdrop: false)))
        XCTAssertTrue(subtitles.model.backdrop, "pre-change backdrop is stale")

        // Fresh guard: 1.2 → 1.3 locally, then the in-flight 1.2 is ignored and 1.5 applies.
        clock += 2
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(fontScale: 1.2)))
        XCTAssertEqual(subtitles.model.fontScale, 1.2, accuracy: 1e-9)
        subtitles.model.stepFont(1)
        XCTAssertEqual(subtitles.model.fontScale, 1.3, accuracy: 1e-9)
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(fontScale: 1.2)))
        XCTAssertEqual(subtitles.model.fontScale, 1.3, accuracy: 1e-9)
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(fontScale: 1.5)))
        XCTAssertEqual(subtitles.model.fontScale, 1.5, accuracy: 1e-9)
    }

    func testStyleAlignmentCycleEchoAndMerge() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(
            alignment: .left, maxLines: 3, width: .wide, backdropOpacity: 0.7)))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertEqual(subtitles.model.alignment, .left)
        XCTAssertEqual(subtitles.model.maxLines, 3)
        XCTAssertEqual(subtitles.model.width, .wide)
        XCTAssertEqual(subtitles.model.backdropOpacity, 0.7)
        XCTAssertEqual(subtitles.model.metrics.maxLines, 3)
        // Screen-size adaptation: the 2560x1080 fixture gets a 33 pt base and the wide column is capped at 44 em.
        XCTAssertEqual(subtitles.model.metrics.primaryBase, 33)
        XCTAssertEqual(subtitles.panelFrame.height, SubtitleMetrics(fontScale: 1, maxLines: 3, primaryBase: 33).windowHeight, accuracy: 1)
        XCTAssertEqual(subtitles.model.textWidth, SubtitleLayout.effectiveTextWidth(
            anchor: SubtitleLayout.defaultAnchor(screen: screenA), screen: screenA, fraction: 0.8,
            primaryFontSize: subtitles.model.metrics.primaryFontSize), accuracy: 0.5)
        XCTAssertEqual(subtitles.model.textWidth, 1452, accuracy: 0.5)

        // Text is laid out against the left edge of the column.
        coordinator.update(recording())
        let anchor = SubtitleLayout.anchor(fromWindowFrame: subtitles.panelFrame)
        XCTAssertEqual(subtitles.contentRect.minX, anchor.x - subtitles.model.textWidth / 2 - SubtitleMetrics.platePadH, accuracy: 0.5)

        // A later config without style fields keeps them (the coordinator merges).
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(backdrop: true)))
        XCTAssertEqual(subtitles.model.alignment, .left)
        XCTAssertEqual(subtitles.model.maxLines, 3)

        // Hover-bar cycle: 左 → 中 → 右, one action each.
        actions.removeAll()
        subtitles.model.cycleAlignment()
        XCTAssertEqual(subtitles.model.alignment, .center)
        XCTAssertEqual(subtitles.contentRect.midX, anchor.x, accuracy: 0.5)
        subtitles.model.cycleAlignment()
        XCTAssertEqual(subtitles.model.alignment, .right)
        XCTAssertEqual(subtitles.contentRect.maxX, anchor.x + subtitles.model.textWidth / 2 + SubtitleMetrics.platePadH, accuracy: 0.5)
        XCTAssertEqual(actions, [.subtitlesAlignmentChanged(.center), .subtitlesAlignmentChanged(.right)])

        // In-flight configs carrying a pre-change value are stale for 1.5 s; a new value applies.
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(alignment: .left)))
        XCTAssertEqual(subtitles.model.alignment, .right, "pre-change alignment is stale")
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(alignment: .right)))
        XCTAssertEqual(subtitles.model.alignment, .right)
        clock += 2
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(alignment: .left)))
        XCTAssertEqual(subtitles.model.alignment, .left, "after the window a config wins again")
    }

    func testPreviewShowsTheStyledSample() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: false, surface: .subtitles, subtitles: SubtitleConfig(alignment: .right, preview: true)))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertEqual(subtitles.model.visibleContent, .preview)
        let expected = SubtitleTextMeasurer.blockSize(content: .text, lines: SubtitleContent.previewSample,
                                                      metrics: subtitles.model.metrics, textWidth: subtitles.model.textWidth)
        XCTAssertEqual(subtitles.contentRect.size, expected, "the preview is the sample text block, measured like captions")
        let anchor = SubtitleLayout.anchor(fromWindowFrame: subtitles.panelFrame)
        XCTAssertEqual(subtitles.contentRect.maxX, anchor.x + subtitles.model.textWidth / 2 + SubtitleMetrics.platePadH, accuracy: 0.5)
    }

    func testPreviewSampleFollowsTheDisplayMode() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: false, display: .source, surface: .subtitles, previewHold: true))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertEqual(subtitles.model.visibleContent, .preview)
        XCTAssertEqual(subtitles.model.display, .source)
        let single = SubtitleTextMeasurer.blockSize(content: .text, lines: SubtitleContent.previewSample(.zhHans, display: .source),
                                                    metrics: subtitles.model.metrics, textWidth: subtitles.model.textWidth, display: .source)
        XCTAssertEqual(subtitles.contentRect.size, single, "第20条: 原文 → the source sample alone")
        coordinator.apply(IslandConfig(visible: false, display: .bilingual, surface: .subtitles, previewHold: true))
        let pair = SubtitleTextMeasurer.blockSize(content: .text, lines: SubtitleContent.previewSample,
                                                  metrics: subtitles.model.metrics, textWidth: subtitles.model.textWidth)
        XCTAssertEqual(subtitles.contentRect.size, pair)
        XCTAssertGreaterThan(pair.height, single.height)
    }

    func testPreviewShowsSelectedExtraLanguagesWithoutCaptionRows() throws {
        let coordinator = makeCoordinator()
        let config = try XCTUnwrap(IslandConfig(json: [
            "visible": false, "surface": "subtitles", "previewHold": true, "subtitlePreviewExtraCount": 2,
            "subtitles": ["backdrop": true, "backdropSizing": "content"],
        ]))
        coordinator.apply(config)
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertTrue(subtitles.model.snapshot.rows.isEmpty)
        XCTAssertEqual(subtitles.model.visibleContent, .preview)
        XCTAssertEqual(subtitles.model.metrics.extraLines, 2)
        let normalHeight = subtitles.contentRect.height

        var adjusted = config
        adjusted.subtitles = SubtitleConfig(extraScale: 1.6)
        coordinator.apply(adjusted)
        XCTAssertEqual(subtitles.model.metrics.extraLines, 2)
        XCTAssertGreaterThan(subtitles.contentRect.height, normalHeight)

        adjusted.subtitlePreviewExtraCount = 1
        coordinator.apply(adjusted)
        XCTAssertEqual(subtitles.model.metrics.extraLines, 1)
        adjusted.subtitlePreviewExtraCount = 0
        coordinator.apply(adjusted)
        XCTAssertEqual(subtitles.model.metrics.extraLines, 0)
        XCTAssertLessThan(subtitles.contentRect.height, normalHeight)

        coordinator.apply(config)
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, previewHold: false))
        coordinator.update(recording())
        XCTAssertEqual(subtitles.model.visibleContent, .text)
        XCTAssertEqual(subtitles.model.metrics.extraLines, 0)
    }

    func testExtraLineConfigurationPersistsAcrossPartialCommands() throws {
        let coordinator = makeCoordinator()
        let initial = try XCTUnwrap(IslandConfig(json: [
            "visible": false, "surface": "subtitles", "previewHold": true, "subtitlePreviewExtraCount": 2,
            "subtitles": ["backdrop": true, "backdropSizing": "fixed", "secondTranslationMaxLines": 2],
        ]))
        coordinator.apply(initial)
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        let firstHeight = subtitles.contentRect.height
        XCTAssertEqual(subtitles.model.metrics.secondTranslationMaxLines, 2)
        XCTAssertEqual(subtitles.model.metrics.thirdTranslationMaxLines, 1)

        let update = try XCTUnwrap(IslandConfig(json: ["visible": false, "subtitles": ["thirdTranslationMaxLines": 2]]))
        coordinator.apply(update)
        XCTAssertEqual(subtitles.model.metrics.secondTranslationMaxLines, 2)
        XCTAssertEqual(subtitles.model.metrics.thirdTranslationMaxLines, 2)
        XCTAssertEqual(subtitles.contentRect.height, firstHeight + subtitles.model.metrics.extraLineHeight)

        let reset = try XCTUnwrap(IslandConfig(json: ["visible": false, "subtitles": ["secondTranslationMaxLines": 1]]))
        coordinator.apply(reset)
        XCTAssertEqual(subtitles.model.metrics.secondTranslationMaxLines, 1)
        XCTAssertEqual(subtitles.model.metrics.thirdTranslationMaxLines, 2)
    }

    func testSubtitleTextColorPersistsAcrossPartialCommandsAndResetsOnBothSurfaces() throws {
        let coordinator = makeCoordinator()
        let initial = try XCTUnwrap(IslandConfig(json: [
            "visible": false, "surface": "both", "previewHold": true,
            "subtitles": ["textColor": "#000000"],
        ]))
        coordinator.apply(initial)
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        let originalFrame = subtitles.contentRect
        let black = SubtitleTextColor.rgb(red: 0, green: 0, blue: 0)
        XCTAssertEqual(subtitles.model.textColor, black)
        XCTAssertEqual(coordinator.island.model.textColor, black)

        let partial = try XCTUnwrap(IslandConfig(json: ["visible": false, "subtitles": ["textColor": "#bad"]]))
        coordinator.apply(partial)
        coordinator.apply(IslandConfig(visible: false, subtitles: SubtitleConfig()))
        XCTAssertEqual(subtitles.model.textColor, black)
        XCTAssertEqual(coordinator.island.model.textColor, black)

        let reset = try XCTUnwrap(IslandConfig(json: ["visible": false, "subtitles": ["textColor": "auto"]]))
        coordinator.apply(reset)
        XCTAssertEqual(subtitles.model.textColor, .automatic)
        XCTAssertEqual(coordinator.island.model.textColor, .automatic)
        XCTAssertEqual(subtitles.contentRect, originalFrame)
    }

    func testSourceOnlyWidthAndEdgeClampsUseTheSourceFont() throws {
        let screen = SubtitleScreen(id: 101, frame: CGRect(x: 0, y: 0, width: 1280, height: 720),
                                    visibleFrame: CGRect(x: 0, y: 0, width: 1280, height: 700))
        let coordinator = makeCoordinator(screens: [screen])
        coordinator.apply(IslandConfig(visible: true, display: .source, surface: .subtitles))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertEqual(subtitles.model.textWidth, 768, accuracy: 0.5)

        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(primaryScale: 0.6)))
        XCTAssertEqual(subtitles.model.metrics.sourceOnlyFontSize, 30)
        XCTAssertEqual(subtitles.model.textWidth, 768, accuracy: 0.5)
        clock += 2
        var snapshot = recording()
        snapshot.display = .translation
        coordinator.update(snapshot)
        XCTAssertEqual(subtitles.model.textWidth, 576, accuracy: 0.5)
        subtitles.model.pickDisplay(.source)
        XCTAssertEqual(subtitles.model.textWidth, 768, accuracy: 0.5)
        subtitles.model.pickDisplay(.translation)
        XCTAssertEqual(subtitles.model.textWidth, 576, accuracy: 0.5)
        subtitles.model.pickDisplay(.source)
        XCTAssertEqual(subtitles.model.textWidth, 768, accuracy: 0.5)

        for edge in [0.0, 1.0] {
            var placement = SubtitlePlacement()
            placement.record(displayId: screen.id, SubtitlePosition(x: edge, y: 0.1))
            coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(placement: placement)))
            XCTAssertEqual(subtitles.model.textWidth, 768, accuracy: 0.5)
            if edge == 0 {
                XCTAssertEqual(subtitles.panelFrame.minX, screen.visibleFrame.minX, accuracy: 0.5)
            } else {
                XCTAssertEqual(subtitles.panelFrame.maxX, screen.visibleFrame.maxX, accuracy: 0.5)
            }
        }
    }

    func testMaxLinesFitsTheTailInThatManyLines() throws {
        let long = String(repeating: "这是一段很长的同声传译字幕，用来测试换行。", count: 8)
        let lines = SubtitleLines(rowId: "1", secondary: nil, primary: long, primaryIsTranslation: true)
        var heights: [CGFloat] = []
        for maxLines in 1 ... 3 {
            let metrics = SubtitleMetrics(fontScale: 1, maxLines: maxLines)
            let size = SubtitleTextMeasurer.blockSize(content: .text, lines: lines, metrics: metrics, textWidth: 600)
            heights.append(size.height - 2 * SubtitleMetrics.platePadV)
        }
        XCTAssertEqual(heights, [39, 78, 117])
    }

    // 8
    func testPausedFadeAndPreview() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        // Paused with nothing to keep: the 已暂停 pill, which never fades.
        coordinator.update(recording([], status: .paused))
        XCTAssertEqual(subtitles.model.visibleContent, .paused)
        XCTAssertTrue(subtitles.model.contentShowing)
        clock += 30
        subtitles.refreshContent()
        XCTAssertTrue(subtitles.model.contentShowing, "the paused pill never fades")
        // 第9条: paused with a caption: the text stays (never fades) with the small 已暂停 marker.
        coordinator.update(recording(status: .paused))
        XCTAssertEqual(subtitles.model.visibleContent, .text)
        XCTAssertTrue(subtitles.model.pausedBadge)
        clock += 30
        subtitles.refreshContent()
        XCTAssertTrue(subtitles.model.contentShowing, "paused text never fades")

        coordinator.update(recording(status: .finished))
        XCTAssertFalse(subtitles.model.contentShowing)
        XCTAssertEqual(subtitles.model.visibleContent, .none)

        coordinator.update(recording(elapsed: 1000))
        XCTAssertTrue(subtitles.model.contentShowing)
        clock += 3
        coordinator.update(recording(elapsed: 4000)) // elapsed-only
        clock += 2.5
        subtitles.refreshContent()
        XCTAssertFalse(subtitles.model.contentShowing, "elapsed-only snapshots do not reset the fade")
        XCTAssertEqual(subtitles.model.visibleContent, .text)

        // Preview while nothing is visible.
        coordinator.apply(IslandConfig(visible: false))
        XCTAssertFalse(subtitles.isShown)
        coordinator.apply(IslandConfig(visible: false, subtitles: SubtitleConfig(preview: true)))
        XCTAssertTrue(subtitles.isShown)
        XCTAssertEqual(subtitles.model.visibleContent, .preview)
        XCTAssertTrue(subtitles.model.contentShowing)
        clock += 5.1
        subtitles.refreshContent()
        XCTAssertFalse(subtitles.isShown)
        XCTAssertEqual(subtitles.model.visibleContent, .none)
    }

    func testMeetingKeepsCaptionsAndAddsTheMicrophoneButton() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        coordinator.update(recording())
        XCTAssertNil(subtitles.model.meetingMicrophone)
        let soloWidth = subtitles.panelFrame.width

        var meeting = recording(status: .paused)
        meeting.kind = .meeting
        meeting.microphone = .off
        coordinator.update(meeting)
        XCTAssertEqual(subtitles.model.visibleContent, .text, "my closed microphone does not hide the others' captions")
        XCTAssertEqual(subtitles.model.meetingMicrophone, .off)
        XCTAssertEqual(subtitles.panelFrame.width, soloWidth, "a wide text column already holds the wider bar")

        pointer = center(subtitles.contentRect)
        subtitles.handleMouse(type: .mouseMoved)
        drain()
        XCTAssertTrue(subtitles.model.barVisible)
        XCTAssertEqual(subtitles.barRect.width, SubtitleMetrics.barWidth(meeting: true))

        actions.removeAll()
        subtitles.model.toggleMicrophone()
        meeting.microphone = .on
        meeting.status = .recording
        coordinator.update(meeting)
        subtitles.model.toggleMicrophone()
        meeting.microphone = .requested
        coordinator.update(meeting)
        subtitles.model.toggleMicrophone()
        XCTAssertEqual(actions, [.resume, .pause], "开麦 → resume, 关麦 → pause, nothing while the hand is up")

        // Back to a solo session: the bar is the normal width again.
        coordinator.update(recording())
        XCTAssertNil(subtitles.model.meetingMicrophone)
        subtitles.handleMouse(type: .mouseMoved)
        XCTAssertEqual(subtitles.barRect.width, SubtitleMetrics.barMinWidth)
    }

    func testPreviewCreatesSubtitlesAndIsIgnoredForIslandSurface() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: false, surface: .island, subtitles: SubtitleConfig(preview: true)))
        XCTAssertNil(coordinator.subtitles, "no preview while the surface is island")
        coordinator.apply(IslandConfig(visible: false, surface: .subtitles, subtitles: SubtitleConfig(preview: true)))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertTrue(subtitles.isShown)
        XCTAssertEqual(subtitles.model.visibleContent, .preview)
    }

    // 9
    func testDisplayPropagation() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .both))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        actions.removeAll()
        subtitles.model.pickDisplay(.translation)
        XCTAssertEqual(coordinator.island.model.display, .translation)
        XCTAssertEqual(subtitles.model.display, .translation)
        XCTAssertEqual(actions, [.setDisplay(.translation)])

        actions.removeAll()
        coordinator.island.model.send(.setDisplay(.source))
        XCTAssertEqual(subtitles.model.display, .source)
        XCTAssertEqual(actions, [.setDisplay(.source)])

        // Electron's in-flight config still carrying the pre-pick display does not flip it back.
        coordinator.apply(IslandConfig(visible: true, display: .translation))
        XCTAssertEqual(coordinator.island.model.display, .source)
        XCTAssertEqual(subtitles.model.display, .source)
    }

    // 10
    func testPlacementAcrossDisplaysAndReset() throws {
        let coordinator = makeCoordinator(screens: [screenA, screenB], main: 101)
        let position = SubtitlePosition(x: 0.25, y: 0.3)
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(
            preferredDisplayId: 101, placement: SubtitlePlacement(lastDisplayId: 202, positions: [202: position])
        )))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertEqual(subtitles.currentScreen?.id, 202)
        let expected = SubtitleLayout.clampAnchor(SubtitleLayout.anchor(position, in: screenB), metrics: subtitles.model.metrics, in: screenB)
        let actual = SubtitleLayout.anchor(fromWindowFrame: subtitles.panelFrame)
        XCTAssertEqual(actual.x, expected.x, accuracy: 0.5)
        XCTAssertEqual(actual.y, expected.y, accuracy: 0.5)

        actions.removeAll()
        subtitles.resetPosition()
        XCTAssertEqual(actions, [.subtitlesPositionReset(displayId: 202, lastDisplayId: 202)], "stays on B")
        XCTAssertEqual(subtitles.currentScreen?.id, 202)
        let defaultB = SubtitleLayout.defaultAnchor(screen: screenB)
        let afterReset = SubtitleLayout.anchor(fromWindowFrame: subtitles.panelFrame)
        XCTAssertEqual(afterReset.x, defaultB.x, accuracy: 0.5)
        XCTAssertEqual(afterReset.y, defaultB.y, accuracy: 0.5)

        // Reset on the preferred display: follow the main window again.
        clock += 2
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(
            placement: SubtitlePlacement(lastDisplayId: 101, positions: [101: position])
        )))
        XCTAssertEqual(subtitles.currentScreen?.id, 101)
        actions.removeAll()
        subtitles.resetPosition()
        XCTAssertEqual(actions, [.subtitlesPositionReset(displayId: 101, lastDisplayId: nil)])
        XCTAssertEqual(subtitles.model.placement.positions[101], nil)
    }

    // #10 方案 5: 屏幕上方 keeps the first line right under the menu bar and grows downward.
    func testTopPresetHangsTheTextUnderTheMenuBar() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(
            placement: SubtitlePlacement(lastDisplayId: 101, positions: [101: SubtitlePosition(x: 0.5, y: 1)])
        )))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        coordinator.update(recording())
        XCTAssertTrue(subtitles.model.topDocked)
        let frame = subtitles.panelFrame
        XCTAssertEqual(frame.maxY, screenA.visibleFrame.maxY, accuracy: 0.5, "the window top is right under the menu bar")
        let oneLine = subtitles.contentRect
        XCTAssertFalse(oneLine.isNull)
        XCTAssertEqual(oneLine.maxY, SubtitleLayout.topDockedContentTop(windowFrame: frame), accuracy: 0.5)
        XCTAssertLessThan(screenA.visibleFrame.maxY - oneLine.maxY, 60, "the line sits close under the menu bar")
        coordinator.update(recording([
            CaptionRow(id: "1", source: String(repeating: "Hello everyone, welcome to the meeting. ", count: 6),
                       translation: String(repeating: "大家好，欢迎参加今天的会议。", count: 6), sourceDone: true, translationDone: true),
        ], elapsed: 2000))
        let grown = subtitles.contentRect
        XCTAssertEqual(grown.maxY, oneLine.maxY, accuracy: 0.5, "the top stays put")
        XCTAssertLessThan(grown.minY, oneLine.minY, "new lines grow downward")

        // A bottom placement keeps the bottom-anchored layout.
        clock += 2
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(
            placement: SubtitlePlacement(lastDisplayId: 101, positions: [101: SubtitlePosition(x: 0.5, y: 0.1)])
        )))
        XCTAssertFalse(subtitles.model.topDocked)
        XCTAssertEqual(subtitles.contentRect.minY, SubtitleLayout.anchor(fromWindowFrame: subtitles.panelFrame).y, accuracy: 0.5)
    }

    // #10 方案 2: a drop within 24 pt of the vertical centre line snaps onto it.
    func testDropNearTheCentreLineSnapsOntoIt() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        let midX = screenA.visibleFrame.midX
        actions.removeAll()
        subtitles.dragBeganForTests()
        let frame = subtitles.panelFrame
        subtitles.panelForTests.setFrameOrigin(CGPoint(x: frame.minX + 18, y: frame.minY + 200))
        subtitles.finishDrag()
        XCTAssertEqual(SubtitleLayout.anchor(fromWindowFrame: subtitles.panelFrame).x, midX, accuracy: 0.5)
        guard case let .subtitlesMoved(_, x, _)? = actions.last else { return XCTFail("\(actions)") }
        XCTAssertEqual(x, 0.5, accuracy: 1e-6)
        // Farther than 24 pt: no snap.
        subtitles.dragBeganForTests()
        let again = subtitles.panelFrame
        subtitles.panelForTests.setFrameOrigin(CGPoint(x: again.minX + 60, y: again.minY))
        subtitles.finishDrag()
        XCTAssertEqual(SubtitleLayout.anchor(fromWindowFrame: subtitles.panelFrame).x, midX + 60, accuracy: 0.5)
    }

    // 11
    func testZeroMoveDragEmitsNothing() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        let placement = subtitles.model.placement
        actions.removeAll()
        subtitles.dragBeganForTests()
        XCTAssertTrue(subtitles.dragging)
        subtitles.dragReturnedForTests()
        drain(0.4)
        XCTAssertFalse(subtitles.dragging)
        XCTAssertEqual(actions, [])
        XCTAssertEqual(subtitles.model.placement, placement)
    }

    // 12: performDrag(with:) returns with the button still down, so the second
    // press of a quick double-click arrives while "dragging".
    func testQuickDoubleClickResetsWhileFirstPressIsStillDragging() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(
            placement: SubtitlePlacement(lastDisplayId: 101, positions: [101: SubtitlePosition(x: 0.3, y: 0.4)])
        )))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        actions.removeAll()
        subtitles.dragBeganForTests()
        XCTAssertTrue(subtitles.dragging)
        subtitles.resetPosition()
        XCTAssertFalse(subtitles.dragging)
        XCTAssertEqual(actions, [.subtitlesPositionReset(displayId: 101, lastDisplayId: nil)])
        let defaultA = SubtitleLayout.defaultAnchor(screen: screenA)
        let anchor = SubtitleLayout.anchor(fromWindowFrame: subtitles.panelFrame)
        XCTAssertEqual(anchor.x, defaultA.x, accuracy: 0.5)
        XCTAssertEqual(anchor.y, defaultA.y, accuracy: 0.5)
    }

    // 13: page configs switching away and straight back are both applied.
    func testConfigDisplaySwitchAwayAndBack() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, display: .bilingual, surface: .both))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        coordinator.apply(IslandConfig(visible: true, display: .translation))
        XCTAssertEqual(coordinator.island.model.display, .translation)
        XCTAssertEqual(subtitles.model.display, .translation)
        coordinator.apply(IslandConfig(visible: true, display: .bilingual))
        coordinator.update(recording())
        XCTAssertEqual(coordinator.island.model.display, .bilingual)
        XCTAssertEqual(subtitles.model.display, .bilingual)
        // A stale snapshot right after a config change still cannot revert it.
        coordinator.apply(IslandConfig(visible: true, display: .source))
        coordinator.update(recording()) // still says bilingual
        XCTAssertEqual(coordinator.island.model.display, .source)
        XCTAssertEqual(subtitles.model.display, .source)
    }

    // 14: the visible hover bar stays put when captions re-wrap and on A+/A−.
    func testHoverBarDoesNotMoveUnderThePointer() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        let long = String(repeating: "这是一段很长的同声传译字幕，用来测试换行。", count: 8)
        coordinator.update(recording([CaptionRow(id: "1", source: long, translation: long, sourceDone: false, translationDone: false)]))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        pointer = center(subtitles.contentRect)
        subtitles.handleMouse(type: .mouseMoved)
        drain(0.2) // the first layout of a long caption can be slow on a cold run
        XCTAssertTrue(subtitles.model.barVisible)
        let bar = subtitles.barRect
        pointer = center(bar)
        subtitles.handleMouse(type: .mouseMoved)

        coordinator.update(recording([CaptionRow(id: "2", source: "Hi", translation: "你好", sourceDone: false, translationDone: false)]))
        XCTAssertEqual(subtitles.barRect, bar, "a shorter caption does not move the bar")
        XCTAssertEqual(subtitles.barRect.width, SubtitleMetrics.barMinWidth)
        XCTAssertFalse(subtitles.panelIgnoresMouse)

        subtitles.model.stepFont(1)
        XCTAssertEqual(subtitles.barRect, bar, "A+ does not move the bar")
        subtitles.model.stepFont(1)
        XCTAssertEqual(subtitles.barRect, bar)
        XCTAssertEqual(subtitles.model.barTopInset, subtitles.panelFrame.maxY - bar.maxY, accuracy: 0.5)

        // Hidden and shown again: placed fresh above the current text.
        pointer = CGPoint(x: 10, y: 1000)
        subtitles.handleMouse(type: .mouseMoved)
        drain()
        XCTAssertFalse(subtitles.model.barVisible)
        pointer = center(subtitles.contentRect)
        subtitles.handleMouse(type: .mouseMoved)
        drain()
        XCTAssertEqual(subtitles.barRect.minY, subtitles.contentRect.maxY + SubtitleMetrics.barGap, accuracy: 0.5)
    }
}
