// Bottom subtitles: state (SubtitleViewModel) and window management
// (SubtitleController). Main thread only. See PROTOCOL.md § Bottom subtitles.

import AppKit
import Combine
import LunaAudioCore
import SwiftUI

enum SubtitleVisibleContent: Equatable { case none, paused, preview, toast, text }

/// What a subtitle config changed (drives relayout / preview).
struct SubtitleConfigDelta: Equatable {
    var fontScale = false
    var placement = false
    var preferredDisplay = false
    var locked = false
    var unlocked = false
    var backdrop = false
    var typography = false
    var display = false
    var preview = false
    /// Style: alignment / backdropOpacity only redraw (refreshContent recomputes the rects); maxLines (window height) and width (column) relayout.
    var alignment = false
    var maxLines = false
    var width = false
    var backdropOpacity = false
    /// #10: whole-subtitle opacity (redraw only).
    var opacity = false
    /// N5: the bilingual hold changed (the lines are re-picked; no relayout).
    var bilingualHold = false

    var needsRelayout: Bool { fontScale || placement || preferredDisplay || unlocked || maxLines || width || typography || display }
}

/// Changes made by the user on the subtitles themselves (the controller reacts).
enum SubtitleLocalChange { case display, fontScale, backdrop, lock, unlock, alignment, opacity }

/// §1.4 echo rule: after a local change, an incoming value equal to a value
/// the field had *before* the change is a stale in-flight config for 1.5 s.
/// 第21条 echo confirmation: an incoming value equal to the current one is Electron echoing the local
/// change; every later config on the ordered socket is at least as new, so it ends the window at once
/// (a change made in the page right after the local one is never dropped).
struct EchoGuard<Value: Equatable> {
    static var window: TimeInterval { 1.5 }
    private(set) var stale: [Value] = []
    private(set) var at = Date.distantPast

    mutating func record(previous: Value, at now: Date) {
        if now.timeIntervalSince(at) >= Self.window { stale.removeAll() }
        if !stale.contains(previous) { stale.append(previous) }
        at = now
    }

    func isStale(_ value: Value, now: Date) -> Bool {
        now.timeIntervalSince(at) < Self.window && stale.contains(value)
    }

    mutating func clear() { stale.removeAll() }

    /// When the window of the newest local change ends.
    var expiry: Date { at.addingTimeInterval(Self.window) }

    /// The echo rule for one incoming value: true = apply it. Equal to `current` → nothing to apply, and the
    /// echo is confirmed (guard cleared) unless that value is also a pre-change one; a pre-change value inside the window → dropped (`dropped`
    /// gets the window's end, so the owner can re-apply Electron's state then); anything else applies.
    mutating func observe(_ incoming: Value, current: Value, now: Date, dropped: inout Date?) -> Bool {
        if incoming == current {
            // A value that is also a pre-change one (the field came back to it inside the window) may be an
            // in-flight stale config rather than the echo: keep guarding; the window's end settles it.
            if !stale.contains(incoming) { clear() }
            return false
        }
        if isStale(incoming, now: now) {
            dropped = max(dropped ?? expiry, expiry)
            return false
        }
        clear()
        return true
    }
}

@MainActor
final class SubtitleViewModel: ObservableObject {
    @Published private(set) var snapshot = CaptionSnapshot.empty
    @Published var display: IslandDisplay = .bilingual {
        didSet { if display != oldValue { refreshLines() } }
    }
    /// The caption shown (SubtitleContent.lines with the 第8条 bilingual hold), recomputed on every snapshot,
    /// display change and refresh (the hold's deadline).
    @Published private(set) var lines: SubtitleLines?
    @Published var backdrop = false
    @Published var locked = false
    @Published var fontScale: Double = 1
    @Published var alignment: SubtitleAlignment = .center
    @Published var maxLines: Int = SubtitleConfig.defaultMaxLines
    @Published var secondTranslationMaxLines = SubtitleConfig.defaultExtraMaxLines
    @Published var thirdTranslationMaxLines = SubtitleConfig.defaultExtraMaxLines
    @Published private(set) var textColor: SubtitleTextColor = .automatic
    @Published var width: SubtitleWidth = .standard
    @Published var backdropOpacity: Double = SubtitleConfig.defaultBackdropOpacity
    /// #10: opacity of the whole subtitle (text, outline, plate, 已暂停); never of the bar or the toast.
    @Published var equalTranslationSize = false
    @Published var sourceScale = SubtitleConfig.defaultLineScale
    @Published var primaryScale = SubtitleConfig.defaultLineScale
    @Published var extraScale = SubtitleConfig.defaultLineScale
    @Published var sameSize = false
    @Published var backdropSizing: SubtitleBackdropSizing = .content
    var fixedBackdrop: Bool { backdrop && backdropSizing == .fixed }
    @Published var opacity: Double = SubtitleConfig.defaultOpacity
    @Published var textWidth: CGFloat = 600
    @Published var barVisible = false
    @Published var barWidth: CGFloat = SubtitleMetrics.barMinWidth
    /// Window top → hover bar top (the bar is drawn as a top overlay at this inset).
    @Published var barTopInset: CGFloat = SubtitleMetrics.edge
    @Published var contentShowing = false
    /// #10 方案 5: at the top clamp (屏幕上方) the text hangs under the bar's place and grows downward.
    @Published var topDocked = false
    @Published var visibleContent: SubtitleVisibleContent = .none
    /// Language of the fixed labels (island.config `locale`).
    @Published var locale: UILocale = .zhHans
    /// #10 方案 7: the one-time 「拖这里可以移动字幕」 hint is on screen (in the hover bar's place, click-through).
    @Published var moveHintVisible = false
    /// island.config `subtitles.moveHint` (Electron has not saved moveHintSeen yet): the hint may start once.
    var moveHintAllowed = false
    /// 第9条: 结束 was tapped once; a second tap within 3 s sends `stop` (like the island).
    @Published var confirmingStop = false
    /// 第9条: paused with captions on screen: the text stays and a small 已暂停 marker shows in the bar's place.
    @Published var pausedBadge = false
    /// 第11条: locked, and the pointer rested on the text: the small 解锁 capsule shows in the bar's place.
    @Published var unlockVisible = false
    /// 第11条: the 解锁 capsule's rect in window-local, top-left coordinates (drawn there by SubtitleRootView).
    @Published var unlockFrameLocal: CGRect = .zero

    var armed = false
    var previewUntil: Date?
    @Published var previewExtraCount: Int?
    var toastUntil: Date?
    var placement = SubtitlePlacement()
    var preferredDisplayId: UInt32?
    var onAction: ((IslandAction) -> Void)?
    var onLocalChange: ((SubtitleLocalChange) -> Void)?
    var now: () -> Date = Date.init

    private var localDisplay: (display: IslandDisplay, previous: IslandDisplay, at: Date)?
    private var confirmStopItem: DispatchWorkItem?
    private var fontGuard = EchoGuard<Double>()
    private var backdropGuard = EchoGuard<Bool>()
    private var lockedGuard = EchoGuard<Bool>()
    private var placementGuard = EchoGuard<SubtitlePlacement>()
    private var alignmentGuard = EchoGuard<SubtitleAlignment>()
    private var opacityGuard = EchoGuard<Double>()
    /// 第21条: the end of the echo window of a value the last configs dropped (nil: nothing dropped).
    var echoDropDeadline: Date?

    /// Screen-size adaptation: the screen the subtitles are laid out on (set by relayout / a drop) and its
    /// primary font base (SubtitleLayout.primaryBase). nil / 30 until the first layout.
    @Published private(set) var layoutScreen: SubtitleScreen?
    @Published private(set) var screenFontBase: CGFloat = SubtitleMetrics.defaultPrimaryBase
    /// Corner preset (or a drop against a side): the column is pinned to that edge (display only).
    @Published private(set) var edgePinned: SubtitleEdge?

