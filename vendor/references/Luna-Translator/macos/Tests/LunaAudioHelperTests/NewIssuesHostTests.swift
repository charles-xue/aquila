import AppKit
import LunaAudioCore
@testable import LunaAudioHelper
import XCTest

/// Desktop new issues 2026-11-17 on the helper side: 第21条 (echo confirmation + re-apply), 第9条 (pause / end on
/// the hover bar), 第11条 (解锁 on hover), 第10条 (captionsOff), 第8条 (roll-up + bilingual hold), 第17条 (the
/// island panel never keeps eating clicks) and 第7条 (time-boxed waits). Pointer, screens and clock are injected.
@MainActor
final class NewIssuesHostTests: XCTestCase {
    private let screenA = SubtitleScreen(id: 101, frame: CGRect(x: 0, y: 0, width: 2560, height: 1080),
                                         visibleFrame: CGRect(x: 0, y: 70, width: 2560, height: 985))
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
            coordinator.apply(IslandConfig(visible: false, previewHold: false, pinned: false, captionsOff: false))
        }
        coordinators.removeAll()
    }

    private func drain(_ seconds: TimeInterval = 0.05) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func makeCoordinator() -> CaptionSurfaceCoordinator {
        let coordinator = CaptionSurfaceCoordinator()
        let screens = [screenA]
        coordinator.now = { [unowned self] in clock }
        coordinator.island.model.now = { [unowned self] in clock }
        coordinator.island.mouseLocation = { [unowned self] in pointer }
        coordinator.onAction = { [unowned self] in actions.append($0) }
        coordinator.configureSubtitles = { [unowned self] controller in
            controller.screensProvider = { screens }
            controller.mainDisplayIdProvider = { 101 }
            controller.mouseLocation = { [unowned self] in pointer }
            controller.model.now = { [unowned self] in clock }
            controller.revealDelay = 0
            controller.hideDelay = 0
            controller.unlockRevealDelay = 0
            controller.fadeInDuration = 0
        }
        coordinators.append(coordinator)
        return coordinator
    }

    private func snapshot(_ rows: [CaptionRow]? = nil, status: IslandStatus = .recording, meeting: Bool = false) -> CaptionSnapshot {
        CaptionSnapshot(sessionId: "s", status: status, elapsedMs: 1000, display: .bilingual, rows: rows ?? [
            CaptionRow(id: "1", source: "Hello everyone", translation: "大家好", sourceDone: true, translationDone: true),
        ], kind: meeting ? .meeting : nil, microphone: meeting ? .on : nil)
    }

    private func center(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

    // MARK: 第21条

    func testUnlockFromSettingsRightAfterALocalLockApplies() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(locked: false)))
        coordinator.update(snapshot())
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        subtitles.model.lock()
        XCTAssertTrue(subtitles.model.locked)
        // A config already in flight from before the lock is stale.
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(locked: false)))
        XCTAssertTrue(subtitles.model.locked)
        // Electron echoes the lock, then the page unlocks 0.3 s after the lock (inside the old 1.5 s window).
        clock += 0.2
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(locked: true)))
        clock += 0.1
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(locked: false)))
        XCTAssertFalse(subtitles.model.locked, "after the echo every later config applies")
    }

    func testEchoConfirmCoversEveryGuardedField() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles,
                                       subtitles: SubtitleConfig(backdrop: false, fontScale: 1, alignment: .center, opacity: 1)))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        subtitles.model.stepFont(1)
        subtitles.model.toggleBackdrop()
        subtitles.model.cycleAlignment()
        subtitles.model.cycleOpacity()
        // Echo of all four, then the page changes each of them back within the window.
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(backdrop: true, fontScale: 1.1, alignment: .right, opacity: 0.75)))
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(backdrop: false, fontScale: 1, alignment: .center, opacity: 1)))
        XCTAssertFalse(subtitles.model.backdrop)
        XCTAssertEqual(subtitles.model.fontScale, 1, accuracy: 1e-9)
        XCTAssertEqual(subtitles.model.alignment, .center)
        XCTAssertEqual(subtitles.model.opacity, 1, accuracy: 1e-9)

        // Island pin / width: the echo confirms, the next value applies.
        coordinator.island.model.pickWidth(.wide)
        coordinator.apply(IslandConfig(visible: false, width: .standard))
        XCTAssertEqual(coordinator.island.model.width, .wide, "pre-change width is stale")
        coordinator.apply(IslandConfig(visible: false, width: .wide))
        coordinator.apply(IslandConfig(visible: false, width: .standard))
        XCTAssertEqual(coordinator.island.model.width, .standard)

        // Surface: ✕ with both → island; echo; the page picks both again at once.
        coordinator.apply(IslandConfig(visible: true, surface: .both))
        subtitles.model.close()
        XCTAssertEqual(coordinator.surface, .island)
        coordinator.apply(IslandConfig(visible: true, surface: .island))
        coordinator.apply(IslandConfig(visible: true, surface: .both))
        XCTAssertEqual(coordinator.surface, .both)
    }

    func testAValueTheFieldCameBackToDoesNotConfirmTheEcho() throws {
        // A+ then A− inside the window: 1.0 → 1.1 → 1.0. A config sent before the first click carries 1.0; it
        // equals the current value but is also a pre-change one, so it must not open the gate for the 1.1 echo.
        var guardState = EchoGuard<Double>()
        let t0 = Date(timeIntervalSince1970: 0)
        guardState.record(previous: 1.0, at: t0)
        guardState.record(previous: 1.1, at: t0 + 0.1)
        var dropped: Date?
        XCTAssertFalse(guardState.observe(1.0, current: 1.0, now: t0 + 0.2, dropped: &dropped))
        XCTAssertFalse(guardState.observe(1.1, current: 1.0, now: t0 + 0.3, dropped: &dropped), "the stale echo stays dropped")
        XCTAssertNotNil(dropped, "and is settled by the re-apply when the window ends")
        // A value that only the local change produced still confirms the echo (第21条 lock → page unlock).
        var lock = EchoGuard<Bool>()
        lock.record(previous: false, at: t0)
        var none: Date?
        XCTAssertFalse(lock.observe(true, current: true, now: t0 + 0.2, dropped: &none))
        XCTAssertTrue(lock.observe(false, current: true, now: t0 + 0.3, dropped: &none), "after the echo the next value applies")

        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(fontScale: 1)))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        subtitles.model.stepFont(1)
        subtitles.model.stepFont(-1)
        XCTAssertEqual(subtitles.model.fontScale, 1, accuracy: 1e-9)
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(fontScale: 1)))
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(fontScale: 1.1)))
        XCTAssertEqual(subtitles.model.fontScale, 1, accuracy: 1e-9, "no flicker through the older echo")
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(fontScale: 1)))
        XCTAssertEqual(subtitles.model.fontScale, 1, accuracy: 1e-9)
    }

    func testADroppedValueIsReappliedOnceTheWindowEnds() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(locked: false)))
        coordinator.update(snapshot())
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        subtitles.model.lock()
        // Electron's state is unlocked (e.g. the page unlocked first and main never echoes the lock).
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(locked: false)))
        XCTAssertTrue(subtitles.model.locked)
        let at = try XCTUnwrap(coordinator.reapplyAt, "a dropped value schedules a re-apply")
        XCTAssertEqual(at.timeIntervalSince(clock), EchoGuard<Bool>.window + 0.05, accuracy: 0.01)
        clock += 1.6
        coordinator.reapplyLastConfig()
        XCTAssertFalse(subtitles.model.locked, "Electron's state wins after the window")
        XCTAssertNil(coordinator.reapplyAt)
        // A config with nothing dropped schedules nothing (and cancels a pending re-apply).
        subtitles.model.toggleBackdrop()
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(backdrop: false)))
        XCTAssertNotNil(coordinator.reapplyAt)
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(backdrop: true)))
        XCTAssertNil(coordinator.reapplyAt)
    }

    // MARK: 第9条

    func testHoverBarPausesResumesAndEndsWithTwoTaps() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        coordinator.update(snapshot())
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        let model = subtitles.model
        actions.removeAll()
        XCTAssertTrue(model.canTogglePause)
        model.togglePause()
        coordinator.update(snapshot(status: .paused))
        model.togglePause()
        XCTAssertEqual(actions, [.pause, .resume])

        actions.removeAll()
        model.tapStop()
        XCTAssertTrue(model.confirmingStop)
        XCTAssertEqual(actions, [], "the first tap only asks")
        model.tapStop()
        XCTAssertEqual(actions, [.stop])
        XCTAssertFalse(model.confirmingStop)

        // Hiding the bar cancels a pending confirmation.
        model.tapStop()
        pointer = center(subtitles.contentRect)
        subtitles.handleMouse(type: .mouseMoved)
        drain()
        XCTAssertTrue(model.barVisible)
        pointer = CGPoint(x: 10, y: 1000)
        subtitles.handleMouse(type: .mouseMoved)
        drain()
        XCTAssertFalse(model.barVisible)
        XCTAssertFalse(model.confirmingStop)

        // Nothing to end: no actions.
        actions.removeAll()
        coordinator.update(snapshot(status: .finished))
        model.togglePause()
        model.tapStop()
        XCTAssertEqual(actions, [])
    }

    func testMeetingBarLeavesInOneTap() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        coordinator.update(snapshot(meeting: true))
        let model = try XCTUnwrap(coordinator.subtitles).model
        XCTAssertFalse(model.canTogglePause, "the microphone button pauses a meeting")
        actions.removeAll()
        model.leaveMeeting()
        XCTAssertEqual(actions, [.stop], "the main window confirms")
    }

    func testPausedKeepsTheCaptionWithAMarker() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        coordinator.update(snapshot())
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        let text = try XCTUnwrap(subtitles.model.lines)
        coordinator.update(snapshot(status: .paused))
        XCTAssertEqual(subtitles.model.visibleContent, .text)
        XCTAssertEqual(subtitles.model.lines, text, "the same caption stays")
        XCTAssertTrue(subtitles.model.pausedBadge)
        clock += 60
        subtitles.refreshContent()
        XCTAssertTrue(subtitles.model.contentShowing)
        XCTAssertTrue(subtitles.panelIgnoresMouse, "the marker is click-through")
        coordinator.update(snapshot())
        XCTAssertFalse(subtitles.model.pausedBadge)
    }

    // MARK: 第11条

    func testHoveringLockedTextOffersUnlock() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(locked: true, alignment: .left)))
        coordinator.update(snapshot())
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        let model = subtitles.model
        pointer = center(subtitles.contentRect)
        subtitles.handleMouse(type: .mouseMoved)
        drain()
        XCTAssertFalse(model.barVisible, "locked: the full bar never shows")
        XCTAssertTrue(model.unlockVisible)
        XCTAssertFalse(subtitles.unlockRect.isNull)
        XCTAssertGreaterThanOrEqual(subtitles.unlockRect.minY, subtitles.contentRect.maxY, "above the text")
        XCTAssertEqual(subtitles.unlockRect.minX, subtitles.contentRect.minX + SubtitleMetrics.platePadH, accuracy: 0.5,
                       "lined up with left-aligned text")
        XCTAssertTrue(subtitles.panelFrame.contains(subtitles.unlockRect))
        subtitles.handleMouse(type: .mouseMoved)
        XCTAssertTrue(subtitles.panelIgnoresMouse, "the text stays click-through")
        pointer = center(subtitles.unlockRect)
        subtitles.handleMouse(type: .mouseMoved)
        XCTAssertFalse(subtitles.panelIgnoresMouse, "the capsule takes the click")

        actions.removeAll()
        model.unlock()
        XCTAssertEqual(actions, [.subtitlesLockChanged(false)])
        XCTAssertFalse(model.locked)
        XCTAssertFalse(model.unlockVisible)
        drain()
        XCTAssertTrue(model.barVisible, "the pointer is on the text: the normal bar comes up")
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(locked: true)))
        XCTAssertFalse(model.locked, "the in-flight locked:true is stale")
    }

    func testUnlockCapsuleHidesWhenThePointerLeaves() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(locked: true)))
        coordinator.update(snapshot())
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        pointer = center(subtitles.contentRect)
        subtitles.handleMouse(type: .mouseMoved)
        drain()
        XCTAssertTrue(subtitles.model.unlockVisible)
        pointer = CGPoint(x: 10, y: 1000)
        subtitles.handleMouse(type: .mouseMoved)
        drain()
        XCTAssertFalse(subtitles.model.unlockVisible)
        XCTAssertTrue(subtitles.unlockRect.isNull)
        XCTAssertTrue(subtitles.panelIgnoresMouse)
        // It never shows over the lock toast or once the text faded.
        pointer = center(subtitles.contentRect)
        clock += 10
        subtitles.refreshContent()
        XCTAssertFalse(subtitles.model.contentShowing)
        subtitles.handleMouse(type: .mouseMoved)
        drain()
        XCTAssertFalse(subtitles.model.unlockVisible)
    }

    // MARK: 第10条

    func testCaptionsOffHidesEverySurfaceAndASurfacePickTurnsThemOn() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .both, captionsOff: true))
        XCTAssertTrue(coordinator.captionsOff)
        XCTAssertFalse(coordinator.island.isVisible)
        XCTAssertFalse(coordinator.subtitles?.isArmed ?? false)
        // A held preview shows nothing either.
        coordinator.apply(IslandConfig(visible: false, surface: .both, previewHold: true, captionsOff: true))
        XCTAssertFalse(coordinator.island.isVisible)
        XCTAssertFalse(coordinator.subtitles?.isShown ?? false)
        // A config without a surface keeps it off; a surface without captionsOff turns captions on.
        coordinator.apply(IslandConfig(visible: true))
        XCTAssertTrue(coordinator.captionsOff)
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        XCTAssertFalse(coordinator.captionsOff)
        XCTAssertFalse(coordinator.island.isVisible, "底部 only: never the island")
        XCTAssertTrue(try XCTUnwrap(coordinator.subtitles).isArmed)
        XCTAssertTrue(HelperSession.capabilities(qrScreen: false).contains(HelperCapability.captionsOff))
        XCTAssertTrue(HelperSession.capabilities(qrScreen: false).contains(HelperCapability.subtitleHoverUnlock))
    }

    // MARK: 第8条

    func testBilingualSubtitlesHoldTheTranslatedRow() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        let translated = CaptionRow(id: "1", source: "Hello everyone", translation: "大家好", sourceDone: true, translationDone: true)
        let next = CaptionRow(id: "2", source: "Today we", translation: "", sourceDone: false, translationDone: false)
        coordinator.update(snapshot([translated, next]))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertEqual(subtitles.model.lines?.rowId, "1", "the finished translation stays up")
        XCTAssertEqual(coordinator.island.model.stripLines.map(\.text), ["Hello everyone", "大家好"], "the island strip too")
        clock += 2.6
        subtitles.refreshContent()
        XCTAssertEqual(subtitles.model.lines?.rowId, "2", "after 2.5 s the new source takes over")
        XCTAssertEqual(subtitles.model.lines?.reservePrimary, true)
        XCTAssertEqual(coordinator.island.model.stripLines.map(\.text), ["Today we", "翻译中…"], "第20条: 双语 keeps two lines")
    }

    func testTheBilingualHoldFollowsTheUserSetting() throws {
        XCTAssertTrue(HelperSession.capabilities(qrScreen: false).contains(HelperCapability.bilingualHold))
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .both, subtitles: SubtitleConfig(bilingualHold: 4)))
        let translated = CaptionRow(id: "1", source: "Hello everyone", translation: "大家好", sourceDone: true, translationDone: true)
        let next = CaptionRow(id: "2", source: "Today we", translation: "", sourceDone: false, translationDone: false)
        coordinator.update(snapshot([translated, next]))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertEqual(subtitles.model.bilingualHold, 4)
        XCTAssertEqual(coordinator.island.model.bilingualHold, 4, "the island strip shares the setting")
        clock += 3
        subtitles.refreshContent()
        XCTAssertEqual(subtitles.model.lines?.rowId, "1", "4 s: still held at 3 s")
        XCTAssertEqual(coordinator.island.model.stripLines.map(\.text), ["Hello everyone", "大家好"])
        // A config without the field keeps it (merged settings); a shorter hold applies at once.
        coordinator.apply(IslandConfig(visible: true, surface: .both, subtitles: SubtitleConfig(fontScale: 1.2)))
        XCTAssertEqual(subtitles.model.bilingualHold, 4)
        coordinator.apply(IslandConfig(visible: true, surface: .both, subtitles: SubtitleConfig(bilingualHold: 1.5)))
        XCTAssertEqual(subtitles.model.lines?.rowId, "2", "1.5 s: the waiting source takes over")
        XCTAssertEqual(coordinator.island.model.stripLines.map(\.text), ["Today we", "翻译中…"], "第20条: 双语 keeps two lines")
        // Two newer rows still switch at once with a long hold.
        coordinator.apply(IslandConfig(visible: true, surface: .both, subtitles: SubtitleConfig(bilingualHold: 8)))
        coordinator.update(snapshot([translated, next, CaptionRow(id: "3", source: "We", translation: "", sourceDone: false, translationDone: false)]))
        XCTAssertEqual(subtitles.model.lines?.rowId, "3")
    }

    /// N8: the settings 底部字幕字号 (A− / A+, page → shell → subtitles.fontScale) multiplies the screen's auto
    /// base (30–38 pt by screen size); it is not replaced by it.
    func testTheUserFontScaleMultipliesTheAutoScreenBase() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(fontScale: 1)))
        coordinator.update(snapshot())
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        let base = SubtitleLayout.primaryBase(screenSize: screenA.frame.size)
        XCTAssertGreaterThan(base, SubtitleMetrics.defaultPrimaryBase, "the 2560x1080 fixture gets an auto base above 30 pt")
        XCTAssertEqual(subtitles.model.metrics.primaryFontSize, base, accuracy: 1e-9)
        let height1 = subtitles.panelFrame.height
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(fontScale: 1.4)))
        XCTAssertEqual(subtitles.model.metrics.primaryBase, base, accuracy: 1e-9)
        XCTAssertEqual(subtitles.model.metrics.primaryFontSize, base * 1.4, accuracy: 1e-9)
        XCTAssertGreaterThan(subtitles.panelFrame.height, height1, "the window grows with A+")
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(fontScale: 0.8)))
        XCTAssertEqual(subtitles.model.metrics.primaryFontSize, base * 0.8, accuracy: 1e-9)
    }

    func testTheBilingualHoldKeepsTheCaptionFromFading() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        let translated = CaptionRow(id: "1", source: "Hello everyone", translation: "大家好", sourceDone: true, translationDone: true)
        coordinator.update(snapshot([translated]))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertTrue(subtitles.model.contentShowing)
        // A new source-only row arrives just before the 5 s fade and keeps streaming while the hold runs.
        clock += 4.9
        coordinator.update(snapshot([translated, CaptionRow(id: "2", source: "Today", translation: "", sourceDone: false, translationDone: false)]))
        clock += 0.6
        coordinator.update(snapshot([translated, CaptionRow(id: "2", source: "Today we", translation: "", sourceDone: false, translationDone: false)]))
        XCTAssertEqual(subtitles.model.lines?.rowId, "1", "the hold still shows the translated row")
        XCTAssertTrue(subtitles.model.contentShowing, "while the speaker is talking the caption must not fade")
        clock += 1.1 // t = 6.6
        subtitles.refreshContent()
        XCTAssertTrue(subtitles.model.contentShowing)
        clock += 1 // t = 7.6: the hold is over, the new row shows and its own fade starts
        subtitles.refreshContent()
        XCTAssertEqual(subtitles.model.lines?.rowId, "2")
        XCTAssertTrue(subtitles.model.contentShowing)
        clock += SubtitleFade.hold + 0.1
        subtitles.refreshContent()
        XCTAssertFalse(subtitles.model.contentShowing, "with no hold pending the normal fade applies")
    }

    func testLongCaptionsShowWholeLinesAndRollUpOneLine() {
        let metrics = SubtitleMetrics(fontScale: 1, maxLines: 2)
        let font = SubtitleTextMeasurer.primaryFont(metrics)
        let sentence = "这是一段很长的同声传译字幕，用来测试换行。"
        var text = String(repeating: sentence, count: 6)
        let width: CGFloat = 600
        let roll = SubtitleTextMeasurer.roll(text, font: font, lineHeight: metrics.primaryLineHeight, width: width, maxLines: 2)
        XCTAssertGreaterThan(roll.starts.count, 2)
        XCTAssertEqual(roll.visibleStart, roll.starts[roll.starts.count - 2], "the newest two whole lines")
        let fitted = SubtitleTextMeasurer.fitted(text, font: font, lineHeight: metrics.primaryLineHeight, width: width, maxLines: 2)
        XCTAssertFalse(fitted.hasPrefix(SubtitleTail.ellipsis), "no head ellipsis")
        XCTAssertTrue(text.hasSuffix(fitted))
        XCTAssertEqual(SubtitleTextMeasurer.lineCount(fitted, font: font, lineHeight: metrics.primaryLineHeight, width: width), 2)

        // Appending a few characters only changes the last line; starting a new line rolls up by one.
        let view = OutlinedTextNSView()
        var now: CFTimeInterval = 100
        view.clock = { now }
        func show(_ text: String) {
            view.configure(text: text, font: font, fillColor: .white, strokeWidth: metrics.primaryStrokeWidth,
                           lineHeight: metrics.primaryLineHeight, maxWidth: width, maxLines: 2, alignment: .center)
        }
        show(text)
        let first = view.visibleStart
        XCTAssertNil(view.slide)
        // Grow until a new line starts.
        var grown = text
        while SubtitleTextMeasurer.roll(grown, font: font, lineHeight: metrics.primaryLineHeight, width: width, maxLines: 2).visibleStart == first {
            grown += "字"
            if grown.count == text.count + 1 {
                show(grown)
                XCTAssertNil(view.slide, "the same first line: no slide")
            }
        }
        text = grown
        show(text)
        XCTAssertGreaterThan(view.visibleStart, first)
        XCTAssertEqual(view.slide?.lines, 1, "rolled up by exactly one line")
        XCTAssertEqual(view.slide?.from, first)
        XCTAssertTrue(view.slideActive)
        now += OutlinedTextNSView.slideDuration + 0.01
        XCTAssertFalse(view.slideActive)
        XCTAssertEqual(view.slideProgress, 1)
        // Another caption: no slide.
        show(String(repeating: "全新的一句话，与之前的内容无关。", count: 6))
        XCTAssertNil(view.slide)
    }

    // MARK: 第17条

    func testIslandPanelDisarmsWhenTheIslandShrinksUnderThePointer() throws {
        let coordinator = makeCoordinator()
        let island = coordinator.island
        island.isLeftButtonDown = { false }
        coordinator.apply(IslandConfig(visible: true))
        coordinator.update(snapshot())
        let tall = island.model.hitRect
        // The pointer rests on the lower part of the two-line island.
        pointer = CGPoint(x: tall.midX, y: tall.minY + 3)
        island.handle(type: .mouseMoved, local: false, at: pointer)
        XCTAssertFalse(island.panelIgnoresMouseForTests)
        XCTAssertTrue(island.disarmTimerRunningForTests)
        // The lines clear: the island shrinks and the point is now the app underneath.
        coordinator.update(snapshot([]))
        XCTAssertLessThan(island.model.hitRect.height, tall.height)
        XCTAssertFalse(island.model.hitRect.contains(pointer))
        XCTAssertTrue(island.panelIgnoresMouseForTests, "no stale armed panel to eat the next click")
        XCTAssertFalse(island.disarmTimerRunningForTests)
    }

    func testIslandPanelDisarmsWithoutAMouseEvent() throws {
        let coordinator = makeCoordinator()
        let island = coordinator.island
        island.isLeftButtonDown = { false }
        coordinator.apply(IslandConfig(visible: true))
        coordinator.update(snapshot())
        pointer = center(island.model.hitRect)
        island.handle(type: .mouseMoved, local: false, at: pointer)
        XCTAssertFalse(island.panelIgnoresMouseForTests)
        // The pointer leaves, but no mouseMoved reaches the helper.
        pointer = CGPoint(x: island.model.hitRect.midX, y: island.model.hitRect.minY - 200)
        drain(IslandController.disarmCheckInterval * 3)
        XCTAssertTrue(island.panelIgnoresMouseForTests)
        XCTAssertFalse(island.disarmTimerRunningForTests)
    }

    // MARK: 第7条

    func testBlockingAwaitTimesOutAndReturnsInTime() throws {
        let started = Date()
        XCTAssertEqual(awaitWithTimeout(0.1) { try await Task.sleep(nanoseconds: 3_000_000_000); return 1 }, "timeout")
        XCTAssertLessThan(Date().timeIntervalSince(started), 1, "the caller is released at the limit")
        XCTAssertEqual(awaitWithTimeout(1) { 7 }, "7")
        XCTAssertEqual(awaitWithTimeout(1) { throw HelperError(code: "x", message: "y") }, "x", "the operation's own error passes through")
        XCTAssertEqual(HelperSession.systemStartTimeout, 30)
        XCTAssertEqual(HelperSession.systemStopTimeout, 3)
    }

    func testAbandonMakesAPendingStartStale() {
        let capture = SystemCapture()
        let before = capture.generation
        capture.abandon()
        XCTAssertEqual(capture.generation, before + 1, "a start begun before this can no longer install its stream")
        capture.abandon()
        XCTAssertEqual(capture.generation, before + 2)
    }

    func testAStopThatReturnsAfterAbandonLeavesTheNewerStreamAlone() {
        let slot = CaptureSlot<FakeStream, String>()
        let first = FakeStream()
        XCTAssertTrue(slot.install(first, handler: "h1", generation: slot.beginStart()))
        // stopSystemLocked: the stop snapshots its stream, then hangs past 3 s and is abandoned.
        let (stopping, stopGeneration) = slot.beginStop()
        XCTAssertTrue(slot.abandon() === first)
        // The user starts again; a newer stream is installed.
        let second = FakeStream()
        XCTAssertTrue(slot.install(second, handler: "h2", generation: slot.beginStart()))
        // The hung stop finally returns: it must not wipe the newer stream or its handler.
        XCTAssertFalse(slot.finishStop(stopping, generation: stopGeneration))
        XCTAssertTrue(slot.stream === second)
        XCTAssertEqual(slot.handler, "h2")
        // A normal stop of the newer stream clears it.
        let (current, generation) = slot.beginStop()
        XCTAssertTrue(slot.finishStop(current, generation: generation))
        XCTAssertNil(slot.stream)
        XCTAssertNil(slot.handler)
    }

    func testAStartAbandonedWhileItsLeadingStopHangsNeverInstalls() {
        let slot = CaptureSlot<FakeStream, String>()
        let old = FakeStream()
        XCTAssertTrue(slot.install(old, handler: "h0", generation: slot.beginStart()))
        // Start A takes its generation before stopping the old stream; that stop hangs and A is abandoned at 30 s.
        let startA = slot.beginStart()
        let (stoppingA, stopGenerationA) = slot.beginStop()
        _ = slot.abandon()
        // The retry (start B) installs its stream.
        let startB = slot.beginStart()
        let (nothing, stopGenerationB) = slot.beginStop()
        XCTAssertNil(nothing)
        XCTAssertTrue(slot.finishStop(nothing, generation: stopGenerationB))
        let streamB = FakeStream()
        XCTAssertTrue(slot.install(streamB, handler: "hB", generation: startB))
        // A's stop returns late: it touches nothing, and A sees it is no longer current and never installs.
        XCTAssertFalse(slot.finishStop(stoppingA, generation: stopGenerationA))
        XCTAssertFalse(slot.isCurrent(startA))
        XCTAssertFalse(slot.install(FakeStream(), handler: "hA", generation: startA))
        XCTAssertTrue(slot.stream === streamB)
        XCTAssertEqual(slot.handler, "hB")
        // A stream that stopped on its own is only forgotten while it is the current one.
        XCTAssertFalse(slot.clearIfCurrent(old))
        XCTAssertTrue(slot.clearIfCurrent(streamB))
        XCTAssertNil(slot.handler)
    }
}

private final class FakeStream {}

/// Runs blockingAwait(timeout:) off the main actor (as HelperSession does on its control queue) and returns the
/// value, or the thrown HelperError's code.
private func awaitWithTimeout(_ timeout: TimeInterval, _ operation: @escaping @Sendable () async throws -> Int) -> String {
    DispatchQueue.global().sync {
        do {
            return String(try blockingAwait(timeout: timeout, what: "test", operation))
        } catch {
            return (error as? HelperError)?.code ?? "\(error)"
        }
    }
}
