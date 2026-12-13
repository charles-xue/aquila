// Island state + window management, derived from SaySo NotchViewModel.swift
// (open/close state machine, hover/click handling, geometry) and
// NotchWindowController.swift (screen placement, dynamic ignoresMouseEvents).

import AppKit
import Combine
import LunaAudioCore
import SwiftUI

struct IslandGeometry: Equatable {
    var screenFrame: CGRect
    var hasNotch: Bool
    var notchSize: CGSize
    /// Height of the menu bar on this screen (0 while it is hidden: a full-screen Space, auto-hide).
    var menuBarHeight: CGFloat
    /// 第22条: where the island sits; kept by IslandViewModel across screen changes (relayout).
    var placement: IslandPlacement = .top

    init(screen: NSScreen) {
        screenFrame = screen.frame
        hasNotch = screen.islandHasNotch
        notchSize = screen.islandNotchSize
        menuBarHeight = max(0, screen.frame.maxY - screen.visibleFrame.maxY)
    }

    /// `menuBarHeight` nil: the notch height on a notched screen, else 24 pt (tests / demo fixtures).
    init(screenFrame: CGRect, hasNotch: Bool, notchSize: CGSize, menuBarHeight: CGFloat? = nil, placement: IslandPlacement = .top) {
        self.screenFrame = screenFrame
        self.hasNotch = hasNotch
        self.notchSize = notchSize
        self.menuBarHeight = menuBarHeight ?? (hasNotch ? max(notchSize.height, 24) : 24)
        self.placement = placement
    }

    /// The island wraps the hardware notch (top centre on a notched screen). A corner card never does.
    var usesNotch: Bool { hasNotch && placement.isCentred }
    /// Height of the top row: the notch itself, or a menu-bar-high pill / the corner card's header.
    var headerHeight: CGFloat { usesNotch ? max(notchSize.height, 28) : 30 }
    /// Room the hardware notch takes in the middle of the header row (0 for a corner card).
    var notchGap: CGFloat { usesNotch ? notchSize.width : 0 }
    /// How far below the screen top the island starts: 0 at top centre (it hangs through the menu bar), the menu
    /// bar + 6 pt for a corner card.
    var topOffset: CGFloat { placement.isCentred ? 0 : menuBarHeight + IslandPlacement.cornerTopGap }

    /// 第22条: the island's rect in screen coordinates for this size. The single source for the hit rect, the
    /// view's position (IslandView) and the panel height, so they never drift apart (第17条).
    func islandRect(size: CGSize) -> CGRect {
        let top = screenFrame.maxY - topOffset
        let x: CGFloat
        switch placement {
        case .top: x = screenFrame.midX - size.width / 2
        case .topLeft: x = screenFrame.minX + IslandPlacement.cornerSideInset
        case .topRight: x = screenFrame.maxX - IslandPlacement.cornerSideInset - size.width
        }
        return CGRect(x: x, y: top - size.height, width: size.width, height: size.height)
    }
}

/// D8: the island opens on a click only (no hover-open); `pin` = opened because it is pinned.
enum IslandOpenReason { case click, pin, demo }

@MainActor
final class IslandViewModel: ObservableObject {
    @Published private(set) var snapshot = CaptionSnapshot.empty
    @Published private(set) var receivedAt = Date()
    @Published var display: IslandDisplay = .bilingual
    @Published private(set) var isOpen = false
    @Published var fontScale: CGFloat = 1
    @Published var equalTranslationSize = false
    @Published var textColor: SubtitleTextColor = .automatic
    @Published var clickThrough = false
    @Published private(set) var highlighted: Set<String> = []
    @Published var geometry: IslandGeometry
    @Published var confirmingStop = false
    /// Language of the fixed labels (island.config `locale`).
    @Published var locale: UILocale = .zhHans
    /// D8: pinned = stays opened (outside clicks do not close it) until un-pinned.
    @Published private(set) var pinned = false {
        // The reserve for top-docked subtitles depends on pinned too (pinning an island that is already open).
        didSet { if oldValue != pinned { onOpenChanged?() } }
    }
    /// D7: width preset (closed strip and opened panel).
    @Published private(set) var width: IslandWidth = .standard
    /// #9: the settings page holds a preview: click-through, never opens, sample line when idle.
    @Published private(set) var previewHeld = false
    /// N10 (island.config `mainWindowAway`): the main window is in the Dock during a live session, so a tap on
    /// the closed island returns to the meeting instead of opening it.
    private(set) var mainWindowAway = false
    private(set) var openReason: IslandOpenReason = .click
    /// 第19条 (island.config `autoHide`): 自动隐藏（悬停显示）; exclusive with `pinned`.
    @Published private(set) var autoHide = false {
        // No top reserve for the subtitles while the island hides itself.
        didSet { if oldValue != autoHide { onOpenChanged?() } }
    }
    /// The shell sent `autoHide` at least once, so it handles `islandAutoHideChanged` (menu checkbox); an older
    /// shell keeps 隐藏顶部悬浮窗.
    private(set) var autoHideSupported = false
    private var autoHideGuard = EchoGuard<Bool>()