    /// The settings sample uses the selected languages even before the first caption snapshot.
    var requestedExtraLines: Int {
        guard display != .source else { return 0 }
        if visibleContent == .preview, let previewExtraCount { return previewExtraCount }
        return fixedBackdrop ? (snapshot.stackedExtraCount ?? snapshot.extraLanguageCount) : snapshot.extraLanguageCount
    }

    /// The saved 行数 trimmed to the screen (SubtitleLayout.effectiveLayout; display only) at the screen's font base,
    /// with room for the extra languages and wrapped lines that fit.
    var metrics: SubtitleMetrics {
        let full = SubtitleMetrics(fontScale: fontScale, maxLines: maxLines, primaryBase: screenFontBase,
                                   extraLines: requestedExtraLines, equalTranslationSize: equalTranslationSize,
                                   sourceScale: sourceScale, primaryScale: primaryScale, extraScale: extraScale, sameSize: sameSize,
                                   display: display, secondTranslationMaxLines: secondTranslationMaxLines,
                                   thirdTranslationMaxLines: thirdTranslationMaxLines)
        guard let layoutScreen else { return full }
        return SubtitleLayout.effectiveLayout(metrics: full, in: layoutScreen)
    }

    /// The drawn alignment: 居中 pinned to an edge hugs that corner (display only; 左 / 右 picked by the user win).
    var effectiveAlignment: SubtitleAlignment { alignment.effective(edgePinned: edgePinned) }

