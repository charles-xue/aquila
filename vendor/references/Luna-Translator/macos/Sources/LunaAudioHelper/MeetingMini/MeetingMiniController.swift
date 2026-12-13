// 第21条 最小化会议 → 会议小窗 (capability `meetingMini`): a small floating card for a live meeting whose main
// window is away (Dock / hidden). Rules, view model and geometry are pure (LunaAudioCore MeetingMini.swift);
// this file owns the window, the drag and the clicks. Main thread only (CaptionSurfaceCoordinator feeds it).

import AppKit
import Combine
import LunaAudioCore
import SwiftUI

@MainActor
final class MeetingMiniModel: ObservableObject {
    @Published private(set) var snapshot = CaptionSnapshot.empty
    @Published private(set) var receivedAt = Date()
    @Published private(set) var speech = MeetingMiniSpeech()
    @Published var locale: UILocale = .zhHans

    var now: () -> Date = Date.init
    /// The card's controls (wired by MeetingMiniController).
    var onMic: (() -> Void)?
    var onLeave: (() -> Void)?
    var onReturn: (() -> Void)?
    var onPressBegan: ((CGPoint) -> Void)?
    var onPressMoved: ((CGPoint) -> Void)?
    var onPressEnded: (() -> Void)?

    func apply(_ next: CaptionSnapshot) {
        snapshot = next
        receivedAt = now()
        speech.observe(next, now: receivedAt)
    }

    func viewModel(at date: Date) -> MeetingMiniViewModel? {
        MeetingMiniViewModel.make(snapshot: snapshot, receivedAt: receivedAt, now: date,
                                  speaking: speech.isSpeaking(now: date), locale: locale)
    }
}

@MainActor
final class MeetingMiniController {
    let model = MeetingMiniModel()
    private(set) var panel: MeetingMiniPanel?
    /// island.config.meetingMini.enabled (Electron sends it only to a helper with the capability).
    private(set) var enabled = false
    /// island.config.mainWindowAway (N10): the main window is in the Dock / hidden during a live session.
    private(set) var mainWindowAway = false
    /// Saved per-display positions (Electron's copy, updated locally on every drag).
    private(set) var placement = SubtitlePlacement()
    /// The main window's display (island.config.subtitles.preferredDisplayId): the default display.
    private(set) var preferredDisplayId: UInt32?
    /// 第22条 island.config.placement: an island at 右上 moves the card's default spot to the top-left.
    private(set) var islandPlacement: IslandPlacement?
    /// The card's frame in screen coordinates (mirrors the panel's while shown).
    private(set) var frame: CGRect = .zero
    private(set) var isVisible = false
    private var press: (mouse: CGPoint, origin: CGPoint, moved: Bool)?

    var onAction: ((IslandAction) -> Void)?
    /// Displays the card may use (test hook; NSScreen.screens in the app).
    var screens: () -> [MeetingMiniScreen] = {
        NSScreen.screens.compactMap { screen in screen.displayId.map { MeetingMiniScreen(id: $0, visibleFrame: screen.visibleFrame) } }
    }
    /// false in tests that only check the rules (no window is created).
    var createsPanel = true

    init() {
        model.onMic = { [weak self] in self?.tapMic() }
        model.onLeave = { [weak self] in self?.tapLeave() }
        model.onReturn = { [weak self] in self?.tapReturn() }
        model.onPressBegan = { [weak self] in self?.pressBegan(mouse: $0) }
        model.onPressMoved = { [weak self] in self?.pressMoved(mouse: $0) }
        model.onPressEnded = { [weak self] in self?.pressEnded() }
    }

    // MARK: state from Electron

    /// island.config: the fields this card uses (each nil keeps the current value).
    func apply(_ config: IslandConfig, preferredDisplayId: UInt32?) {
        if let away = config.mainWindowAway { mainWindowAway = away }
        if let mini = config.meetingMini {
            enabled = mini.enabled
            placement = mini.placement
        }
        if let locale = config.locale { model.locale = locale }
        if let placement = config.placement { islandPlacement = placement }
        if let preferredDisplayId { self.preferredDisplayId = preferredDisplayId }
        sync()
    }

    func update(_ snapshot: CaptionSnapshot) {
        model.apply(snapshot)
        sync()
    }

