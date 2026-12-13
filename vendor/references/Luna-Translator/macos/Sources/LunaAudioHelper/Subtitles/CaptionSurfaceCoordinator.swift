// Fans island.config / island.update out to the top island and the bottom
// subtitles according to the caption surface (island | subtitles | both) and
// captionsOff (第10条: nothing anywhere). Main thread only; IslandHost wraps it
// for the socket thread.
// Mac 多屏字幕 (capability subtitleScreens): with `subtitles.screens` the bottom subtitles show one copy per chosen
// display. `subtitles` is the copy on the first chosen display (the only copy without a choice, placed as before);
// `extraSubtitles` are the others. Every copy shares style preferences and keeps its own
// layout (screen, font base, anchor, edge, top-docked, snap guide, drag) at its display's own saved position; a user
// change on any copy's hover bar is mirrored to the others and reported to Electron once (decisions M2-A / M3-A).

import AppKit
import LunaAudioCore

@MainActor
final class CaptionSurfaceCoordinator {
    let island: IslandController
    /// 第21条 (capability meetingMini): the meeting mini window while the main window is away. No captions.
    let meetingMini = MeetingMiniController()
    /// Created lazily, the first time subtitles are armed or previewed. Mac 多屏字幕: the copy on the first chosen display.
    private(set) var subtitles: SubtitleController?
    /// Mac 多屏字幕: the copies on the other chosen displays, in display order (menu-bar display first).
    private(set) var extraSubtitles: [(displayId: UInt32, controller: SubtitleController)] = []
    /// Every bottom-subtitle copy, `subtitles` first.
    var subtitleCopies: [SubtitleController] { (subtitles.map { [$0] } ?? []) + extraSubtitles.map(\.controller) }
    /// Mac 多屏字幕: the connected displays with their CGDisplay UUIDs (tests pin it); read only while a choice was sent.
    var subtitleScreensProvider: () -> [ScreenDescriptor] = { IslandScreens.live().map(\.descriptor) }
    private var screenObserver: NSObjectProtocol?
    private(set) var surface: CaptionSurface = .island
    private(set) var visible = false
    /// #9 (capability captionPreviewHold): the settings page holds a sample on every surface shown.
    private(set) var previewHold = false
    private var subtitlePreviewExtraCount: Int?
    /// 第10条: no floating captions anywhere (the surface stays the position the user picked).
    private(set) var captionsOff = false
    private var surfaceGuard = EchoGuard<CaptionSurface>()
    private var captionsOffGuard = EchoGuard<Bool>()
    /// 第21条: the newest config with the newest surface / captionsOff Electron sent (display and subtitles
    /// left out), re-applied once after a value was dropped by the echo rule.
    private var lastConfig: IslandConfig?
    private var reapplyItem: DispatchWorkItem?
    /// When the pending re-apply fires (nil: none pending).
    private(set) var reapplyAt: Date?
    /// #6: 隐藏顶部悬浮窗 hid the island here; for 1.5 s a config still in flight cannot show it again.
    private var islandHiddenAt: Date?
    private var lastSnapshot = CaptionSnapshot.empty
    private var fullscreenSessionId = ""
    private var exitedFullscreen: Set<String> = []
    private var fullscreenPanels: [String: FullscreenCaptionPanel] = [:]
    /// Merged subtitle settings (never carries `preview`).
    private var lastSubtitleConfig: SubtitleConfig?
    private var lastIslandConfig: IslandConfig?
    /// Label language (island.config `locale`), kept for subtitle controllers created later.
    private(set) var locale: UILocale = .zhHans

    var now: () -> Date = Date.init
    var onAction: ((IslandAction) -> Void)?
    var onFullscreenExit: ((String, String) -> Void)?
    /// Test hook: applied to a newly created subtitle controller.
    var configureSubtitles: ((SubtitleController) -> Void)?