    /// Sets the layout screen, its font base and the edge pin (no publish when nothing changed).
    func setLayout(screen: SubtitleScreen, fontBase: CGFloat, edge: SubtitleEdge?) {
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            if layoutScreen != screen { layoutScreen = screen }
            if abs(screenFontBase - fontBase) > 0.001 { screenFontBase = fontBase }
            if edgePinned != edge { edgePinned = edge }
        }
    }
    var phase: SubtitlePhase { SubtitleContent.phase(armed: armed, status: snapshot.status, meeting: snapshot.isMeeting) }
    /// The hover bar's microphone button (a live meeting only).
    var meetingMicrophone: MeetingMicrophone? { snapshot.effectiveMicrophone }
    /// Fixed hover bar width: wider in a meeting for the microphone button.
    var barTargetWidth: CGFloat { SubtitleMetrics.barWidth(meeting: snapshot.isMeeting, locale: locale) }
    /// 第8条: when each source-only row was first seen (the bilingual hold).
    private(set) var sourceOnly = SourceOnlyClock()
    /// N5: how long a newer source-only row waits (subtitles.bilingualHold; default 2.5 s).
    private(set) var bilingualHold: TimeInterval = BilingualHold.defaultHold

    func refreshLines() {
        let next = SubtitleContent.lines(rows: snapshot.rows, display: display, now: now(), holdSince: sourceOnly.since,
                                         hold: bilingualHold)
        if next != lines { lines = next }
    }

    /// When the bilingual hold hands over to a newer source-only row (nil: nothing held).
    var linesSwitchAt: Date? {
        guard display == .bilingual else { return nil }
        return BilingualHold.pick(rows: snapshot.rows, now: now(), sourceOnlySince: sourceOnly.since, hold: bilingualHold)?.switchAt
    }

    // MARK: inputs

    /// Same 1.5 s local-display rule as the island.
    func apply(_ snapshot: CaptionSnapshot) {
        self.snapshot = snapshot
        sourceOnly.observe(snapshot.rows, now: now())
        if let local = localDisplay, now().timeIntervalSince(local.at) < 1.5, snapshot.display != local.display {
            // keep the user's pick until the page catches up
        } else {
            localDisplay = nil
            if display != snapshot.display { display = snapshot.display }
        }
        refreshLines()
        // 结束 waits for its second tap only while there is something to end.
        if confirmingStop, !canStop { cancelStopConfirmation() }
    }

    /// Applies a (merged) config with the per-field echo rule; returns what changed.
    /// A value the echo rule dropped sets `echoDropDeadline` (the coordinator re-applies Electron's state then).
    func apply(_ config: SubtitleConfig, display incomingDisplay: IslandDisplay?) -> SubtitleConfigDelta {
        let t = now()
        var delta = SubtitleConfigDelta()
        var dropped: Date?
        if let value = config.fontScale.map(Self.round2), fontGuard.observe(value, current: fontScale, now: t, dropped: &dropped) {
            fontScale = value
            delta.fontScale = true
        }
        if let value = config.backdrop, backdropGuard.observe(value, current: backdrop, now: t, dropped: &dropped) {
            backdrop = value
            delta.backdrop = true
        }
        if let value = config.locked, lockedGuard.observe(value, current: locked, now: t, dropped: &dropped) {
            locked = value
            if value { delta.locked = true; barVisible = false; unlockVisible = false } else { delta.unlocked = true }
        }
        if let value = config.alignment, alignmentGuard.observe(value, current: alignment, now: t, dropped: &dropped) {
            alignment = value
            delta.alignment = true
        }
        // Only the hover bar changes the alignment locally: the other style fields have no echo race.
        if let value = config.equalTranslationSize, value != equalTranslationSize { equalTranslationSize = value; delta.typography = true }
        if let value = config.sourceScale, value != sourceScale { sourceScale = value; delta.typography = true }
        if let value = config.primaryScale, value != primaryScale { primaryScale = value; delta.typography = true }
        if let value = config.extraScale, value != extraScale { extraScale = value; delta.typography = true }
        if let value = config.sameSize, value != sameSize { sameSize = value; delta.typography = true }
        if let value = config.backdropSizing, value != backdropSizing { backdropSizing = value; delta.backdrop = true }
        if let value = config.maxLines, value != maxLines { maxLines = value; delta.maxLines = true }
        if let value = config.secondTranslationMaxLines, value != secondTranslationMaxLines {
            secondTranslationMaxLines = value
            delta.maxLines = true
        }
        if let value = config.thirdTranslationMaxLines, value != thirdTranslationMaxLines {
            thirdTranslationMaxLines = value
            delta.maxLines = true
        }
        if let value = config.textColor, value != textColor { textColor = value }
        if let value = config.width, value != width { width = value; delta.width = true }
        if let value = config.backdropOpacity, abs(value - backdropOpacity) > 0.001 { backdropOpacity = value; delta.backdropOpacity = true }
        if let value = config.opacity.map(SubtitleConfig.clampOpacity), opacityGuard.observe(value, current: opacity, now: t, dropped: &dropped) {
            opacity = value
            delta.opacity = true
        }
        if let value = config.moveHint { moveHintAllowed = value }
        // N5: settings-only (no local change on the subtitles), so no echo rule; the controller's
        // refreshContent re-picks the lines and the hand-over deadline.
        if let value = config.bilingualHold.map(BilingualHold.clampHold), abs(value - bilingualHold) > 0.001 {
            bilingualHold = value
            delta.bilingualHold = true
        }
        if let value = config.placement, placementGuard.observe(value, current: placement, now: t, dropped: &dropped) {
            placement = value
            delta.placement = true
        }
        if let dropped { echoDropDeadline = max(echoDropDeadline ?? dropped, dropped) }
        if let value = config.preferredDisplayId, value != preferredDisplayId {
            preferredDisplayId = value
            delta.preferredDisplay = true
        }
        if let value = incomingDisplay, value != display {
            if let local = localDisplay, t.timeIntervalSince(local.at) < 1.5, value == local.previous {
                // in-flight config from before the local pick
            } else {
                // From the page / tray: no stale value (see IslandViewModel.apply(_ config:)).
                localDisplay = (value, value, t)
                display = value
                delta.display = true
            }
        }
        delta.preview = config.preview
        return delta
    }

    /// A display picked on the island: shown here too, nothing emitted.
    func applyLocalDisplay(_ value: IslandDisplay) {
        guard value != display else { return }
        localDisplay = (value, display, now())
        display = value
        onLocalChange?(.display)
    }

    // MARK: user actions (apply locally, guard the pre-change value, emit)

    func pickDisplay(_ value: IslandDisplay) {
        guard value != display else { return }
        localDisplay = (value, display, now())
        display = value
        onLocalChange?(.display)
        onAction?(.setDisplay(value))
    }

    func stepFont(_ steps: Int) {
        let next = SubtitleConfig.clampFontScale(((fontScale + SubtitleConfig.fontScaleStep * Double(steps)) * 10).rounded() / 10)
        guard abs(next - fontScale) > 0.001 else { return }
        fontGuard.record(previous: fontScale, at: now())
        fontScale = next
        onLocalChange?(.fontScale)
        onAction?(.subtitlesFontScaleChanged(next))
    }

    func toggleBackdrop() {
        backdropGuard.record(previous: backdrop, at: now())
        backdrop.toggle()
        onLocalChange?(.backdrop)
        onAction?(.subtitlesBackdropChanged(backdrop))
    }

    /// The hover bar's 对齐 button: 左 → 中 → 右 → 左. Pinned to an edge, 居中 draws as that edge
    /// (effectiveAlignment), so the cycle skips it and toggles 左 ↔ 右 from what is drawn: every click
    /// visibly changes the text.
    func cycleAlignment() {
        alignmentGuard.record(previous: alignment, at: now())
        alignment = alignment.next(edgePinned: edgePinned)
        onLocalChange?(.alignment)
        onAction?(.subtitlesAlignmentChanged(alignment))
    }

    /// The hover bar's ◐: 100 % → 75 % → 50 % → 100 %.
    func cycleOpacity() {
        opacityGuard.record(previous: opacity, at: now())
        opacity = SubtitleConfig.nextOpacityStep(after: opacity)
        onLocalChange?(.opacity)
        onAction?(.subtitlesOpacityChanged(opacity))
    }

    func lock() {
        guard !locked else { return }
        lockedGuard.record(previous: false, at: now())
        locked = true
        barVisible = false
        toastUntil = now().addingTimeInterval(2.5)
        onLocalChange?(.lock)
        onAction?(.subtitlesLockChanged(true))
    }

    /// 第11条: the 解锁 capsule (shown while locked): unlocks here at once, then tells Electron.
    func unlock() {
        guard locked else { return }
        lockedGuard.record(previous: true, at: now())
        locked = false
        unlockVisible = false
        toastUntil = nil
        onLocalChange?(.unlock)
        onAction?(.subtitlesLockChanged(false))
    }

    func close() {
        onAction?(.subtitlesClose)
    }

    /// 第9条: 暂停 / 继续 on the hover bar (not in a meeting: the microphone button does that there).
    var canTogglePause: Bool { !snapshot.isMeeting && (snapshot.status == .recording || snapshot.status == .paused) }
    /// 第9条: 结束 (two taps) or, in a meeting, 离开会议 (the main window confirms).
    var canStop: Bool { snapshot.isMeeting ? snapshot.meetingLive : [.recording, .paused, .processing].contains(snapshot.status) }

    func togglePause() {
        guard canTogglePause else { return }
        onAction?(snapshot.status == .paused ? .resume : .pause)
    }

    /// 结束 needs a second tap within 3 s (the same rule as the island).
    func tapStop() {
        guard canStop else { return }
        if confirmingStop {
            cancelStopConfirmation()
            onAction?(.stop)
            return
        }
        confirmingStop = true
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.cancelStopConfirmation() } }
        confirmStopItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: item)
    }

    /// 离开会议: the main window asks first, so one tap.
    func leaveMeeting() {
        guard snapshot.meetingLive else { return }
        onAction?(.stop)
    }

    func cancelStopConfirmation() {
        confirmStopItem?.cancel()
        confirmStopItem = nil
        if confirmingStop { confirmingStop = false }
    }

    /// The hover bar's microphone button: 关麦 → pause, 开麦 / 举手 → resume (the page decides); nothing while the hand is up.
    func toggleMicrophone() {
        guard let action = meetingMicrophone?.action else { return }
        onAction?(action)
    }

    /// Mac 多屏字幕: a copy created while a hover-bar change's echo is still in flight takes the echo guards (and the
    /// local display pick) of the copy it was seeded from, so a config from before that change, applied in the same
    /// pass, is dropped on it as on every other copy instead of taking it back to the old value.
    func adoptEchoGuards(from other: SubtitleViewModel) {
        fontGuard = other.fontGuard
        backdropGuard = other.backdropGuard
        lockedGuard = other.lockedGuard
        placementGuard = other.placementGuard
        alignmentGuard = other.alignmentGuard
        opacityGuard = other.opacityGuard
        localDisplay = other.localDisplay
    }

    /// Placement changed by a drag / reset here (guards the pre-change value).
    func setPlacementLocally(_ value: SubtitlePlacement) {
        guard value != placement else { return }
        placementGuard.record(previous: placement, at: now())
        placement = value
    }

    /// Mac 多屏字幕 (decision M3-A): a user change made on the hover bar of another copy. Applied here exactly as if
    /// it had been made on this copy (the pre-change value guarded, so a config still in flight from before it is
    /// dropped on every copy alike; the controller reacts through onLocalChange), but never emitted again: the copy
    /// it was made on already told Electron once. Placement changes only update the shared placement (another
    /// display's position or the drag display); this copy's own position is untouched (decision M2-A).
    func mirror(_ action: IslandAction) {
        let t = now()
        switch action {
        case let .subtitlesFontScaleChanged(value):
            let next = SubtitleConfig.clampFontScale(value)
            guard abs(next - fontScale) > 0.001 else { return }
            fontGuard.record(previous: fontScale, at: t)
            fontScale = next
            onLocalChange?(.fontScale)
        case let .subtitlesBackdropChanged(value):
            guard value != backdrop else { return }
            backdropGuard.record(previous: backdrop, at: t)
            backdrop = value
            onLocalChange?(.backdrop)
        case let .subtitlesAlignmentChanged(value):
            guard value != alignment else { return }
            alignmentGuard.record(previous: alignment, at: t)
            alignment = value
            onLocalChange?(.alignment)
        case let .subtitlesOpacityChanged(value):
            let next = SubtitleConfig.clampOpacity(value)
            guard abs(next - opacity) > 0.001 else { return }
            opacityGuard.record(previous: opacity, at: t)
            opacity = next
            onLocalChange?(.opacity)
        case .subtitlesLockChanged(true):
            guard !locked else { return }
            lockedGuard.record(previous: false, at: t)
            locked = true
            barVisible = false
            toastUntil = t.addingTimeInterval(2.5)
            onLocalChange?(.lock)
        case .subtitlesLockChanged(false):
            guard locked else { return }
            lockedGuard.record(previous: true, at: t)
            locked = false
            unlockVisible = false
            toastUntil = nil
            onLocalChange?(.unlock)
        case let .setDisplay(value):
            applyLocalDisplay(value)
        case let .subtitlesMoved(displayId, x, y):
            var next = placement
            next.record(displayId: displayId, SubtitlePosition(x: x, y: y))
            setPlacementLocally(next)
        case let .subtitlesPositionReset(displayId, lastDisplayId):
            var next = placement
            next.positions.removeValue(forKey: displayId)
            next.lastDisplayId = lastDisplayId
            setPlacementLocally(next)
        default:
            break
        }
    }

    var canGrow: Bool { fontScale < SubtitleConfig.fontScaleRange.upperBound - 0.001 }
    var canShrink: Bool { fontScale > SubtitleConfig.fontScaleRange.lowerBound + 0.001 }

    private static func round2(_ value: Double) -> Double { (value * 100).rounded() / 100 }
}