    /// Shown while the meeting is live and its window away; placed on every show (a drag while shown stays).
    private func sync() {
        let show = MeetingMiniVisibility.shouldShow(enabled: enabled, mainWindowAway: mainWindowAway, snapshot: model.snapshot)
        if show, !isVisible {
            guard let placed = MeetingMiniLayout.frame(placement: placement, preferredDisplayId: preferredDisplayId,
                                                       screens: screens(), islandPlacement: islandPlacement) else { return }
            frame = placed.frame
            isVisible = true
            if createsPanel {
                let panel = ensurePanel()
                panel.setFrame(frame, display: false)
                panel.orderFrontRegardless()
            }
        } else if !show, isVisible {
            isVisible = false
            press = nil
            panel?.orderOut(nil)
        }
    }

    private func ensurePanel() -> MeetingMiniPanel {
        if let panel { return panel }
        let created = MeetingMiniPanel(contentRect: CGRect(origin: .zero, size: MeetingMiniLayout.size))
        created.contentView = MeetingMiniHostingView(rootView: MeetingMiniView(model: model))
        panel = created
        // A display unplugged or rearranged (or its menu bar / Dock changed) while the card is up: keep it on screen.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.screensChanged() } }
        return created
    }

    private var screenObserver: NSObjectProtocol?

    /// The displays changed while shown: the card moves into the visible frame of the display under it (else the
    /// nearest one). Its saved spot is untouched (only a drag saves).
    func screensChanged() {
        guard isVisible, press == nil,
              let screen = MeetingMiniLayout.screen(for: frame, screens: screens()) else { return }
        let origin = MeetingMiniLayout.clamp(frame.origin, in: screen.visibleFrame)
        if origin != frame.origin { setFrame(CGRect(origin: origin, size: MeetingMiniLayout.size)) }
    }

    // MARK: clicks and drag

    /// The microphone: pause / resume (the page maps them through desktopMeetingIslandCommand; 全体禁言 → 举手).
    func tapMic() {
        guard isVisible, let action = model.viewModel(at: model.now())?.micAction else { return }
        onAction?(action)
    }

    /// 离开: Electron brings the window back and the page opens its leave confirmation (never a silent leave).
    func tapLeave() {
        guard isVisible else { return }
        onAction?(.stop)
    }

    /// 返回会议 (VoiceOver's press on the card; a mouse click goes through pressEnded).
    func tapReturn() {
        guard isVisible else { return }
        onAction?(.openMain)
    }

    func pressBegan(mouse: CGPoint) {
        guard isVisible else { return }
        press = (mouse, frame.origin, false)
    }

    func pressMoved(mouse: CGPoint) {
        guard isVisible else { return }
        // The gesture's first change is the press itself (SwiftUI reports mouse-down as a zero-length drag).
        guard var current = press else {
            pressBegan(mouse: mouse)
            return
        }
        let dx = mouse.x - current.mouse.x, dy = mouse.y - current.mouse.y
        if !current.moved, hypot(dx, dy) < MeetingMiniLayout.dragThreshold { return }
        current.moved = true
        press = current
        var next = CGRect(origin: CGPoint(x: current.origin.x + dx, y: current.origin.y + dy), size: MeetingMiniLayout.size)
        if let screen = MeetingMiniLayout.screen(for: next, screens: screens()) {
            next.origin = MeetingMiniLayout.clamp(next.origin, in: screen.visibleFrame)
        }
        setFrame(next)
    }

    /// A press without a drag = 返回会议; the end of a drag saves the spot on the display under the card.
    func pressEnded() {
        guard isVisible, let ended = press else { return }
        press = nil
        guard ended.moved else {
            onAction?(.openMain)
            return
        }
        guard let screen = MeetingMiniLayout.screen(for: frame, screens: screens()) else { return }
        var settled = frame
        settled.origin = MeetingMiniLayout.clamp(frame.origin, in: screen.visibleFrame)
        setFrame(settled)
        let position = MeetingMiniLayout.position(for: settled.origin, in: screen.visibleFrame)
        placement.record(displayId: screen.id, position)
        onAction?(.meetingMiniMoved(displayId: screen.id, x: position.x, y: position.y))
    }

    private func setFrame(_ next: CGRect) {
        frame = next
        panel?.setFrameOrigin(next.origin)
    }
}