    var onAction: ((IslandAction) -> Void)?
    var onOpenChanged: (() -> Void)?
    /// The opened panel's ⋯ button: the controller pops the island menu.
    var onShowMenu: (() -> Void)?
    /// 第29条 (island.config `appMenu`): the shell pops its app menu on `showAppMenu`, so the opened panel shows ⚙.
    @Published private(set) var appMenuAvailable = false
    /// The opened panel's ⚙ button: the controller sends `showAppMenu` with the pointer.
    var onShowAppMenu: (() -> Void)?
    var now: () -> Date = Date.init
    private var pinnedGuard = EchoGuard<Bool>()
    private var widthGuard = EchoGuard<IslandWidth>()
    private var placementGuard = EchoGuard<IslandPlacement>()
    /// 第22条: the shell sent `placement` at least once, so it handles `islandPlacementChanged` (the menu offers
    /// 悬浮窗位置 only then).
    private(set) var placementSupported = false
    /// 第22条: the placement moved the island (the controller re-frames the panel and re-syncs the reserve).
    var onPlacementChanged: (() -> Void)?

    /// 第22条: 顶部居中 / 左上 / 右上 (held in `geometry`, which every rect derives from).
    var placement: IslandPlacement { geometry.placement }

    private func setPlacement(_ value: IslandPlacement) {
        guard value != geometry.placement else { return }
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) { geometry.placement = value }
        onPlacementChanged?()
    }

    /// 第22条: a placement picked in the island menu; applied at once.
    func pickPlacement(_ value: IslandPlacement) {
        guard value != placement else { return }
        placementGuard.record(previous: placement, at: now())
        setPlacement(value)
        onAction?(.islandPlacementChanged(value))
    }
    /// 第21条: the end of the echo window of a pinned / width value a config dropped (nil: nothing dropped).
    var echoDropDeadline: Date?

    /// A display picked on the island (or the bottom subtitles) wins over
    /// snapshots and configs for a moment, so the page's next (not yet
    /// updated) snapshot or Electron's in-flight config does not flip it back.
    private var localDisplay: (display: IslandDisplay, previous: IslandDisplay, at: Date)?
    private var confirmStopItem: DispatchWorkItem?
    /// 第8条: when each source-only row was first seen (the bilingual hold, same rule as the bottom subtitles).
    private(set) var sourceOnly = SourceOnlyClock()
    /// Bumped when the bilingual hold hands over without a new snapshot (redraws the strip).
    @Published private(set) var holdTick = 0
    private var holdItem: DispatchWorkItem?
    /// N5: how long a newer source-only row waits (subtitles.bilingualHold, shared with the bottom subtitles).
    private(set) var bilingualHold: TimeInterval = BilingualHold.defaultHold

    /// N5: a new hold re-picks the strip and the hand-over deadline at once.
    func setBilingualHold(_ value: Double) {
        let clamped = BilingualHold.clampHold(value)
        guard abs(clamped - bilingualHold) > 0.001 else { return }
        bilingualHold = clamped
        scheduleHoldTick()
        holdTick += 1
    }

    init(geometry: IslandGeometry) {
        self.geometry = geometry
    }

    // MARK: inputs

    func apply(_ snapshot: CaptionSnapshot) {
        self.snapshot = snapshot
        receivedAt = Date()
        sourceOnly.observe(snapshot.rows, now: now())
        scheduleHoldTick()
        if let local = localDisplay, Date().timeIntervalSince(local.at) < 1.5, snapshot.display != local.display {
            // keep the user's choice until the page catches up
        } else {
            localDisplay = nil
            if display != snapshot.display { display = snapshot.display }
        }
        let ids = Set(snapshot.rows.map(\.id))
        if !highlighted.isSubset(of: ids) { highlighted.formIntersection(ids) }
    }

    func apply(_ config: IslandConfig) {
        if let locale = config.locale, locale != self.locale { self.locale = locale }
        if let clickThrough = config.clickThrough { self.clickThrough = clickThrough }
        if let hold = config.previewHold, hold != previewHeld { previewHeld = hold }
        if let away = config.mainWindowAway { mainWindowAway = away }
        if let appMenu = config.appMenu, appMenu != appMenuAvailable { appMenuAvailable = appMenu }
        if let scale = config.fontScale { fontScale = CGFloat(scale) }
        // Echo rule (PROTOCOL.md): a value from before a local pin / width pick is in flight for 1.5 s;
        // the echo of the local value itself confirms it (第21条).
        var dropped: Date?
        if let value = config.width, widthGuard.observe(value, current: width, now: now(), dropped: &dropped) {
            width = value
        }
        if let value = config.pinned, pinnedGuard.observe(value, current: pinned, now: now(), dropped: &dropped) {
            pinned = value
            if !value { close() } // pinned:false closes a pinned island; opening is the controller's (it knows visibility)
        }
        if let value = config.placement {
            placementSupported = true
            if placementGuard.observe(value, current: placement, now: now(), dropped: &dropped) { setPlacement(value) }
        }
        if let value = config.autoHide {
            autoHideSupported = true
            if autoHideGuard.observe(value, current: autoHide, now: now(), dropped: &dropped) { autoHide = value }
        }
        if let dropped { echoDropDeadline = max(echoDropDeadline ?? dropped, dropped) }
        if let display = config.display {
            if let local = localDisplay, Date().timeIntervalSince(local.at) < 1.5, display == local.previous, display != local.display {
                // in-flight config from before the local pick: keep the pick
            } else if display != self.display {
                // A page/tray change records no stale value (only a click does),
                // so switching away and straight back is never dropped; a stale
                // snapshot still cannot revert it for 1.5 s.
                localDisplay = (display, display, Date())
                self.display = display
            }
        }
        if effectiveClickThrough, isOpen { close() }
    }

    /// Display-only overlay: `clickThrough` from Electron, or a held preview (#9).
    var effectiveClickThrough: Bool { clickThrough || previewHeld }

    private func scheduleHoldTick() {
        holdItem?.cancel()
        holdItem = nil
        guard let at = BilingualHold.pick(rows: snapshot.rows, now: now(), sourceOnlySince: sourceOnly.since,
                                          hold: bilingualHold)?.switchAt else { return }
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.holdTick += 1 } }
        holdItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.01, at.timeIntervalSince(now()) + 0.01), execute: item)
    }

    // MARK: user actions

    func send(_ action: IslandAction) {
        if case let .setDisplay(display) = action { applyLocalDisplay(display) }
        onAction?(action)
    }

    /// A display picked locally (here or on the bottom subtitles); emits nothing.
    func applyLocalDisplay(_ display: IslandDisplay) {
        localDisplay = (display, self.display, Date())
        self.display = display
    }

    /// 结束 needs a second tap within 3 s.
    func tapStop() {
        if confirmingStop {
            confirmStopItem?.cancel()
            confirmingStop = false
            send(.stop)
            return
        }
        confirmingStop = true
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.confirmingStop = false } }
        confirmStopItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: item)
    }

    func toggleHighlight(_ id: String) {
        if highlighted.contains(id) { highlighted.remove(id) } else { highlighted.insert(id) }
    }

    /// D8 pin button: pinning opens at once and keeps the island opened; un-pinning closes it.
    func togglePin() {
        pinnedGuard.record(previous: pinned, at: now())
        pinned.toggle()
        if pinned {
            // 第19条: pinning turns auto-hide off (Electron does the same and echoes autoHide:false).
            if autoHide {
                autoHideGuard.record(previous: true, at: now())
                autoHide = false
            }
            open(reason: .pin)
            onAction?(.pin)
        } else {
            close()
            onAction?(.unpin)
        }
    }

    /// 第19条: the menu's 自动隐藏（悬停显示）; applied at once. Turning it on un-pins (and closes) a pinned island.
    func toggleAutoHide() {
        autoHideGuard.record(previous: autoHide, at: now())
        autoHide.toggle()
        if autoHide, pinned {
            pinnedGuard.record(previous: true, at: now())
            pinned = false
            close()
        }
        onAction?(.islandAutoHideChanged(autoHide))
    }

    /// D7: a width picked on the island itself (menu); applied at once.
    func pickWidth(_ value: IslandWidth) {
        guard value != width else { return }
        widthGuard.record(previous: width, at: now())
        width = value
        onAction?(.islandWidthChanged(value))
    }

    /// A tap on the island (IslandView): D8 opens the closed island; N10 sends `openMain` instead while the main
    /// window sits in the Dock during a live session (one tap back to the meeting).
    func tap() {
        switch IslandTapOutcome.forTap(isOpen: isOpen, clickThrough: effectiveClickThrough, mainWindowAway: mainWindowAway) {
        case .open: open(reason: .click)
        case .returnToMeeting: send(.openMain)
        case .none: break
        }
    }

    func open(reason: IslandOpenReason) {
        guard !isOpen, !effectiveClickThrough || reason == .demo else { return }
        openReason = reason
        isOpen = true
        onOpenChanged?()
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        confirmingStop = false
        onOpenChanged?()
    }

    // MARK: derived

    /// Real caption lines; while a preview is held, the sample lines for 字幕显示 (#9, 第20条). The sample
    /// is never written into `snapshot`, so an idle snapshot cannot wipe it, and it wins over the stale rows
    /// of a finished session (the shell releases the hold while a session is live).
    var stripLines: [CaptionLine] {
        if previewHeld {
            return CaptionPresentation.islandPreviewLines(display: display, locale: locale, extraLanguages: snapshot.extraLanguageCount)
        }
        return CaptionPresentation.stripLines(rows: snapshot.rows, display: display, now: now(), holdSince: sourceOnly.since,
                                              hold: bilingualHold, locale: locale)
    }

    var closedSize: CGSize {
        let lines = stripLines
        let fs = fontScale
        let linesHeight = lines.isEmpty
            ? 17 * fs
            : lines.reduce(CGFloat(0)) { $0 + CaptionPresentation.stripLineHeight($1, equalTranslationSize: equalTranslationSize) * fs }
        return CGSize(width: closedWidth(fontScale: fs), height: geometry.headerHeight + linesHeight + 10)
    }

    /// 第19条 窄: the closed header shows icons instead of 原文/译文/双语 and the microphone label.
    var compactHeader: Bool { width == .narrow }
    /// 第19条 窄: the opened control row shows icons only (DisplayPicker and 确认结束 keep their words).
    var compactControls: Bool { width == .narrow }

    /// Horizontal padding of the closed island (narrower under 窄).
    var closedPadding: CGFloat { compactHeader ? IslandMetrics.compactClosedPadding : IslandTokens.closedTopRadius + 12 }

    /// D7: the standard width × the width factor. 第19条 窄 = max(0.8 × standard, the narrowest the compact header
    /// fits), a meeting included (its microphone capsule is icon-only then).
    func closedWidth(fontScale fs: CGFloat) -> CGFloat {
        let base = IslandMetrics.closedBaseWidth(screenWidth: geometry.screenFrame.width, hasNotch: geometry.usesNotch,
                                                 notchWidth: geometry.notchGap, locale: locale)
        let floor: CGFloat = geometry.usesNotch ? IslandMetrics.compactClosedWidth(notchWidth: geometry.notchGap) : IslandMetrics.closedMinPillWidth
        let scaled = width == .narrow ? max(min(base, floor), base * width.factor) : base * width.factor
        return min(geometry.screenFrame.width - 40, scaled * max(1, fs * 0.95))
    }

    /// Height of the closed island with the most lines it can show (bilingual, plus one line per extra language
    /// the snapshot carries, 多语言字幕), for the bottom subtitles' top clamp.
    var closedMaxHeight: CGFloat {
        geometry.headerHeight + CaptionPresentation.stripMaxLinesHeight(extraLanguages: snapshot.extraLanguageCount, equalTranslationSize: equalTranslationSize) * fontScale + 10
    }

    var openedSize: CGSize {
        let fs = max(1, fontScale)
        let standard = max(geometry.notchGap + 260, (580 + IslandMetrics.openedExtraWidth(locale)) * min(fs, 1.4))
        // 第19条 窄: 0.8 × standard, never narrower than the control row of this locale (measured) or the notch.
        let narrow = min(standard, max(standard * self.width.factor, IslandMetrics.openedMinWidth(locale), geometry.notchGap + 260))
        let width = min(geometry.screenFrame.width - 40, self.width == .narrow ? narrow : standard * self.width.factor)
        let height = IslandMetrics.openedHeight(screenHeight: geometry.screenFrame.height, headerHeight: geometry.headerHeight, fontScale: fs)
        return CGSize(width: width, height: height)
    }

    var currentSize: CGSize { isOpen ? openedSize : closedSize }

    /// Visible island in screen coordinates (hit testing); placement-aware (第22条).
    var hitRect: CGRect { geometry.islandRect(size: currentSize) }
}