@MainActor
final class SubtitleController {
    let model: SubtitleViewModel
    private let panel: SubtitlePanel
    private let host: SubtitleHostingView<SubtitleRootView>
    private(set) var isArmed = false
    private(set) var isShown = false
    var suppressedForFullscreen = false {
        didSet { if oldValue != suppressedForFullscreen { refreshContent() } }
    }
    private(set) var dragging = false
    private(set) var currentScreen: SubtitleScreen?
    private(set) var contentRect: CGRect = .null
    /// #10 方案 7: where the move hint row is drawn (the bar's place); part of the hover zone while it shows.
    private(set) var moveHintRect: CGRect = .null
    private(set) var barRect: CGRect = .null
    /// 第11条: the 解锁 capsule (screen coordinates) while it shows; `.null` otherwise.
    private(set) var unlockRect: CGRect = .null

    /// #9: the settings page holds a preview (no 5 s expiry) while this is true.
    private(set) var previewHeld = false
    /// Mac 多屏字幕 (capability `subtitleScreens`): this copy belongs to one display and is laid out only there, at
    /// that display's own saved position (a drag stays on it); nil = the single copy placed as before (lastDisplayId →
    /// preferredDisplayId → main, a drag may take it to another display).
    var pinnedDisplayId: UInt32? {
        didSet {
            guard pinnedDisplayId != oldValue else { return }
            frozenBarOffsetY = nil
            if isShown { relayout() }
            refreshContent()
        }
    }
    /// #10: the top island's display and the height to keep free below its menu bar (nil: no island).
    var islandReserve: (displayId: UInt32, height: CGFloat)? {
        didSet {
            guard oldValue?.displayId != islandReserve?.displayId || oldValue?.height != islandReserve?.height else { return }
            if isShown { relayout() }
        }
    }

    var revealDelay: TimeInterval = 0.15
    var hideDelay: TimeInterval = 1.0
    /// 第11条: how long the pointer rests on locked text before the 解锁 capsule shows.
    var unlockRevealDelay: TimeInterval = 0.5
    var fadeInDuration: TimeInterval = 0.2
    var screensProvider: () -> [SubtitleScreen] = SubtitleController.liveScreens
    var mainDisplayIdProvider: () -> UInt32? = { NSScreen.screens.first?.displayId }
    var mouseLocation: () -> CGPoint = { NSEvent.mouseLocation }
    /// N10: the clock of the click-vs-drag check on the text (tests drive it).
    var clickClock: () -> Date = Date.init
    /// N10: a press on the caption text, until it turns out to be a click (`subtitlesClicked`) or not.
    private var textClick = SubtitleClickTracker()
    /// Screen-size adaptation: the primary font base for a screen (tests pin it).
    var fontBaseProvider: (SubtitleScreen) -> CGFloat = { SubtitleLayout.primaryBase(screenSize: $0.frame.size) }

    var onAction: ((IslandAction) -> Void)?

    private var fade = SubtitleFade()
    private var monitors: [Any] = []
    private var showItem: DispatchWorkItem?
    private var unlockShowItem: DispatchWorkItem?
    private var disarmTimer: Timer?
    private var hideItem: DispatchWorkItem?
    private var deadlineItem: DispatchWorkItem?
    private var dragFinishItem: DispatchWorkItem?
    private var dragStartOrigin: CGPoint?
    /// While the hover bar is visible its height above the window bottom is
    /// frozen, so caption changes and A−/A+ never move it under the pointer.
    private var frozenBarOffsetY: CGFloat?
    private var observers: [NSObjectProtocol] = []
    private var loggedDisplays = false
    /// #10 方案 7: the move hint started in this helper run (Electron's moveHintSeen echo may still be in flight).
    private(set) var moveHintStarted = false
    private var moveHintUntil: Date?
    /// #10 方案 2: the centre guide line while a drag would snap (created on first use).
    private var snapGuide: SubtitleSnapGuide?
    private(set) var snapGuideRect: CGRect?
    var snapGuideVisible: Bool { snapGuideRect != nil }

    var panelIgnoresMouse: Bool { panel.ignoresMouseEvents }
    var panelAlpha: CGFloat { panel.alphaValue }
    var panelFrame: CGRect { panel.frame }
    var panelForTests: SubtitlePanel { panel }

