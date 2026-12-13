// `island-demo`: shows the island and/or the bottom subtitles with sample
// captions for N seconds, for manual / visual QA. Captions stream in like a live session (partials, then
// done); the island's buttons act on the demo state, and every action is
// recorded in the one-line JSON result.

import AppKit
import LunaAudioCore

@MainActor
final class IslandDemo {
    struct Options {
        var seconds: Double = 8
        var open = false
        var display: IslandDisplay = .bilingual
        var fontScale: Double = 1
        var clickThrough = false
        var surface: CaptionSurface = .island
        var backdrop = false
        var locked = false
        var subtitleFontScale: Double = 1
        var subtitleAlignment: SubtitleAlignment = .center
        var subtitleMaxLines = SubtitleConfig.defaultMaxLines
        var subtitleWidth: SubtitleWidth = .standard
        var backdropOpacity = SubtitleConfig.defaultBackdropOpacity
        var preview = false
        /// QA: show the subtitle hover bar without hovering.
        var bar = false
        /// 第9条 QA: start paused (the caption stays with the 已暂停 marker; the bar shows 继续).
        var paused = false
        /// 第9条 QA: tap the bar's 结束 once (the red 确认结束 state).
        var confirmStop = false
        /// 第11条 QA: with `--locked`, show the 解锁 capsule without hovering.
        var showUnlock = false
        /// Run as a meeting with this microphone state (nil: a solo session).
        var meeting: MeetingMicrophone?
        /// #9: hold the settings preview (no captions are streamed).
        var previewHold = false
        /// D8: start pinned.
        var pinned = false
        /// D7: island width preset.
        var islandWidth: IslandWidth?
        /// 第22条: island placement (顶部居中 / 左上 / 右上).
        var islandPlacement: IslandPlacement?
        /// #10: whole-subtitle opacity.
        var subtitleOpacity: Double?
        /// #10 方案 7: allow the one-time move hint (as Electron does before moveHintSeen).
        var moveHint = false
        /// #4 (DEBUG builds only): block the main thread for N seconds, 2 s after start, to exercise the watchdog.
        var debugStallMain: Double?
        /// #4: stream captions every 50 ms with long cards (stress for the opened island).
        var stress = false
        /// Screen-size QA: lay the island and the subtitles out as on a screen of this size (points), placed at
        /// the menu-bar screen's origin (parts may fall outside a smaller real screen).
        var screen: CGSize?
        /// The virtual screen's notch width (nil: VirtualScreen.defaultNotchWidth; 0: none).
        var notchWidth: CGFloat?
        /// Subtitle placement on the virtual (or real) screen: `bottomLeft` / `bottomRight` / `top` presets.
        var subtitlePreset: String?
    }

    /// Screen-size QA: a simulated display (a 70 pt Dock at the bottom, the menu bar at the top).
    struct VirtualScreen {
        var subtitleScreen: SubtitleScreen
        var islandGeometry: IslandGeometry
        var menuBarHeight: CGFloat

        /// The built-in MacBook Pro default sizes have a notch (14-inch 185 pt, 16-inch 224 pt wide).
        static func defaultNotchWidth(for size: CGSize) -> CGFloat {
            switch (size.width, size.height) {
            case (1512, 982): return 185
            case (1728, 1117): return 224
            default: return 0
            }
        }

        init(size: CGSize, notchWidth: CGFloat? = nil, displayId: UInt32, origin: CGPoint = .zero) {
            let notch = notchWidth ?? Self.defaultNotchWidth(for: size)
            let frame = CGRect(origin: origin, size: size)
            menuBarHeight = notch > 0 ? 38 : 24
            subtitleScreen = SubtitleScreen(id: displayId, frame: frame,
                                            visibleFrame: CGRect(x: frame.minX, y: frame.minY + 70, width: size.width,
                                                                 height: size.height - 70 - menuBarHeight))
            islandGeometry = IslandGeometry(screenFrame: frame, hasNotch: notch > 0,
                                            notchSize: notch > 0 ? CGSize(width: notch, height: 32) : .zero)
        }

        /// `WxH` (e.g. 1512x982) → points; nil when malformed.
        static func parse(_ raw: String) -> CGSize? {
            let parts = raw.lowercased().split(separator: "x")
            guard parts.count == 2, let w = Double(parts[0]), let h = Double(parts[1]), w >= 640, h >= 480, w <= 8192, h <= 8192 else { return nil }
            return CGSize(width: w, height: h)
        }