    init(island: IslandController? = nil) {
        let island = island ?? IslandController()
        self.island = island
        island.onAction = { [weak self] action in self?.handleIslandAction(action) }
        // A pinned island stays open: the top-docked subtitles keep clear of its opened height.
        island.onOpenStateChanged = { [weak self] in self?.syncIslandReserve() }
        // Its screen changed (display, resolution, menu bar shown / hidden in a Space): so does the reserve.
        island.onScreenChanged = { [weak self] in self?.syncIslandReserve() }
        meetingMini.onAction = { [weak self] action in self?.onAction?(action) }
        // Mac 多屏字幕: a chosen display plugged in / out adds / removes its copy (each copy relayouts itself).
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.screensChanged() } }
    }

    /// #4 watchdog: something is on screen.
    var anySurfaceVisible: Bool {
        island.isVisible || subtitleCopies.contains(where: \.isShown) || !fullscreenPanels.isEmpty || meetingMini.isVisible
    }

    private var islandLocallyHidden: Bool {
        guard let at = islandHiddenAt else { return false }
        if now().timeIntervalSince(at) < EchoGuard<Bool>.window { return true }
        islandHiddenAt = nil
        return false
    }

    /// visible && the surface shows the island (unless just hidden here), or a held preview on it; never
    /// while the captions are off.
    private var islandShouldShow: Bool {
        guard surface.showsIsland, !captionsOff else { return false }
        return (visible && !islandLocallyHidden) || previewHold
    }

    private var subtitlesShown: Bool { surface.showsSubtitles && !captionsOff }
    private var subtitlesArmed: Bool { visible && subtitlesShown }
    private var subtitlesHeld: Bool { previewHold && subtitlesShown }

    func apply(_ config: IslandConfig) {
        cancelReapply()
        visible = config.visible
        // 第21条: independent of the caption surfaces (shown with captions off, the island hidden or auto-hidden).
        meetingMini.apply(config, preferredDisplayId: config.subtitles?.preferredDisplayId)
        // Echo rule: a value from before a local ✕ / 改用底部字幕 is dropped for 1.5 s; the echo of the local
        // value confirms it at once (第21条).
        var dropped: Date?
        if let incoming = config.surface, surfaceGuard.observe(incoming, current: surface, now: now(), dropped: &dropped) {
            surface = incoming
        }
        if let incoming = config.effectiveCaptionsOff,
           captionsOffGuard.observe(incoming, current: captionsOff, now: now(), dropped: &dropped) {
            captionsOff = incoming
        }
        var remembered = config
        remembered.display = nil
        remembered.subtitles = nil
        remembered.surface = config.surface ?? lastConfig?.surface
        remembered.captionsOff = config.effectiveCaptionsOff ?? lastConfig?.captionsOff
        lastConfig = remembered
        if let hold = config.previewHold {
            previewHold = hold
            subtitlePreviewExtraCount = hold ? config.subtitlePreviewExtraCount : nil
        }
        if let incoming = config.subtitles { lastSubtitleConfig = Self.merge(lastSubtitleConfig, incoming) }
        // N5: the bilingual hold also drives the island strip (same rule as the bottom subtitles).
        if let hold = config.subtitles?.bilingualHold { island.model.setBilingualHold(hold) }
        if let equal = config.subtitles?.equalTranslationSize, island.model.equalTranslationSize != equal {
            island.model.equalTranslationSize = equal
        }
        if let color = config.subtitles?.textColor, island.model.textColor != color {
            island.model.textColor = color
        }
        if let incoming = config.locale, incoming != locale {
            locale = incoming
            for copy in subtitleCopies { copy.setLocale(incoming) }
        }
        var islandConfig = config
        islandConfig.surface = nil
        islandConfig.subtitles = nil
        lastIslandConfig = islandConfig
        island.model.echoDropDeadline = nil
        applyIsland(islandConfig)
        if let deadline = island.model.echoDropDeadline { dropped = max(dropped ?? deadline, deadline) }

        let preview = config.subtitles?.preview == true && subtitlesShown
        if subtitlesArmed || preview || subtitlesHeld || subtitles != nil {
            var subtitleConfig = lastSubtitleConfig ?? SubtitleConfig()
            subtitleConfig.preview = preview
            ensureSubtitles()
            syncSubtitleCopies()
            refreshScreenPresentations()
            for target in subtitleCopies {
                target.model.echoDropDeadline = nil
                target.apply(armed: subtitlesArmed, config: subtitleConfig, display: config.display, previewHeld: subtitlesHeld,
                             previewExtraCount: subtitlePreviewExtraCount)
                if let deadline = target.model.echoDropDeadline { dropped = max(dropped ?? deadline, deadline) }
            }
        }
        cancelSubtitlePreviewsIfOff()
        syncIslandReserve()
        if let dropped { scheduleReapply(at: dropped.addingTimeInterval(0.05)) }
    }

    /// 第41条: with the bottom subtitles off (✕, captions off, island only) no copy keeps a sample on screen, even
    /// while the pointer still rests on its hover bar.
    private func cancelSubtitlePreviewsIfOff() {
        guard !subtitlesShown else { return }
        for copy in subtitleCopies { copy.cancelPreview() }
    }

    // MARK: 第21条 re-apply

    /// A value was dropped as a stale echo: once the window is over, Electron's newest state (the merged
    /// config) applies again, so a dropped config can never leave the helper out of sync for good.
    /// Never replays `preview` (the merge strips it) or `display` (it has its own local-pick rule).
    private func scheduleReapply(at date: Date) {
        reapplyItem?.cancel()
        reapplyAt = date
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.reapplyLastConfig() } }
        reapplyItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.01, date.timeIntervalSince(now())), execute: item)
    }

    private func cancelReapply() {
        reapplyItem?.cancel()
        reapplyItem = nil
        reapplyAt = nil
    }

    func reapplyLastConfig() {
        reapplyItem = nil
        reapplyAt = nil
        guard var config = lastConfig else { return }
        config.display = nil
        config.subtitles = lastSubtitleConfig
        apply(config)
    }

    /// Island visibility, the held preview and the menu entries from the current state.
    private func applyIsland(_ base: IslandConfig) {
        var config = base
        config.visible = islandShouldShow
        config.previewHold = previewHold && surface.showsIsland && !captionsOff
        island.offersUseSubtitles = surface != .subtitles
        island.apply(config)
    }

    func update(_ snapshot: CaptionSnapshot) {
        lastSnapshot = snapshot
        island.update(SubtitleScreenOverride.project(snapshot, language: nil))
        meetingMini.update(snapshot)
        if !snapshot.sessionId.isEmpty, snapshot.sessionId != fullscreenSessionId {
            fullscreenSessionId = snapshot.sessionId
            exitedFullscreen.removeAll()
        }
        refreshScreenPresentations()
    }

    @discardableResult
    func ensureSubtitles() -> SubtitleController {
        if let subtitles { return subtitles }
        let created = SubtitleController()
        configureSubtitles?(created)
        created.onAction = { [weak self, weak created] action in self?.handleSubtitleAction(action, from: created) }
        subtitles = created
        created.model.locale = locale
        created.model.apply(lastSnapshot)
        created.model.display = island.model.display
        if let lastSubtitleConfig {
            var seed = lastSubtitleConfig
            seed.preview = false
            created.apply(armed: false, config: seed, display: nil)
        }
        return created
    }

    /// #10: a top-docked subtitle stays below a visible island on the island's screen. Mac 多屏字幕: every copy gets
    /// the reserve; only the copy on the island's display keeps clear of it (SubtitleController.topInset(on:)).
    private func syncIslandReserve() {
        let reserve = island.subtitleTopReserve
        for copy in subtitleCopies where copy.islandReserve?.displayId != reserve?.displayId || copy.islandReserve?.height != reserve?.height {
            copy.islandReserve = reserve
        }
    }

    // MARK: Mac 多屏字幕

    /// The displays with a copy (nil: one copy placed as before) for the newest `subtitles.screens`.
    var subtitleDisplayIds: [UInt32]? {
        guard let selection = lastSubtitleConfig?.screens else { return nil }
        return SubtitleScreenSet.resolve(selection, screens: subtitleScreensProvider())
    }

    private func screensChanged() {
        guard subtitles != nil, lastSubtitleConfig?.screens != nil else { return }
        syncSubtitleCopies()
        refreshScreenPresentations()
    }

    /// Pins `subtitles` to the first chosen display and gives every other chosen, connected display its own copy
    /// (created like `subtitles`, seeded with its current state); copies whose display left the set are disposed.
    /// Without a choice (or with none of the chosen displays connected) only `subtitles` shows, unpinned.
    func syncSubtitleCopies() {
        guard let primary = subtitles else { return }
        guard let ids = subtitleDisplayIds else {
            if primary.pinnedDisplayId != nil { primary.pinnedDisplayId = nil }
            disposeExtras(keeping: [])
            return
        }
        if primary.pinnedDisplayId != ids[0] { primary.pinnedDisplayId = ids[0] }
        let wanted = Array(ids.dropFirst())
        disposeExtras(keeping: wanted)
        var next: [(displayId: UInt32, controller: SubtitleController)] = []
        for id in wanted {
            if let existing = extraSubtitles.first(where: { $0.displayId == id }) {
                next.append(existing)
            } else {
                next.append((id, makeCopy(pinnedTo: id, like: primary)))
            }
        }
        extraSubtitles = next
        syncIslandReserve()
    }

    /// Both subtitle presentations use the same per-screen projection for explicitly selected, connected displays. A legacy fallback bottom panel has no pinned id and can never inherit a full-screen override.
    private func refreshScreenPresentations() {
        let overrides = lastSubtitleConfig?.screenOverrides ?? [:]
        let selected = overrides.isEmpty ? [] : subtitleScreensProvider()
        let restored = lastSubtitleConfig?.fullscreenExit
        let restoredExits = restored?.sessionId == lastSnapshot.sessionId ? (restored?.screens ?? []) : []
        let mayPresent = subtitlesArmed && FullscreenCaptionLayout.isLive(lastSnapshot)
        var wanted: Set<String> = []
        for copy in subtitleCopies {
            let descriptor = selected.first { $0.id == copy.pinnedDisplayId }
            let preferences = descriptor.flatMap { overrides[$0.uuid] }
            let projected = SubtitleScreenOverride.project(lastSnapshot, language: preferences?.language)
            var fullscreen = false
            if mayPresent, preferences?.mode == .fullscreen, let descriptor,
               !exitedFullscreen.contains(descriptor.uuid), !restoredExits.contains(descriptor.uuid),
               let screen = NSScreen.screens.first(where: { $0.displayId == descriptor.id }) {
                let uuid = descriptor.uuid
                let panel = fullscreenPanels[uuid] ?? FullscreenCaptionPanel(frame: screen.frame)
                panel.onExit = { [weak self] in self?.exitFullscreen(uuid) }
                fullscreenPanels[uuid] = panel
                var content = projected
                content.display = island.model.display
                panel.update(content, locale: locale, screenFrame: screen.frame,
                             equalTranslationSize: lastSubtitleConfig?.equalTranslationSize == true,
                             textColor: lastSubtitleConfig?.textColor ?? .automatic)
                wanted.insert(uuid)
                fullscreen = true
            }
            copy.suppressedForFullscreen = fullscreen
            if copy.model.snapshot != projected { copy.update(projected) }
        }
        for uuid in fullscreenPanels.keys.filter({ !wanted.contains($0) }) {
            fullscreenPanels.removeValue(forKey: uuid)?.close()
        }
    }

    func exitFullscreen(displayId: UInt32, sessionId: String) {
        guard sessionId == lastSnapshot.sessionId,
              let uuid = subtitleScreensProvider().first(where: { $0.id == displayId })?.uuid else { return }
        exitFullscreen(uuid)
    }

    private func exitFullscreen(_ uuid: String) {
        guard fullscreenPanels[uuid] != nil else { return }
        exitedFullscreen.insert(uuid)
        refreshScreenPresentations()
        onFullscreenExit?(uuid, fullscreenSessionId)
    }

    private func disposeExtras(keeping wanted: [UInt32]) {
        let gone = extraSubtitles.filter { !wanted.contains($0.displayId) }
        guard !gone.isEmpty else { return }
        for copy in gone { copy.controller.dispose() }
        extraSubtitles.removeAll { !wanted.contains($0.displayId) }
    }

    /// A new copy for `displayId`: the same captions, label language, display and settings as `primary` (its current
    /// values, so a hover-bar change whose echo is still in flight shows on the new copy too), then the same
    /// visibility. The one-time move hint never shows on it once another copy showed it.
    private func makeCopy(pinnedTo displayId: UInt32, like primary: SubtitleController) -> SubtitleController {
        let created = SubtitleController()
        configureSubtitles?(created)
        created.onAction = { [weak self, weak created] action in self?.handleSubtitleAction(action, from: created) }
        created.model.locale = locale
        created.model.apply(lastSnapshot)
        created.model.display = primary.model.display
        let model = primary.model
        var seed = lastSubtitleConfig ?? SubtitleConfig()
        seed.preview = false
        seed.fontScale = model.fontScale
        seed.backdrop = model.backdrop
        seed.locked = model.locked
        seed.alignment = model.alignment
        seed.maxLines = model.maxLines
        seed.width = model.width
        seed.backdropOpacity = model.backdropOpacity
        seed.opacity = model.opacity
        seed.placement = model.placement
        seed.moveHint = model.moveHintAllowed
        created.apply(armed: false, config: seed, display: nil)
        // Electron's config applies to every copy right after this in the same pass: one from before a hover-bar
        // change still in flight is dropped here too, not taken back to the old value on this copy only.
        created.model.adoptEchoGuards(from: model)
        if subtitleCopies.contains(where: \.moveHintStarted) { created.noteMoveHintShownElsewhere() }
        created.islandReserve = island.subtitleTopReserve
        created.pinnedDisplayId = displayId
        // 第41条: a sample still running on the other copies shows here too, never while the subtitles are off.
        if subtitlesShown { created.model.previewUntil = model.previewUntil }
        created.apply(armed: subtitlesArmed, config: nil, display: nil, previewHeld: subtitlesHeld,
                      previewExtraCount: subtitlePreviewExtraCount)
        return created
    }

    // MARK: actions

    private func handleSubtitleAction(_ action: IslandAction, from source: SubtitleController?) {
        // Mac 多屏字幕 (M3-A): what the user did on one copy applies to every copy; Electron hears it once.
        for copy in subtitleCopies where copy !== source {
            if action == .subtitlesMoveHintSeen { copy.noteMoveHintShownElsewhere() } else { copy.applyMirrored(action) }
        }
        switch action {
        case let .setDisplay(display):
            island.model.applyLocalDisplay(display)
            refreshScreenPresentations()
        case .subtitlesClose:
            // 第10条: with the subtitles only, ✕ turns the captions off (the island never comes back);
            // with both, the island stays. Electron saves the outcome and echoes it.
            if surface == .subtitles {
                captionsOffGuard.record(previous: captionsOff, at: now())
                captionsOff = true
            } else if surface == .both {
                surfaceGuard.record(previous: surface, at: now())
                surface = .island
            }
            reapplyVisibility()
        default:
            break
        }
        onAction?(action)
    }

    private func handleIslandAction(_ action: IslandAction) {
        switch action {
        case let .setDisplay(display):
            for copy in subtitleCopies { copy.model.applyLocalDisplay(display) }
            refreshScreenPresentations()
        case .hide:
            // Only the top island (D7); Electron keeps it hidden for this session. 第19条: a shell that sends
            // `autoHide` gets 自动隐藏 from the menu instead; this hard hide stays for older shells.
            islandHiddenAt = now()
            reapplyVisibility()
        case .useSubtitles:
            // The mirror of ✕ on the subtitle bar; Electron saves the surface.
            surfaceGuard.record(previous: surface, at: now())
            surface = .subtitles
            reapplyVisibility()
        default:
            break
        }
        onAction?(action)
    }

    private func reapplyVisibility() {
        var islandConfig = lastIslandConfig ?? IslandConfig(visible: false)
        // Only visibility is re-derived here; Electron-owned fields are not replayed (they may be stale).
        islandConfig.display = nil
        islandConfig.pinned = nil
        islandConfig.width = nil
        islandConfig.autoHide = nil
        islandConfig.placement = nil
        islandConfig.screen = nil
        applyIsland(islandConfig)
        if subtitles != nil || subtitlesArmed || subtitlesHeld {
            ensureSubtitles()
            // Mac 多屏字幕: subtitles first created here (改用底部字幕 before any were shown) get every chosen copy at
            // once, not one unpinned copy that jumps when Electron's echo arrives.
            syncSubtitleCopies()
            for copy in subtitleCopies {
                copy.apply(armed: subtitlesArmed, config: nil, display: nil, previewHeld: subtitlesHeld,
                           previewExtraCount: subtitlePreviewExtraCount)
            }
        }
        refreshScreenPresentations()
        cancelSubtitlePreviewsIfOff()
        syncIslandReserve()
    }

    static func merge(_ base: SubtitleConfig?, _ incoming: SubtitleConfig) -> SubtitleConfig {
        var merged = base ?? SubtitleConfig()
        if let value = incoming.backdrop { merged.backdrop = value }
        if let value = incoming.locked { merged.locked = value }
        if let value = incoming.fontScale { merged.fontScale = value }
        if let value = incoming.alignment { merged.alignment = value }
        if let value = incoming.maxLines { merged.maxLines = value }
        if let value = incoming.secondTranslationMaxLines { merged.secondTranslationMaxLines = value }
        if let value = incoming.thirdTranslationMaxLines { merged.thirdTranslationMaxLines = value }
        if let value = incoming.textColor { merged.textColor = value }
        if let value = incoming.width { merged.width = value }
        if let value = incoming.backdropOpacity { merged.backdropOpacity = value }
        if let value = incoming.opacity { merged.opacity = value }
        if let value = incoming.moveHint { merged.moveHint = value }
        if let value = incoming.bilingualHold { merged.bilingualHold = value }
        if let value = incoming.preferredDisplayId { merged.preferredDisplayId = value }
        if let value = incoming.placement { merged.placement = value }
        if let value = incoming.screens { merged.screens = value }
        if let value = incoming.equalTranslationSize { merged.equalTranslationSize = value }
        if let value = incoming.sourceScale { merged.sourceScale = value }
        if let value = incoming.primaryScale { merged.primaryScale = value }
        if let value = incoming.extraScale { merged.extraScale = value }
        if let value = incoming.sameSize { merged.sameSize = value }
        if let value = incoming.backdropSizing { merged.backdropSizing = value }
        if let value = incoming.screenOverrides { merged.screenOverrides = value }
        if let value = incoming.fullscreenExit { merged.fullscreenExit = value }
        merged.preview = false
        return merged
    }
}