    init() {
        model = SubtitleViewModel()
        let initial = CGRect(x: 0, y: 0, width: 600, height: SubtitleMetrics(fontScale: 1).windowHeight)
        panel = SubtitlePanel(contentRect: initial)
        host = SubtitleHostingView(rootView: SubtitleRootView(model: model, hooks: SubtitleRootView.Hooks()))
        host.sizingOptions = []
        host.wantsLayer = true
        host.layer?.backgroundColor = .clear
        panel.contentView = host
        panel.setFrame(initial, display: false)
        model.onAction = { [weak self] action in self?.onAction?(action) }
        model.onLocalChange = { [weak self] change in self?.handleLocalChange(change) }
        host.rootView = SubtitleRootView(model: model, hooks: SubtitleRootView.Hooks(
            dragBegan: { [weak self] in self?.dragBegan() },
            dragReturned: { [weak self] in self?.dragReturned() },
            reset: { [weak self] in self?.resetPosition() }
        ))
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.screenParametersChanged() } })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: panel, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.panelDidMove() } })
        // A Space switch (full-screen apps, auto-hidden Dock / menu bar) can change the visible frame without
        // didChangeScreenParameters.
        workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.activeSpaceChanged() } })
    }

    private var workspaceObservers: [NSObjectProtocol] = []

    static func liveScreens() -> [SubtitleScreen] {
        NSScreen.screens.compactMap { screen in
            screen.displayId.map { SubtitleScreen(id: $0, frame: screen.frame, visibleFrame: screen.visibleFrame) }
        }
    }

    // MARK: inputs

    /// `armed` = visible && the surface shows subtitles. A config with
    /// `preview` (only passed when the surface shows subtitles) starts the 5 s preview;
    /// `previewHeld` (#9, nil keeps it) shows the preview for as long as it stays true.
    func apply(armed: Bool, config: SubtitleConfig?, display: IslandDisplay?, previewHeld held: Bool? = nil,
               previewExtraCount: Int? = nil) {
        let extras = model.requestedExtraLines
        let delta = model.apply(config ?? SubtitleConfig(), display: display)
        let wasArmed = isArmed
        isArmed = armed
        model.armed = armed
        if let held {
            previewHeld = held
            let extraCount = held ? previewExtraCount : nil
            if model.previewExtraCount != extraCount { model.previewExtraCount = extraCount }
        }
        if armed, !wasArmed { loggedDisplays = false }
        if delta.preview, model.phase != .paused, !(model.visibleContent == .text && model.contentShowing) {
            model.previewUntil = model.now().addingTimeInterval(5)
        }
        // 第11条: locked subtitles keep the pointer monitors (hovering the text offers 解锁).
        if delta.locked { cancelHoverTimers(); setBarVisible(false, refresh: false) }
        let wasShown = isShown
        refreshContent(needsRelayout: delta.needsRelayout || delta.backdrop || model.requestedExtraLines != extras)
        if wasShown, isShown, delta.unlocked { startMonitors() }
    }

    /// 第41条: the captions were turned off (✕ on the hover bar, 关闭 / island-only from the settings) while a
    /// sample showed. The sample ends now even with the pointer still on the bar (a preview otherwise lasts as long
    /// as the bar is hovered), the bar goes and the copy hides unless it is armed.
    func cancelPreview() {
        guard model.previewUntil != nil || previewHeld || model.barVisible else { return }
        previewHeld = false
        let hadPreviewExtras = model.requestedExtraLines
        model.previewExtraCount = nil
        model.previewUntil = nil
        cancelHoverTimers()
        setBarVisible(false, refresh: false)
        refreshContent(needsRelayout: model.requestedExtraLines != hadPreviewExtras)
    }

    /// New label language: the paused / toast pills and the hover bar change size.
    func setLocale(_ locale: UILocale) {
        guard locale != model.locale else { return }
        model.locale = locale
        if isShown { relayout() }
        refreshContent()
    }

    func update(_ snapshot: CaptionSnapshot) {
        let barWidth = model.barTargetWidth
        let extras = model.requestedExtraLines
        let display = model.display
        model.apply(snapshot)
        // A meeting adds a microphone button. The display mode and extra languages also affect the window size.
        refreshContent(needsRelayout: abs(model.barTargetWidth - barWidth) > 0.5
                       || model.requestedExtraLines != extras || model.display != display)
    }

    // MARK: content / fade

    private func previewActive(at now: Date) -> Bool {
        if previewHeld { return true }
        guard let until = model.previewUntil else { return false }
        return now < until || model.barVisible || dragging
    }

    func refreshContent(needsRelayout: Bool = false) {
        relayoutIfScreenDrifted()
        let now = model.now()
        model.refreshLines()
        if let until = model.toastUntil, now >= until { model.toastUntil = nil }
        if model.previewUntil != nil, !previewActive(at: now) { model.previewUntil = nil }
        let phase = model.phase
        let lines = model.lines
        fade.note("\(phase)|\(model.display.rawValue)|\(lines?.signature ?? "")", at: now)

        let content: SubtitleVisibleContent
        if model.toastUntil != nil {
            content = .toast
        } else if phase == .paused {
            // 第9条: paused keeps the last caption on screen (with a small 已暂停 marker); the pill only
            // when there is nothing to keep.
            content = lines != nil ? .text : .paused
        } else if phase == .text, lines != nil {
            content = .text
        } else if previewActive(at: now) {
            content = .preview
        } else {
            content = .none
        }
        let pausedBadge = phase == .paused && content == .text
        // 第8条: while the bilingual hold keeps an older translated row up, the newer source-only row is still
        // streaming; the shown lines do not change, so the fade must not run until the hold switches rows.
        let holdPending = content == .text && model.linesSwitchAt.map { now < $0 } == true
        let showing: Bool
        switch content {
        case .toast, .paused, .preview: showing = true
        case .text: showing = fade.isShowing(at: now, hovering: model.barVisible || pausedBadge || holdPending)
        case .none: showing = false
        }
        let extras = model.requestedExtraLines
        if model.visibleContent != content { model.visibleContent = content }
        if model.contentShowing != showing { model.contentShowing = showing }
        if model.pausedBadge != pausedBadge { model.pausedBadge = pausedBadge }
        // 第11条: the 解锁 capsule only goes with locked text, the sample or the paused pill on screen.
        if model.unlockVisible, !(model.locked && showing && unlockableContent(content)) { setUnlockVisible(false) }
        updateMoveHint(content: content, showing: showing, now: now)
        scheduleDeadline(content: content, showing: showing, holdPending: holdPending, now: now)
        let wasShown = isShown
        updateShown()
        if wasShown, isShown, needsRelayout || model.requestedExtraLines != extras { relayout() }
        recomputeRects()
        updateInteractivity()
    }

    private func scheduleDeadline(content: SubtitleVisibleContent, showing: Bool, holdPending: Bool, now: Date) {
        deadlineItem?.cancel()
        deadlineItem = nil
        var deadlines: [Date] = []
        if content == .text, showing, !model.barVisible, !model.pausedBadge, !holdPending { deadlines.append(fade.deadline) }
        if let until = model.previewUntil, now < until { deadlines.append(until) }
        if let until = model.toastUntil { deadlines.append(until) }
        if model.moveHintVisible, let until = moveHintUntil, now < until { deadlines.append(until) }
        if let until = model.linesSwitchAt, now < until { deadlines.append(until) }
        guard let next = deadlines.min() else { return }
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.refreshContent() } }
        deadlineItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.01, next.timeIntervalSince(now) + 0.01), execute: item)
    }

    // MARK: show / hide

    private func updateShown() {
        let should = !suppressedForFullscreen && (isArmed || previewActive(at: model.now()))
        if should, !isShown {
            isShown = true
            relayout()
            if fadeInDuration > 0 {
                panel.alphaValue = 0
                panel.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = fadeInDuration
                    panel.animator().alphaValue = 1
                }
            } else {
                panel.alphaValue = 1
                panel.orderFrontRegardless()
            }
            startMonitors()
            logDisplaysOnce()
        } else if !should, isShown {
            isShown = false
            setSnapGuide(nil)
            setBarVisible(false, refresh: false)
            setUnlockVisible(false)
            stopMonitors()
            panel.ignoresMouseEvents = true
            syncDisarmTimer()
            panel.orderOut(nil)
        }
    }

    private func logDisplaysOnce() {
        guard isArmed, !loggedDisplays else { return }
        loggedDisplays = true
        let screens = screensProvider().map { "\($0.id)" }.joined(separator: ",")
        let preferred = model.preferredDisplayId.map(String.init) ?? "nil"
        let main = mainDisplayIdProvider().map(String.init) ?? "nil"
        Log.info("[subtitles] preferred=\(preferred) main=\(main) screens=[\(screens)] on=\(currentScreen.map { "\($0.id)" } ?? "nil")")
    }

    // MARK: layout

    private func screenParametersChanged() {
        frozenBarOffsetY = nil
        relayout()
        refreshContent()
    }

    private func activeSpaceChanged() {
        relayoutIfScreenDrifted()
        refreshContent()
    }

    /// The live screen's frame / visible frame moved by more than 1 pt since the last layout (Dock or menu
    /// bar auto-hide, a full-screen Space, a resolution change no notification reported): lay out again.
    /// Only while shown and not dragging (relayout re-resolves the display).
    @discardableResult
    func relayoutIfScreenDrifted() -> Bool {
        guard isShown, !dragging, let current = currentScreen else { return false }
        let live = screensProvider().first { $0.id == current.id }
        guard let live else {
            relayout()
            return true
        }
        guard Self.drifted(current.visibleFrame, live.visibleFrame) || Self.drifted(current.frame, live.frame) else { return false }
        frozenBarOffsetY = nil
        relayout()
        return true
    }

    private static func drifted(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) > 1 || abs(a.minY - b.minY) > 1 || abs(a.width - b.width) > 1 || abs(a.height - b.height) > 1
    }

    /// The display (and its saved position) this copy is laid out on: its own display while pinned, else the
    /// single copy's order (lastDisplayId → preferredDisplayId → main → first).
    private func resolveLayout(_ screens: [SubtitleScreen]) -> (screen: SubtitleScreen, position: SubtitlePosition?)? {
        if let pinnedDisplayId {
            return SubtitleLayout.resolve(screens: screens, placement: model.placement, pinnedDisplayId: pinnedDisplayId)
        }
        return SubtitleLayout.resolve(screens: screens, placement: model.placement,
                                      preferredDisplayId: model.preferredDisplayId, mainDisplayId: mainDisplayIdProvider())
    }

    /// The screen a drag over `point` lands on: a pinned copy stays on its own display (the drop is clamped into it).
    private func dropScreen(for point: CGPoint, in screens: [SubtitleScreen]) -> SubtitleScreen? {
        if let pinnedDisplayId { return screens.first { $0.id == pinnedDisplayId } }
        return SubtitleLayout.screen(containing: point, in: screens)
    }

    func relayout() {
        guard !dragging else { return }
        let screens = screensProvider()
        guard let resolved = resolveLayout(screens) else { return }
        let screen = resolved.screen, position = resolved.position
        let edge = position?.edgePin
        model.setLayout(screen: screen, fontBase: fontBaseProvider(screen), edge: edge)
        let metrics = model.metrics
        let anchor = SubtitleLayout.clampAnchor(
            position.map { SubtitleLayout.anchor($0, in: screen) } ?? SubtitleLayout.defaultAnchor(screen: screen),
            metrics: metrics, in: screen, barWidth: model.barTargetWidth, topInset: topInset(on: screen),
            edgePinned: edge, fraction: model.width.fraction
        )
        setFrame(anchor: anchor, screen: screen, metrics: metrics)
        setTopDocked(SubtitleLayout.isTopDocked(anchor, metrics: metrics, in: screen, topInset: topInset(on: screen)))
        currentScreen = screen
        recomputeRects()
        updateInteractivity()
    }

    private func setTopDocked(_ docked: Bool) {
        guard model.topDocked != docked else { return }
        frozenBarOffsetY = nil
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) { model.topDocked = docked }
    }

    private func topInset(on screen: SubtitleScreen) -> CGFloat {
        guard let reserve = islandReserve, reserve.displayId == screen.id else { return 0 }
        return reserve.height
    }

    private func setFrame(anchor: CGPoint, screen: SubtitleScreen, metrics: SubtitleMetrics) {
        let textWidth = SubtitleLayout.effectiveTextWidth(anchor: anchor, screen: screen, fraction: model.width.fraction,
                                                          primaryFontSize: metrics.columnFontSize)
        if abs(model.textWidth - textWidth) > 0.25 {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) { model.textWidth = textWidth }
        }
        let target = SubtitleLayout.windowFrame(anchor: anchor, size: SubtitleLayout.windowSize(metrics: metrics, textWidth: textWidth,
                                                                                                 barWidth: model.barTargetWidth))
        let current = panel.frame
        if abs(target.minX - current.minX) > 0.5 || abs(target.minY - current.minY) > 0.5
            || abs(target.width - current.width) > 0.5 || abs(target.height - current.height) > 0.5 {
            panel.setFrame(target, display: true, animate: false)
        }
    }

    /// Content and bar rects from the live frame, synchronously (hit testing never waits for SwiftUI).
    private func recomputeRects() {
        let size = SubtitleTextMeasurer.blockSize(content: model.visibleContent, lines: model.lines,
                                                  metrics: model.metrics, textWidth: model.textWidth, locale: model.locale,
                                                  display: model.display, fixedBackdrop: model.fixedBackdrop)
        let frame = panel.frame
        let anchor = SubtitleLayout.anchor(fromWindowFrame: frame)
        // Text and the styled preview follow the alignment; pills stay centred.
        let aligned = !model.fixedBackdrop && (model.visibleContent == .text || model.visibleContent == .preview)
        contentRect = model.contentShowing && size != .zero
            ? SubtitleLayout.contentRect(anchor: anchor, size: size, alignment: aligned ? model.effectiveAlignment : .center,
                                         textWidth: model.textWidth,
                                         topEdge: model.topDocked ? SubtitleLayout.topDockedContentTop(windowFrame: frame) : nil)
            : .null
        // The hint row sits where the bar would appear (SubtitleRootView.moveHintRow), so hovering it reveals the bar.
        moveHintRect = model.moveHintVisible && !model.barVisible && !model.locked && !contentRect.isNull
            ? SubtitleLayout.barRect(anchor: anchor, contentRect: contentRect, windowFrame: frame, barWidth: model.barTargetWidth)
            : .null
        if model.barVisible, !model.locked {
            let fresh = SubtitleLayout.barRect(anchor: anchor, contentRect: contentRect, windowFrame: frame, barWidth: model.barTargetWidth)
            let offset = SubtitleLayout.frozenBarOffset(frozenBarOffsetY, fresh: fresh, windowFrame: frame)
            frozenBarOffsetY = offset
            barRect = CGRect(x: fresh.minX, y: frame.minY + offset, width: fresh.width, height: fresh.height)
            if abs(model.barWidth - barRect.width) > 0.5 { model.barWidth = barRect.width }
            let inset = frame.maxY - barRect.maxY
            if abs(model.barTopInset - inset) > 0.25 {
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) { model.barTopInset = inset }
            }
        } else {
            barRect = .null
            frozenBarOffsetY = nil
        }
        if model.locked, model.unlockVisible, !contentRect.isNull {
            let slot = SubtitleLayout.barRect(anchor: anchor, contentRect: contentRect, windowFrame: frame, barWidth: model.barTargetWidth)
            unlockRect = SubtitleLayout.unlockRect(slot: slot, contentRect: contentRect, alignment: aligned ? model.effectiveAlignment : .center,
                                                   size: SubtitleTextMeasurer.unlockCapsuleSize(model.locale), windowFrame: frame)
            let local = SubtitleLayout.flippedLocalRect(unlockRect, windowFrame: frame)
            if model.unlockFrameLocal != local {
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) { model.unlockFrameLocal = local }
            }
        } else {
            unlockRect = .null
        }
        let interactive = model.locked ? unlockRect : barRect
        host.interactiveRectLocal = interactive.isNull ? .null : SubtitleLayout.flippedLocalRect(interactive, windowFrame: frame)
    }

    private func unlockableContent(_ content: SubtitleVisibleContent) -> Bool {
        content == .text || content == .paused || content == .preview
    }

    // MARK: hover

    private func zone() -> CGRect {
        guard model.contentShowing, !contentRect.isNull else { return .null }
        if model.barVisible, !barRect.isNull { return contentRect.union(barRect).insetBy(dx: -8, dy: -8) }
        // The move hint says 「拖这里」: hovering it must bring up the real ⠿ 移动 handle (which also ends the hint).
        if !moveHintRect.isNull { return contentRect.union(moveHintRect).insetBy(dx: -6, dy: -6) }
        return contentRect.insetBy(dx: -6, dy: -6)
    }

    /// 第11条: while locked, the text (and the 解锁 capsule once it shows) is the hover area.
    private func lockedZone() -> CGRect {
        guard model.contentShowing, !contentRect.isNull, unlockableContent(model.visibleContent) else { return .null }
        if model.unlockVisible, !unlockRect.isNull { return contentRect.union(unlockRect).insetBy(dx: -6, dy: -6) }
        return contentRect.insetBy(dx: -6, dy: -6)
    }

    func handleMouse(type: NSEvent.EventType) {
        trackTextClick(type: type)
        if type == .leftMouseUp, dragging { scheduleDragFinishCheck(after: 0.12) }
        if type == .leftMouseDragged, dragging { updateSnapGuide() }
        guard isShown else {
            updateInteractivity()
            return
        }
        if model.locked {
            handleLockedMouse()
            return
        }
        let p = mouseLocation()
        if type == .leftMouseDown { updateInteractivity(at: p) }
        if zone().contains(p) {
            hideItem?.cancel()
            hideItem = nil
            if !model.barVisible, showItem == nil {
                let item = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.showItem = nil
                        if self.isShown, !self.model.locked, self.zone().contains(self.mouseLocation()) { self.setBarVisible(true) }
                    }
                }
                showItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + revealDelay, execute: item)
            }
        } else {
            showItem?.cancel()
            showItem = nil
            if model.barVisible, hideItem == nil, !dragging {
                let item = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.hideItem = nil
                        guard !self.dragging, !self.zone().contains(self.mouseLocation()) else { return }
                        self.setBarVisible(false)
                    }
                }
                hideItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + hideDelay, execute: item)
            }
        }
        updateInteractivity(at: p)
    }

    /// N10: a plain click on the caption text (it stays click-through: the monitors only watch it) sends
    /// `subtitlesClicked`; Electron decides (it returns to a meeting whose window sits in the Dock). Never on the
    /// hover bar, while locked (click-through by choice), while the panel's own drag runs, or once the press moved
    /// more than SubtitleClickTracker.maxTravel or lasted longer than maxDuration (a drag still only drags).
    private func trackTextClick(type: NSEvent.EventType) {
        switch type {
        case .leftMouseDown:
            let p = mouseLocation()
            let onBar = !barRect.isNull && barRect.contains(p)
            let onText = isShown && !model.locked && !dragging && model.contentShowing && !contentRect.isNull
                && !onBar && contentRect.contains(p)
            textClick.down(at: p, time: clickClock(), onText: onText)
        case .leftMouseDragged:
            if dragging || model.locked || !isShown { textClick.cancel() } else { textClick.dragged(to: mouseLocation()) }
        case .leftMouseUp:
            let still = !dragging && !model.locked && isShown
            let clicked = textClick.up(at: mouseLocation(), time: clickClock())
            if clicked, still { onAction?(.subtitlesClicked) }
        default:
            break
        }
    }

    /// 第11条: resting on locked text for unlockRevealDelay shows the 解锁 capsule; it hides hideDelay after
    /// the pointer leaves the text and the capsule. The text itself stays click-through.
    private func handleLockedMouse() {
        let p = mouseLocation()
        if lockedZone().contains(p) {
            hideItem?.cancel()
            hideItem = nil
            if !model.unlockVisible, unlockShowItem == nil {
                let item = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.unlockShowItem = nil
                        if self.isShown, self.model.locked, self.lockedZone().contains(self.mouseLocation()) { self.setUnlockVisible(true) }
                    }
                }
                unlockShowItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + unlockRevealDelay, execute: item)
            }
        } else {
            unlockShowItem?.cancel()
            unlockShowItem = nil
            if model.unlockVisible, hideItem == nil {
                let item = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.hideItem = nil
                        guard !self.lockedZone().contains(self.mouseLocation()) else { return }
                        self.setUnlockVisible(false)
                    }
                }
                hideItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + hideDelay, execute: item)
            }
        }
        updateInteractivity(at: p)
    }

    private func setUnlockVisible(_ visible: Bool) {
        let value = visible && model.locked && isShown
        if !value {
            unlockShowItem?.cancel()
            unlockShowItem = nil
        }
        guard model.unlockVisible != value else { return }
        model.unlockVisible = value
        recomputeRects()
        updateInteractivity()
    }

    private func setBarVisible(_ visible: Bool, refresh: Bool = true) {
        let value = visible && !model.locked
        if model.barVisible != value { model.barVisible = value }
        if !value {
            frozenBarOffsetY = nil
            showItem?.cancel()
            showItem = nil
            hideItem?.cancel()
            hideItem = nil
            model.cancelStopConfirmation()
        }
        if refresh { refreshContent() }
    }

    /// Only the hover bar (locked: the 解锁 capsule) takes the mouse; text always passes clicks through.
    private func updateInteractivity(at point: CGPoint? = nil) {
        let p = point ?? mouseLocation()
        let ignore: Bool
        if dragging {
            ignore = false
        } else if !isShown {
            ignore = true
        } else if model.locked {
            ignore = !model.unlockVisible || unlockRect.isNull || !unlockRect.contains(p)
        } else {
            ignore = !model.barVisible || barRect.isNull || !barRect.contains(p)
        }
        if panel.ignoresMouseEvents != ignore { panel.ignoresMouseEvents = ignore }
        syncDisarmTimer()
    }

    /// 第17条: while the panel takes the mouse, re-check the pointer every 80 ms (no mouseMoved may arrive once
    /// it leaves the bar), so a stale armed panel never eats the next click. Default run-loop mode: it pauses
    /// while a drag or a button press tracks the mouse.
    private func syncDisarmTimer() {
        if panel.ignoresMouseEvents || !isShown {
            disarmTimer?.invalidate()
            disarmTimer = nil
            return
        }
        guard disarmTimer == nil else { return }
        let timer = Timer(timeInterval: IslandController.disarmCheckInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateInteractivity() }
        }
        RunLoop.main.add(timer, forMode: .default)
        disarmTimer = timer
    }

    var disarmTimerRunningForTests: Bool { disarmTimer != nil }

    private func startMonitors() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handleMouse(type: event.type) }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handleMouse(type: event.type) }
            return event
        }) { monitors.append(local) }
    }

    private func stopMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        cancelHoverTimers()
    }

    private func cancelHoverTimers() {
        showItem?.cancel()
        showItem = nil
        hideItem?.cancel()
        hideItem = nil
        unlockShowItem?.cancel()
        unlockShowItem = nil
    }

    // MARK: local changes

    private func handleLocalChange(_ change: SubtitleLocalChange) {
        switch change {
        case .fontScale:
            relayout()
            refreshContent()
        case .lock:
            // The monitors keep running: hovering the locked text offers 解锁 (第11条).
            cancelHoverTimers()
            refreshContent()
            panel.ignoresMouseEvents = true
        case .unlock:
            // Back to the normal hover. The click came from the capsule in the bar's place: the bar comes up
            // right there (the pointer is on it); otherwise the usual hover rule decides.
            let onCapsule = !unlockRect.isNull && unlockRect.insetBy(dx: -6, dy: -6).contains(mouseLocation())
            cancelHoverTimers()
            relayout()
            refreshContent()
            if onCapsule, isShown { setBarVisible(true) }
            handleMouse(type: .mouseMoved)
        case .display, .backdrop:
            refreshContent(needsRelayout: true)
        case .alignment, .opacity:
            refreshContent()
        }
    }

    // MARK: drag / reset

    func dragBegan() {
        dragStartOrigin = panel.frame.origin
        dragging = true
        textClick.cancel()
        dragFinishItem?.cancel()
        hideItem?.cancel()
        hideItem = nil
        // Found the handle: the move hint has done its job.
        if model.moveHintVisible { endMoveHint() }
        updateInteractivity()
    }

    // MARK: #10 方案 2: centre guide line

    /// While dragging (once the panel has really moved): the guide shows when a drop here would snap to the centre.
    private func updateSnapGuide() {
        guard dragging, isShown else { return setSnapGuide(nil) }
        let start = dragStartOrigin ?? panel.frame.origin
        guard hypot(panel.frame.origin.x - start.x, panel.frame.origin.y - start.y) >= 2 else { return setSnapGuide(nil) }
        let raw = SubtitleLayout.anchor(fromWindowFrame: panel.frame)
        guard let screen = dropScreen(for: raw, in: screensProvider()),
              pinnedDisplayId == nil || screen.frame.contains(raw),
              SubtitleLayout.snapsToCentre(raw, in: screen) else { return setSnapGuide(nil) }
        setSnapGuide(SubtitleLayout.centreGuideRect(in: screen))
    }

    private func setSnapGuide(_ rect: CGRect?) {
        guard rect != snapGuideRect else { return }
        snapGuideRect = rect
        if let rect {
            let guide = snapGuide ?? SubtitleSnapGuide()
            snapGuide = guide
            guide.show(rect, below: panel)
        } else {
            snapGuide?.hide()
        }
    }

    // MARK: #10 方案 7: one-time move hint

    /// Starts the hint once (Electron allowed it; only while the settings page or a style preview shows the
    /// subtitles, README §3 #10 方案 7 — never at the start of a live session; text or the sample on screen, no bar,
    /// not locked, not dragging) and reports it; ends it after moveHintDuration, when the text fades out (nothing
    /// left to drag), on hover (the bar shows the real handle), a drag, locking or hiding. It never opens the bar
    /// and never takes clicks; its row is part of the hover zone.
    private func updateMoveHint(content: SubtitleVisibleContent, showing: Bool, now: Date) {
        let onScreen = !suppressedForFullscreen && (isArmed || previewActive(at: now))
        if model.moveHintVisible {
            let expired = moveHintUntil.map { now >= $0 } ?? true
            if expired || !onScreen || !showing || model.locked || model.barVisible || model.pausedBadge || dragging { endMoveHint() }
            return
        }
        guard onScreen, model.moveHintAllowed, !moveHintStarted, previewActive(at: now), showing,
              content == .text || content == .preview,
              !model.locked, !model.barVisible, !model.pausedBadge, !dragging else { return }
        moveHintStarted = true
        moveHintUntil = now.addingTimeInterval(SubtitleLayout.moveHintDuration)
        model.moveHintVisible = true
        onAction?(.subtitlesMoveHintSeen)
    }

    private func endMoveHint() {
        moveHintUntil = nil
        moveHintRect = .null
        if model.moveHintVisible { model.moveHintVisible = false }
    }

    func dragReturned() {
        guard dragging else { return }
        if NSEvent.pressedMouseButtons & 1 == 0 { finishDrag() } else { scheduleDragFinishCheck() }
    }

    private func panelDidMove() {
        guard dragging else { return }
        updateSnapGuide()
        scheduleDragFinishCheck()
    }

    /// The window-server drag may outlive performDrag(with:): finish 300 ms
    /// after the last move once the button is up, or on the next leftMouseUp.
    private func scheduleDragFinishCheck(after delay: TimeInterval = 0.3) {
        dragFinishItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.dragging else { return }
                if NSEvent.pressedMouseButtons & 1 == 0 { self.finishDrag() } else { self.scheduleDragFinishCheck() }
            }
        }
        dragFinishItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func finishDrag() {
        guard dragging else { return }
        setSnapGuide(nil)
        dragFinishItem?.cancel()
        dragFinishItem = nil
        let start = dragStartOrigin ?? panel.frame.origin
        dragStartOrigin = nil
        let origin = panel.frame.origin
        guard hypot(origin.x - start.x, origin.y - start.y) >= 2 else {
            dragging = false
            updateInteractivity()
            return
        }
        let screens = screensProvider()
        let raw = SubtitleLayout.anchor(fromWindowFrame: panel.frame)
        guard let screen = dropScreen(for: raw, in: screens) else {
            dragging = false
            updateInteractivity()
            return
        }
        // The pin before the drag: only a column already pinned to an edge stays pinned within the drift band.
        let wasPinned = model.edgePinned
        // Screen-size adaptation: the drop screen's font base (and line trim) applies from the drop on.
        model.setLayout(screen: screen, fontBase: fontBaseProvider(screen), edge: nil)
        let metrics = model.metrics
        let inset = topInset(on: screen), fraction = model.width.fraction
        // #10 方案 2: a drop near the vertical centre line snaps onto it.
        let dropped = SubtitleLayout.clampAnchor(SubtitleLayout.snappedToCentre(raw, in: screen), metrics: metrics, in: screen,
                                                 barWidth: model.barTargetWidth, topInset: inset)
        // Edge sentinels (top / bottom / left / right) are saved as such and laid out like relayout does, so a
        // drop just below the top snaps there now and stays docked when the window size changes later.
        let position = SubtitleLayout.persistedPosition(anchor: dropped, metrics: metrics, in: screen, barWidth: model.barTargetWidth,
                                                        topInset: inset, pinnedEdge: wasPinned, fraction: fraction)
        let edge = position.edgePin
        model.setLayout(screen: screen, fontBase: fontBaseProvider(screen), edge: edge)
        let anchor = SubtitleLayout.clampAnchor(SubtitleLayout.anchor(position, in: screen), metrics: metrics, in: screen,
                                                barWidth: model.barTargetWidth, topInset: inset, edgePinned: edge, fraction: fraction)
        setFrame(anchor: anchor, screen: screen, metrics: metrics)
        setTopDocked(SubtitleLayout.isTopDocked(anchor, metrics: metrics, in: screen, topInset: inset))
        currentScreen = screen
        var placement = model.placement
        placement.record(displayId: screen.id, position)
        model.setPlacementLocally(placement)
        dragging = false
        onAction?(.subtitlesMoved(displayId: screen.id, x: position.x, y: position.y))
        refreshContent()
    }

    /// Double-click on ⠿ (D9): default anchor on the same display.
    func resetPosition() {
        if dragging {
            // performDrag(with:) returns while the button is still down, so the
            // first press of a quick double-click is still "dragging" here.
            // A drag that has not moved the panel is that press: end it.
            let start = dragStartOrigin ?? panel.frame.origin
            guard hypot(panel.frame.origin.x - start.x, panel.frame.origin.y - start.y) < 2 else { return }
            dragFinishItem?.cancel()
            dragFinishItem = nil
            dragStartOrigin = nil
            dragging = false
            setSnapGuide(nil)
        }
        frozenBarOffsetY = nil
        let screens = screensProvider()
        guard let id = currentScreen?.id ?? resolveLayout(screens)?.screen.id else { return }
        let fallback = SubtitleLayout.fallbackDisplayId(screens: screens, preferredDisplayId: model.preferredDisplayId,
                                                        mainDisplayId: mainDisplayIdProvider())
        var placement = model.placement
        placement.reset(displayId: id, keepDisplay: id != fallback)
        model.setPlacementLocally(placement)
        onAction?(.subtitlesPositionReset(displayId: id, lastDisplayId: placement.lastDisplayId))
        relayout()
        refreshContent()
    }

    // MARK: Mac 多屏字幕

    /// Another copy made a user change (decision M3-A): applied here too, not emitted again.
    func applyMirrored(_ action: IslandAction) {
        model.mirror(action)
    }

    /// Another copy showed the one-time move hint: it shows once in all, never again on this copy.
    func noteMoveHintShownElsewhere() {
        moveHintStarted = true
        if model.moveHintVisible { endMoveHint() }
    }

    /// The copy's display left the set (unplugged, unticked): hidden, monitors and observers released. Not used again.
    func dispose() {
        isArmed = false
        model.armed = false
        previewHeld = false
        model.previewUntil = nil
        model.toastUntil = nil
        deadlineItem?.cancel()
        deadlineItem = nil
        dragFinishItem?.cancel()
        dragFinishItem = nil
        showItem?.cancel()
        showItem = nil
        unlockShowItem?.cancel()
        unlockShowItem = nil
        hideItem?.cancel()
        hideItem = nil
        dragging = false
        if isShown {
            isShown = false
            setSnapGuide(nil)
            setBarVisible(false, refresh: false)
            setUnlockVisible(false)
            stopMonitors()
            panel.ignoresMouseEvents = true
            syncDisarmTimer()
            panel.orderOut(nil)
        }
        stopMonitors()
        disarmTimer?.invalidate()
        disarmTimer = nil
        snapGuide?.hide()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        workspaceObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        workspaceObservers.removeAll()
        onAction = nil
    }

    /// island-demo `--bar`: shows the hover bar without a pointer (screenshots / QA).
    func revealBarForDemo() {
        guard isShown, !model.locked else { return }
        setBarVisible(true)
    }

    /// island-demo `--show-unlock`: shows the 解锁 capsule of locked subtitles without a pointer (第11条 QA).
    func revealUnlockForDemo() {
        guard isShown, model.locked else { return }
        setUnlockVisible(true)
    }

    /// Tests: event monitors, notification observers and the disarm timer still registered (0 after dispose()).
    var liveRegistrationsForTests: Int { monitors.count + observers.count + workspaceObservers.count + (disarmTimer == nil ? 0 : 1) }
    func dragBeganForTests() { dragBegan() }
    /// Tests: a drag step (the window-server move notifications are not driven headless).
    func dragMovedForTests() { updateSnapGuide() }
    func dragReturnedForTests() { dragReturned() }
}

/// #10 方案 2: a thin vertical line on the screen's centre while a drag of the subtitles would snap onto it.
/// Click-through, never key, below the subtitle panel; visible in screen shares like the subtitles.
final class SubtitleSnapGuide: NSPanel {
    init() {
        super.init(contentRect: CGRect(x: 0, y: 0, width: SubtitleLayout.centreGuideWidth, height: 10),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .statusBar
        isOpaque = false
        backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.85)
        hasShadow = true
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isExcludedFromWindowsMenu = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(_ rect: CGRect, below panel: NSWindow) {
        setFrame(rect, display: true)
        if panel.isVisible { order(.below, relativeTo: panel.windowNumber) } else { orderFrontRegardless() }
    }

    func hide() { orderOut(nil) }
}

extension NSScreen {
    /// CGDirectDisplayID (Electron's macOS Display.id).
    var displayId: UInt32? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