        /// Points the coordinator's subtitles and island at this screen.
        @MainActor
        func install(on coordinator: CaptionSurfaceCoordinator) {
            let screen = subtitleScreen
            coordinator.configureSubtitles = { controller in
                controller.screensProvider = { [screen] }
                controller.mainDisplayIdProvider = { screen.id }
            }
            coordinator.island.geometryOverride = (islandGeometry, screen.id, menuBarHeight)
        }
    }

    private static let script: [(source: String, translation: String, origin: CaptionOrigin, synthetic: Bool, speaker: String?)] = [
        ("Good morning everyone, let's get started with the quarterly review.", "大家早上好，我们开始季度回顾。", .system, false, nil),
        ("Revenue grew twelve percent compared with the same period last year.", "营收同比增长了百分之十二。", .system, false, "王经理"),
        ("能不能再讲一下海外市场的情况？", "Could you say more about the overseas markets?", .microphone, false, nil),
        ("Sure. Europe was flat, but Southeast Asia nearly doubled.", "好的。欧洲持平，但东南亚几乎翻了一番。", .system, false, "王经理"),
        ("This is an automated announcement: the meeting will be recorded.", "这是一条自动播报：本次会议将被录制。", .system, true, nil),
        ("明白，那我们下个季度重点投入东南亚。", "Understood, so next quarter we focus on Southeast Asia.", .microphone, false, nil),
        ("Exactly. I'll share the detailed numbers after the call.", "没错。会后我会把详细数据发给大家。", .system, false, nil),
    ]

    private let options: Options
    private let coordinator = CaptionSurfaceCoordinator()
    private var controller: IslandController { coordinator.island }
    private var snapshot: CaptionSnapshot
    private var actions: [[String: Any]] = []
    private var tick = 0
    private let startedAt = Date()
    private var pausedMs = 0
    private var pausedAt: Date?

    init(options: Options) {
        self.options = options
        let microphone = options.meeting
        snapshot = CaptionSnapshot(sessionId: "demo", status: microphone.map { $0 == .on ? .recording : .paused } ?? .recording,
                                   elapsedMs: 0, display: options.display, ttsEnabled: true, rows: [],
                                   kind: microphone == nil ? nil : .meeting, microphone: microphone)
    }

    /// #4: the watchdog runs in the demo too (an `--debug-stall-main` aborts it like the socket mode).
    private lazy var watchdog = MainThreadWatchdog(isArmed: { [weak self] in self?.coordinator.anySurfaceVisible ?? false })