/// Owns the panel; main thread only.
@MainActor
final class IslandController {
    let model: IslandViewModel
    private let panel: IslandPanel
    private var monitors: [Any] = []
    private var screenObserver: NSObjectProtocol?
    private var cancellables = Set<AnyCancellable>()
    private(set) var isVisible = false
    private(set) var hostView: NSView?
    var panelFrame: CGRect { panel.frame }
    /// #4: a left button pressed on the island (text selection, button press) keeps the panel
    /// interactive until it is released, wherever the pointer goes meanwhile.
    private(set) var pressing = false
    /// Whether the island menu offers 改用底部字幕 (false when the surface already shows the subtitles only).
    var offersUseSubtitles = true
    /// Whether the left button is down right now. A press whose leftMouseUp a menu tracking loop consumed
    /// (⌃-click menu, ⋯ menu) would otherwise keep the full-width panel catching clicks. Tests replace it.
    var isLeftButtonDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }
    /// The pointer (screen coordinates); tests replace it.
    var mouseLocation: () -> CGPoint = { NSEvent.mouseLocation }
    /// 第29条: the primary display's top edge in Cocoa points (Electron's y = this − Cocoa y). Tests pin it.
    var primaryScreenTop: () -> CGFloat = { NSScreen.screens.first?.frame.maxY ?? 0 }
    /// 第17条: while the panel takes the mouse, re-checks the pointer this often (the helper may get no
    /// mouseMoved once the pointer leaves the island), so the transparent panel never keeps eating a click.
    static let disarmCheckInterval: TimeInterval = 0.08
    private var disarmTimer: Timer?
    /// 第19条 自动隐藏: the shown island is hidden right now (alpha 0, click-through; the monitors keep running).
    private(set) var concealed = false
    /// 第19条: how long the pointer rests on the notch / centre pill before the island shows, and how long after
    /// it leaves the island it hides again; tests shorten them.
    var autoHideRevealDelay: TimeInterval = 0.25
    var autoHideConcealDelay: TimeInterval = 0.6
    var autoHideFadeDuration: TimeInterval = 0.15
    private var revealItem: DispatchWorkItem?
    private var concealItem: DispatchWorkItem?
    /// A menu of the island is up (its tracking loop runs): the island stays shown.
    private(set) var menuOpen = false
    /// The island opened or closed (the coordinator re-syncs the top-docked subtitles' reserve).
    var onOpenStateChanged: (() -> Void)?

    var onAction: ((IslandAction) -> Void)? {
        get { model.onAction }
        set { model.onAction = newValue }
    }

    init() {
        let screen = IslandScreens.screen(for: .followMain)
        model = IslandViewModel(geometry: IslandGeometry(screen: screen))
        let initialFrame = Self.windowFrame(screenFrame: screen.frame, openedHeight: 0)
        panel = IslandPanel(contentRect: initialFrame)
        let host = NSHostingView(rootView: IslandView(model: model))
        hostView = host
        host.wantsLayer = true
        host.layer?.backgroundColor = .clear
        panel.contentView = host
        panel.setFrame(initialFrame, display: false)
        panel.contextMenuProvider = { [weak self] in
            guard let self, let menu = contextMenu() else { return nil }
            menuOpen = true
            return menu
        }
        panel.onContextMenuClosed = { [weak self] in self?.endPressAfterMenu() }
        model.onOpenChanged = { [weak self] in
            self?.updateInteractivity()
            self?.onOpenStateChanged?()
        }
        model.onShowMenu = { [weak self] in self?.popUpMenuAtPointer() }
        model.onShowAppMenu = { [weak self] in self?.sendAppMenuAtPointer() }
        // 第22条: the island moved (menu pick or config): the panel, the hit test and the subtitles' reserve follow.
        model.onPlacementChanged = { [weak self] in
            guard let self else { return }
            updatePanelFrame()
            updateInteractivity()
            onScreenChanged?()
        }
        model.$clickThrough.combineLatest(model.$previewHeld).dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.updateInteractivity() } }
        }.store(in: &cancellables)
        // 第17条: the island's size (hitRect) changes with the width preset, the font scale and the bilingual
        // hold, not only with mouse events: re-arm (or disarm) right after.
        model.$width.combineLatest(model.$fontScale, model.$holdTick).dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.updateInteractivity() } }
        }.store(in: &cancellables)
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.relayout() } }
        // A Space switch may hide or show the menu bar (full-screen apps): the subtitles' reserve follows.
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.relayout() } }
        // The opened island grows with the font scale: the panel height follows it.
        model.$fontScale.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.updatePanelFrame() } }
        }.store(in: &cancellables)
    }

    private var spaceObserver: NSObjectProtocol?

    /// The menu-bar screen: the notch lives on the built-in display, and an
    /// external main display gets the top-centre pill.
    static func targetScreen() -> NSScreen {
        NSScreen.screens.first ?? NSScreen.main ?? NSScreen()
    }

    /// 第22条 M17 (island.config `screen`): 跟随主屏 (default) or a chosen display (CGDisplay UUID).
    private(set) var screenTarget: IslandScreenTarget = .followMain

    /// The island's screen now: the menu-bar screen for 跟随主屏 (it moves when the main display changes), the chosen
    /// display while it is connected, else the menu-bar screen (back on the chosen one when it reconnects: the
    /// screen-parameter observer relays out).
    func currentScreen() -> NSScreen {
        IslandScreens.screen(for: screenTarget)
    }

    /// Full screen width, top-aligned; 820 pt high or more when the opened island needs it (IslandMetrics.panelHeight),
    /// plus `topOffset` for a corner island that starts below the menu bar (第22条).
    static func windowFrame(screenFrame: CGRect, openedHeight: CGFloat, topOffset: CGFloat = 0) -> NSRect {
        let height = IslandMetrics.panelHeight(screenHeight: screenFrame.height, openedHeight: openedHeight, topOffset: topOffset)
        return NSRect(x: screenFrame.minX, y: screenFrame.maxY - height, width: screenFrame.width, height: height)
    }

    /// Test / demo hook: lay the island out on this geometry (and report this display) instead of the menu-bar screen.
    var geometryOverride: (geometry: IslandGeometry, displayId: UInt32, menuBarHeight: CGFloat)? {
        didSet { relayout() }
    }

    /// The island's screen moved or changed size (the coordinator re-syncs the subtitles' top reserve).
    var onScreenChanged: (() -> Void)?

    func apply(_ config: IslandConfig) {
        model.apply(config)
        // 第22条 M17: Electron owns the target (no local pick, so no echo guard); a change moves the panel at once.
        if let target = config.screen, target != screenTarget {
            screenTarget = target
            relayout()
        }
        if config.visible { show() } else { hide() }
        syncPinnedOpen()
        updateInteractivity()
    }

    func update(_ snapshot: CaptionSnapshot) {
        let reserve = model.closedMaxHeight
        model.apply(snapshot)
        // 多语言字幕: another number of extra languages changes the closed island's tallest strip, so the bottom
        // subtitles' top clearance (subtitleTopReserve) must follow.
        if abs(model.closedMaxHeight - reserve) > 0.5 { onScreenChanged?() }
        // 第17条: new caption lines resize the closed island; the panel must not stay armed over what is
        // now the app underneath.
        updateInteractivity()
    }

    /// A pinned island is opened whenever it is shown and not click-through.
    private func syncPinnedOpen() {
        if isVisible, model.pinned, !model.effectiveClickThrough, !model.isOpen { model.open(reason: .pin) }
    }

    func show() {
        guard !isVisible else { return }
        isVisible = true
        relayout()
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        // 第19条: an auto-hiding island starts hidden unless the pointer is already on it (no flash at session start).
        concealed = autoHideActive && !model.hitRect.contains(mouseLocation())
        if !concealed {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                panel.animator().alphaValue = 1
            }
        }
        startMonitors()
        updateInteractivity()
    }

    /// The hard hide (Electron `visible:false`: the surface, captions off, the #4 watchdog, an older shell's
    /// 隐藏顶部悬浮窗): no panel and no monitors, so hovering cannot bring it back.
    func hide() {
        guard isVisible else { return }
        isVisible = false
        pressing = false
        cancelAutoHideTimers()
        concealed = false
        model.close()
        stopMonitors()
        panel.ignoresMouseEvents = true
        syncDisarmTimer()
        panel.orderOut(nil)
    }

    private func relayout() {
        var geometry = geometryOverride?.geometry ?? IslandGeometry(screen: currentScreen())
        if let override = geometryOverride, override.geometry.menuBarHeight != override.menuBarHeight {
            geometry.menuBarHeight = override.menuBarHeight
        }
        // 第22条: the placement is the user's, not the screen's.
        geometry.placement = model.geometry.placement
        if model.geometry != geometry {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) { model.geometry = geometry }
        }
        updatePanelFrame()
        onScreenChanged?()
    }

    /// The panel spans the island's screen width and is tall enough for the opened island.
    func updatePanelFrame() {
        let target = Self.windowFrame(screenFrame: model.geometry.screenFrame, openedHeight: model.openedSize.height,
                                      topOffset: model.geometry.topOffset)
        if panel.frame != target { panel.setFrame(target, display: true) }
    }

    /// The island's display and the height the bottom subtitles must keep clear below the menu bar
    /// (#10: a top-docked subtitle never slides under a visible island).
    var subtitleTopReserve: (displayId: UInt32, height: CGFloat)? {
        // 第19条 (decision 3a): no reserve while the island hides itself; once shown it overlays the subtitles.
        guard isVisible, !(model.autoHide && !model.pinned && !model.effectiveClickThrough) else { return nil }
        let id: UInt32, menuBar: CGFloat
        if let override = geometryOverride {
            (id, menuBar) = (override.displayId, override.menuBarHeight)
        } else {
            let screen = currentScreen()
            guard let displayId = screen.displayId else { return nil }
            (id, menuBar) = (displayId, screen.frame.maxY - screen.visibleFrame.maxY)
        }
        // D8 pin keeps the island open: reserve its opened height while pinned open.
        let height = model.pinned && model.isOpen ? max(model.closedMaxHeight, model.currentSize.height) : model.closedMaxHeight
        // 第22条: a corner card starts 6 pt below the menu bar (kept even without horizontal overlap, for simplicity).
        guard model.placement.isCentred else { return (id, IslandPlacement.cornerTopGap + height + 4) }
        return (id, max(0, height - menuBar + 4))
    }

    // MARK: menu (#6 / D7 / D8)

    /// Right-click (or ⌃-click) on the island, and the opened panel's ⋯ button.
    func contextMenu() -> NSMenu? {
        guard isVisible, !model.effectiveClickThrough else { return nil }
        let locale = model.locale
        let menu = NSMenu()
        menu.autoenablesItems = false
        if model.autoHideSupported {
            // 第19条: hides until the pointer rests on the notch (never for the whole session).
            let autoHide = ClosureMenuItem(title: Strings.text("自动隐藏（悬停显示）", locale)) { [weak self] in
                self?.model.toggleAutoHide()
            }
            autoHide.state = model.autoHide ? .on : .off
            menu.addItem(autoHide)
        } else {
            // An older shell (no `autoHide` in its configs): the session-long hide it understands.
            menu.addItem(ClosureMenuItem(title: Strings.text("隐藏顶部悬浮窗", locale)) { [weak self] in
                self?.model.send(.hide)
            })
        }
        if offersUseSubtitles {
            menu.addItem(ClosureMenuItem(title: Strings.text("改用底部字幕", locale)) { [weak self] in
                self?.model.send(.useSubtitles)
            })
        }
        menu.addItem(.separator())
        let pin = ClosureMenuItem(title: Strings.text("固定展开", locale)) { [weak self] in self?.model.togglePin() }
        pin.state = model.pinned ? .on : .off
        menu.addItem(pin)
        let widthItem = NSMenuItem(title: Strings.text("悬浮窗宽度", locale), action: nil, keyEquivalent: "")
        let widths = NSMenu()
        widths.autoenablesItems = false
        for value in IslandWidth.allCases {
            let item = ClosureMenuItem(title: Strings.text(value.label, locale)) { [weak self] in self?.model.pickWidth(value) }
            item.state = model.width == value ? .on : .off
            widths.addItem(item)
        }
        widthItem.submenu = widths
        menu.addItem(widthItem)
        if model.placementSupported {
            // 第22条: 顶部居中 / 左上 / 右上 (only when the shell saves it: it sent `placement`).
            let placementItem = NSMenuItem(title: Strings.text("悬浮窗位置", locale), action: nil, keyEquivalent: "")
            let placements = NSMenu()
            placements.autoenablesItems = false
            for value in IslandPlacement.allCases {
                let item = ClosureMenuItem(title: Strings.text(value.label, locale)) { [weak self] in self?.model.pickPlacement(value) }
                item.state = model.placement == value ? .on : .off
                placements.addItem(item)
            }
            placementItem.submenu = placements
            menu.addItem(placementItem)
        }
        return menu
    }

    private func popUpMenuAtPointer() {
        guard let menu = contextMenu(), let content = panel.contentView else { return }
        let point = panel.convertPoint(fromScreen: mouseLocation())
        menuOpen = true
        menu.popUp(positioning: nil, at: content.convert(point, from: nil), in: content)
        endPressAfterMenu()
    }

    /// 第29条: ⚙ — Electron pops its app menu at the pointer. Cocoa screen points (bottom-left origin) become Electron's
    /// screen coordinates (top-left origin of the primary display), on whichever display the island is.
    private func sendAppMenuAtPointer() {
        let point = mouseLocation()
        let top = primaryScreenTop()
        model.send(.showAppMenu(x: Double(point.x), y: Double(top - point.y)))
    }

    /// A menu's tracking loop ate the leftMouseUp of the press that opened it.
    func endPressAfterMenu() {
        pressing = false
        menuOpen = false
        updateInteractivity()
    }

    /// Test hook: a menu of the island is up (popUp blocks in a real run).
    func setMenuOpenForTests(_ open: Bool) {
        menuOpen = open
        updateInteractivity()
    }

    // MARK: 第19条 自动隐藏（悬停显示）

    /// Auto-hide applies: shown, 自动隐藏 on, not pinned, and no click-through / held preview (those win: the
    /// settings sample must stay visible).
    var autoHideActive: Bool {
        isVisible && model.autoHide && !model.pinned && !model.effectiveClickThrough
    }

    /// Where resting the pointer shows the island (decision 1a): the notch itself, or the centre pill at
    /// menu-bar height, so the status items beside the notch never bring it up. 第22条: at a corner, the header row
    /// of the closed card (below the menu bar, so the Apple menu / status items never bring it up).
    var autoHideHotZone: CGRect {
        let geometry = model.geometry
        let frame = geometry.screenFrame
        let closedWidth = model.closedWidth(fontScale: model.fontScale)
        guard geometry.placement.isCentred else {
            return geometry.islandRect(size: CGSize(width: closedWidth, height: geometry.headerHeight))
        }
        let width = geometry.hasNotch ? geometry.notchGap : closedWidth
        // +1 pt above the top: a pointer pushed against the screen's top edge reads y == frame.maxY, which
        // CGRect.contains excludes (the natural way to reach the notch must still reveal / keep it).
        return CGRect(x: frame.midX - width / 2, y: frame.maxY - geometry.headerHeight, width: width, height: geometry.headerHeight + 1)
    }

    /// Reveal after a dwell in the hot zone; hide again a moment after the pointer leaves the island, unless it is
    /// opened, pressed or a menu is up. Called on every pointer event and interactivity check (O(1) rect tests).
    private func syncAutoHide(at point: CGPoint) {
        guard autoHideActive else {
            cancelAutoHideTimers()
            if concealed { setConcealed(false) }
            return
        }
        if concealed {
            concealItem?.cancel()
            concealItem = nil
            if autoHideHotZone.contains(point) {
                if revealItem == nil { revealItem = schedule(after: autoHideRevealDelay) { $0.fireReveal() } }
            } else {
                revealItem?.cancel()
                revealItem = nil
            }
            return
        }
        revealItem?.cancel()
        revealItem = nil
        if keepsRevealed(at: point) {
            concealItem?.cancel()
            concealItem = nil
        } else if concealItem == nil {
            concealItem = schedule(after: autoHideConcealDelay) { $0.fireConceal() }
        }
    }

    private func keepsRevealed(at point: CGPoint) -> Bool {
        model.isOpen || pressing || menuOpen || model.hitRect.contains(point) || autoHideHotZone.contains(point)
    }

    private func schedule(after delay: TimeInterval, _ body: @escaping @MainActor (IslandController) -> Void) -> DispatchWorkItem {
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { if let self { body(self) } } }
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay), execute: item)
        return item
    }

    private func fireReveal() {
        revealItem = nil
        guard autoHideActive, concealed, autoHideHotZone.contains(mouseLocation()) else { return }
        setConcealed(false)
        updateInteractivity()
    }

    private func fireConceal() {
        concealItem = nil
        guard autoHideActive, !concealed, !keepsRevealed(at: mouseLocation()) else { return }
        setConcealed(true)
        updateInteractivity()
    }

    private func cancelAutoHideTimers() {
        revealItem?.cancel()
        revealItem = nil
        concealItem?.cancel()
        concealItem = nil
    }

    /// Fades the panel; never orders it out (the monitors and the panel stay, so hovering can bring it back).
    private func setConcealed(_ value: Bool) {
        guard concealed != value else { return }
        concealed = value
        if value {
            pressing = false
            panel.ignoresMouseEvents = true
        }
        guard autoHideFadeDuration > 0 else {
            panel.alphaValue = value ? 0 : 1
            return
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = autoHideFadeDuration
            panel.animator().alphaValue = value ? 0 : 1
        }
    }

    var autoHideTimersForTests: (reveal: Bool, conceal: Bool) { (revealItem != nil, concealItem != nil) }
    var panelAlphaForTests: CGFloat { panel.alphaValue }
    var monitorsRunningForTests: Bool { !monitors.isEmpty }
    var panelOrderedInForTests: Bool { panel.isVisible }

    // MARK: mouse

    private func startMonitors() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(type: event.type, local: false, at: self?.mouseLocation() ?? NSEvent.mouseLocation) }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(type: event.type, local: true, at: self?.mouseLocation() ?? NSEvent.mouseLocation) }
            return event
        }) { monitors.append(local) }
    }

    private func stopMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    /// D8: no hover-open; a click opens (IslandView), an outside click closes unless pinned.
    func handle(type: NSEvent.EventType, local: Bool, at point: CGPoint) {
        let inside = model.hitRect.contains(point)
        switch type {
        case .leftMouseDown:
            if local, inside { pressing = true }
            if !local, !inside, !model.pinned { model.close() } // click anywhere else
        case .leftMouseUp:
            pressing = false
        default:
            break
        }
        updateInteractivity(inside: inside, at: point)
    }

    /// Everything outside the visible island passes clicks through; with
    /// `clickThrough` / a held preview the island itself does too (display-only overlay); so does an island
    /// that hides itself right now (第19条).
    func updateInteractivity(inside: Bool? = nil, at point: CGPoint? = nil) {
        defer { syncDisarmTimer() }
        syncAutoHide(at: point ?? mouseLocation())
        guard isVisible, !model.effectiveClickThrough, !concealed else {
            pressing = false
            panel.ignoresMouseEvents = true
            return
        }
        // A press whose release never reached a monitor (consumed by a tracking loop) is over.
        if pressing, !isLeftButtonDown() { pressing = false }
        if pressing {
            panel.ignoresMouseEvents = false
            return
        }
        let inside = inside ?? model.hitRect.contains(point ?? mouseLocation())
        panel.ignoresMouseEvents = !inside
    }

    /// 第17条: runs only while the panel takes the mouse; default run-loop mode, so it pauses while a menu
    /// or a button press tracks the mouse (those end with endPressAfterMenu / leftMouseUp).
    private func syncDisarmTimer() {
        if panel.ignoresMouseEvents || !isVisible {
            disarmTimer?.invalidate()
            disarmTimer = nil
            return
        }
        guard disarmTimer == nil else { return }
        let timer = Timer(timeInterval: Self.disarmCheckInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateInteractivity() }
        }
        RunLoop.main.add(timer, forMode: .default)
        disarmTimer = timer
    }

    var disarmTimerRunningForTests: Bool { disarmTimer != nil }

    var panelIgnoresMouseForTests: Bool { panel.ignoresMouseEvents }
}