    func run() {
        coordinator.onAction = { [weak self] action in self?.handle(action) }
        var placement: SubtitlePlacement?
        var displayId = IslandController.targetScreen().displayId ?? 1
        if let size = options.screen {
            let virtual = VirtualScreen(size: size, notchWidth: options.notchWidth, displayId: displayId,
                                        origin: IslandController.targetScreen().frame.origin)
            virtual.install(on: coordinator)
            displayId = virtual.subtitleScreen.id
        }
        if let preset = options.subtitlePreset {
            let y = Double(SubtitleLayout.bottomFraction) // close to the default anchor height
            let position: SubtitlePosition? = switch preset {
            case "top": SubtitlePosition(x: 0.5, y: 1)
            case "bottomLeft": SubtitlePosition(x: 0, y: y)
            case "bottomRight": SubtitlePosition(x: 1, y: y)
            default: nil
            }
            placement = position.map { SubtitlePlacement(lastDisplayId: displayId, positions: [displayId: $0]) }
        }
        coordinator.apply(IslandConfig(
            visible: !options.previewHold, clickThrough: options.clickThrough, fontScale: options.fontScale, display: options.display,
            surface: options.surface,
            subtitles: SubtitleConfig(backdrop: options.backdrop, locked: options.locked, fontScale: options.subtitleFontScale,
                                      alignment: options.subtitleAlignment, maxLines: options.subtitleMaxLines,
                                      width: options.subtitleWidth, backdropOpacity: options.backdropOpacity,
                                      preview: options.preview, placement: placement, opacity: options.subtitleOpacity,
                                      moveHint: options.moveHint ? true : nil),
            previewHold: options.previewHold ? true : nil, pinned: options.pinned ? true : nil, width: options.islandWidth
        ).withPlacement(options.islandPlacement))
        watchdog.start()
        if options.previewHold {
            // The settings page: an idle snapshot only (the sample is never part of it).
            snapshot.status = .idle
            push()
        } else {
            // Pre-fill a few finished rows so a screenshot taken early shows content.
            for _ in 0 ..< 3 * 4 { advance() }
            push()
        }
        if options.open { controller.model.open(reason: .demo) }
        if options.paused, !snapshot.isMeeting {
            snapshot.status = .paused
            pausedAt = Date()
            push()
        }
        // Mac 多屏字幕: on every bottom-subtitle copy, so QA can check each display.
        if options.bar { coordinator.subtitleCopies.forEach { $0.revealBarForDemo() } }
        if options.confirmStop { coordinator.subtitleCopies.forEach { $0.model.tapStop() } }
        if options.showUnlock { coordinator.subtitleCopies.forEach { $0.revealUnlockForDemo() } }
        #if DEBUG
        if let stall = options.debugStallMain {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                Log.warn("island-demo: blocking the main thread for \(stall)s (--debug-stall-main)")
                Thread.sleep(forTimeInterval: stall)
            }
        }
        #endif
        Timer.scheduledTimer(withTimeInterval: options.stress ? 0.05 : 0.35, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                // A meeting keeps captioning the others while my microphone is closed.
                guard let self, self.snapshot.status == .recording || self.snapshot.meetingLive else { return }
                self.advance()
                self.push()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + options.seconds) { [self] in
            MainActor.assumeIsolated { finish() }
        }
    }

    /// One streaming step: the current row grows its source, then its
    /// translation, then completes; then the next scripted row starts.
    private func advance() {
        let index = tick / 4
        let phase = tick % 4
        tick += 1
        let line = Self.script[index % Self.script.count]
        let id = "demo-\(index)"
        func prefix(_ text: String, _ fraction: Double) -> String {
            String(text.prefix(max(1, Int(Double(text.count) * fraction))))
        }
        let row: CaptionRow
        switch phase {
        case 0: row = CaptionRow(id: id, source: prefix(line.source, 0.45), translation: "", sourceDone: false,
                                 translationDone: false, origin: line.origin, synthetic: line.synthetic, speaker: line.speaker)
        case 1: row = CaptionRow(id: id, source: line.source, translation: "", sourceDone: true,
                                 translationDone: false, origin: line.origin, synthetic: line.synthetic, speaker: line.speaker)
        case 2: row = CaptionRow(id: id, source: line.source, translation: prefix(line.translation, 0.5), sourceDone: true,
                                 translationDone: false, origin: line.origin, synthetic: line.synthetic, speaker: line.speaker)
        default: row = CaptionRow(id: id, source: line.source, translation: line.translation, sourceDone: true,
                                  translationDone: true, origin: line.origin, synthetic: line.synthetic, speaker: line.speaker)
        }
        var rows = snapshot.rows.filter { $0.id != id }
        rows.append(row)
        snapshot.rows = Array(rows.suffix(CaptionSnapshot.maxRows))
    }

    private func push() {
        let paused = pausedMs + (pausedAt.map { Int(Date().timeIntervalSince($0) * 1000) } ?? 0)
        snapshot.elapsedMs = 754_000 + Int(Date().timeIntervalSince(startedAt) * 1000) - paused
        coordinator.update(snapshot)
    }

    private func handle(_ action: IslandAction) {
        actions.append(action.event)
        Log.info("island-demo action: \(action.name)")
        if snapshot.isMeeting {
            handleMeeting(action)
            push()
            return
        }
        switch action {
        case .pause:
            snapshot.status = .paused
            pausedAt = Date()
        case .resume:
            if let pausedAt { pausedMs += Int(Date().timeIntervalSince(pausedAt) * 1000) }
            pausedAt = nil
            snapshot.status = .recording
        case .stop:
            snapshot.status = .finished
        case .toggleTts:
            snapshot.ttsEnabled.toggle()
        case let .setDisplay(display):
            snapshot.display = display
        case .openMain, .subtitlesClose, .subtitlesMoved, .subtitlesPositionReset, .subtitlesFontScaleChanged,
             .subtitlesBackdropChanged, .subtitlesLockChanged, .subtitlesAlignmentChanged, .subtitlesOpacityChanged, .subtitlesMoveHintSeen,
             .subtitlesClicked,
             .meetingMiniMoved, .showAppMenu,
             .hide, .useSubtitles, .pin, .unpin, .islandWidthChanged, .islandAutoHideChanged, .islandPlacementChanged:
            break
        }
        push()
    }

    /// Meeting demo: pause / resume close / open the microphone (resume while locked raises the hand), stop ends it.
    private func handleMeeting(_ action: IslandAction) {
        switch action {
        case .pause:
            snapshot.microphone = .off
            snapshot.status = .paused
        case .resume:
            if snapshot.microphone == .locked {
                snapshot.microphone = .requested
            } else {
                snapshot.microphone = .on
                snapshot.status = .recording
            }
        case .stop:
            snapshot.status = .finished
        case .toggleTts:
            snapshot.ttsEnabled.toggle()
        case let .setDisplay(display):
            snapshot.display = display
        default:
            break
        }
    }

    /// The first copy's state (as before), plus `copies`: every bottom-subtitle copy's (Mac 多屏字幕).
    private func subtitleSummary() -> [String: Any] {
        guard let subtitles = coordinator.subtitles else { return ["armed": false, "shown": false] }
        var summary = copySummary(subtitles)
        summary["copies"] = coordinator.subtitleCopies.map { copy -> [String: Any] in
            var one = copySummary(copy)
            one["pinnedDisplayId"] = copy.pinnedDisplayId.map { Int($0) } ?? NSNull()
            one["barVisible"] = copy.model.barVisible
            return one
        }
        return summary
    }

    private func copySummary(_ subtitles: SubtitleController) -> [String: Any] {
        let frame = subtitles.panelFrame
        let screen = subtitles.currentScreen
        return [
            "armed": subtitles.isArmed, "shown": subtitles.isShown,
            "displayId": screen.map { Int($0.id) } ?? NSNull(),
            "visibleFrame": screen.map { ["x": $0.visibleFrame.minX, "y": $0.visibleFrame.minY,
                                          "width": $0.visibleFrame.width, "height": $0.visibleFrame.height] } ?? NSNull(),
            "frame": ["x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height],
            "textWidth": subtitles.model.textWidth, "backdrop": subtitles.model.backdrop, "locked": subtitles.model.locked,
            "primaryFontSize": subtitles.model.metrics.primaryFontSize, "effectiveMaxLines": subtitles.model.metrics.maxLines,
            "edgePinned": subtitles.model.edgePinned?.rawValue ?? NSNull(), "topDocked": subtitles.model.topDocked,
            "fontScale": subtitles.model.fontScale, "contentShowing": subtitles.model.contentShowing,
            "visibleContent": "\(subtitles.model.visibleContent)", "display": subtitles.model.display.rawValue,
            "alignment": subtitles.model.alignment.rawValue, "maxLines": subtitles.model.maxLines,
            "width": subtitles.model.width.rawValue, "backdropOpacity": subtitles.model.backdropOpacity,
            "contentRect": subtitles.contentRect.isNull ? NSNull() : ["x": subtitles.contentRect.minX, "y": subtitles.contentRect.minY,
                                                                       "width": subtitles.contentRect.width, "height": subtitles.contentRect.height],
        ]
    }

    private func finish() {
        let geometry = controller.model.geometry
        let size = controller.model.currentSize
        let result: [String: Any] = [
            "ok": true, "seconds": options.seconds, "open": controller.model.isOpen,
            "display": controller.model.display.rawValue, "rows": snapshot.rows.count,
            "screen": ["width": geometry.screenFrame.width, "height": geometry.screenFrame.height, "hasNotch": geometry.hasNotch,
                       "notchWidth": geometry.notchSize.width, "notchHeight": geometry.notchSize.height,
                       "virtual": options.screen != nil],
            "islandPanel": ["width": controller.panelFrame.width, "height": controller.panelFrame.height],
            "islandSize": ["width": size.width, "height": size.height],
            "islandPlacement": geometry.placement.rawValue,
            "islandRect": ["x": controller.model.hitRect.minX, "y": controller.model.hitRect.minY,
                           "width": controller.model.hitRect.width, "height": controller.model.hitRect.height],
            "actions": actions.compactMap { $0["action"] as? String },
            "actionEvents": actions,
            "surface": coordinator.surface.rawValue,
            "subtitles": subtitleSummary(),
            "meeting": snapshot.isMeeting
                ? ["microphone": snapshot.microphone?.rawValue ?? NSNull(),
                   "barWidth": coordinator.subtitles.map { $0.barRect.isNull ? $0.model.barTargetWidth : $0.barRect.width } ?? NSNull()] as [String: Any]
                : NSNull(),
        ]
        controller.hide()
        coordinator.subtitleCopies.forEach { $0.apply(armed: false, config: nil, display: nil) }
        printLine(result)
        exit(0)
    }
}

private extension IslandConfig {
    /// 第22条 (demo): the config with this placement (nil keeps the current one).
    func withPlacement(_ placement: IslandPlacement?) -> IslandConfig {
        var config = self
        config.placement = placement
        return config
    }
}