/// An NSMenuItem that runs a closure (the island menu is built per click).
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func run() { handler() }

    func performForTests() { handler() }
}

/// Thread-safe entry point used by HelperSession (socket reader thread).
/// Snapshots are coalesced: a burst of partial-caption updates costs one
/// main-thread render with the newest snapshot. The coordinator fans configs
/// and snapshots out to the top island and the bottom subtitles.
final class IslandHost: @unchecked Sendable {
    var onFullscreenExit: ((String, String) -> Void)?
    var onAction: ((IslandAction) -> Void)?
    private let lock = NSLock()
    private var pending: CaptionSnapshot?
    private var flushScheduled = false
    @MainActor private var coordinator: CaptionSurfaceCoordinator?

    func update(_ snapshot: CaptionSnapshot) {
        lock.lock()
        pending = snapshot
        let schedule = !flushScheduled
        flushScheduled = true
        lock.unlock()
        guard schedule else { return }
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated {
                lock.lock()
                let snapshot = pending
                pending = nil
                flushScheduled = false
                lock.unlock()
                if let snapshot { ensureCoordinator().update(snapshot) }
            }
        }
    }

    func configure(_ config: IslandConfig) {
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated { ensureCoordinator().apply(config) }
        }
    }

    func exitFullscreen(displayId: UInt32, sessionId: String) {
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated { coordinator?.exitFullscreen(displayId: displayId, sessionId: sessionId) }
        }
    }

    /// The top island.
    @MainActor
    func ensureController() -> IslandController {
        ensureCoordinator().island
    }

    /// #4 watchdog: a caption surface (or a preview) is on screen.
    @MainActor
    var surfacesVisible: Bool { coordinator?.anySurfaceVisible ?? false }

    /// 第22条 M17 (capability islandScreen): reports the connected displays (`displays` event) now and on every change.
    @MainActor private var displayReporter: DisplayListReporter?

    func startDisplayReporting(_ send: @escaping ([String: Any]) -> Void) {
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated {
                guard displayReporter == nil else { return }
                let reporter = DisplayListReporter(send: send)
                displayReporter = reporter
                reporter.start()
            }
        }
    }

    @MainActor
    func ensureCoordinator() -> CaptionSurfaceCoordinator {
        if let coordinator { return coordinator }
        let created = CaptionSurfaceCoordinator()
        created.onAction = { [weak self] action in self?.onAction?(action) }
        created.onFullscreenExit = { [weak self] uuid, session in self?.onFullscreenExit?(uuid, session) }
        coordinator = created
        return created
    }
}
