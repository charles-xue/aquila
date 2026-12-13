import AppKit
import LunaAudioCore
@testable import LunaAudioHelper
import SwiftUI
import XCTest

/// Desktop issue pool 2026-11 (#2 #4 #6 #9 #10, D7 D8 D13) on the helper side.
/// Pointer, screens and clock are injected; nothing is clicked for real.
@MainActor
final class IssuePoolHostTests: XCTestCase {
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
            coordinator.apply(IslandConfig(visible: false, previewHold: false, pinned: false))
        }
        coordinators.removeAll()
    }

    private func makeCoordinator() -> CaptionSurfaceCoordinator {
        let coordinator = CaptionSurfaceCoordinator()
        let screens = [screenA]
        coordinator.now = { [unowned self] in clock }
        coordinator.island.model.now = { [unowned self] in clock }
        coordinator.onAction = { [unowned self] in actions.append($0) }
        coordinator.configureSubtitles = { [unowned self] controller in
            controller.screensProvider = { screens }
            controller.mainDisplayIdProvider = { 101 }
            controller.mouseLocation = { [unowned self] in pointer }
            controller.model.now = { [unowned self] in clock }
            controller.revealDelay = 0
            controller.hideDelay = 0
            controller.fadeInDuration = 0
        }
        coordinators.append(coordinator)
        return coordinator
    }

    private func recording(_ text: String = "大家好") -> CaptionSnapshot {
        CaptionSnapshot(sessionId: "s", status: .recording, elapsedMs: 1000, display: .bilingual, rows: [
            CaptionRow(id: "1", source: "Hello everyone", translation: text, sourceDone: true, translationDone: true),
        ])
    }

    // MARK: #2 / ready

    func testReadyAdvertisesTheIssuePoolCapabilities() {
        let names = HelperSession.capabilities(qrScreen: false)
        XCTAssertEqual(Array(names.prefix(4)), ["island", "subtitles", "subtitleStyle", "echoCancellation"])
        for name in [HelperCapability.captionPreviewHold, HelperCapability.subtitleOpacity, HelperCapability.islandPin, HelperCapability.islandWidth,
                     HelperCapability.subtitleMoveHint] {
            XCTAssertTrue(names.contains(name), name)
        }
        XCTAssertFalse(names.contains(HelperCapability.qrScreen))
        XCTAssertTrue(HelperSession.capabilities(qrScreen: true).contains(HelperCapability.qrScreen))
        XCTAssertFalse(names.contains("islandCollapse"), "mini / collapse is deferred (D9)")
    }

    func testSystemQuitIsSentOnceAndTerminatesAtOnce() {
        var sent: [String?] = []
        let delegate = HelperAppDelegate(quitReason: { nil }) { sent.append($0) }
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateNow)
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateNow)
        XCTAssertEqual(sent, [nil])
        XCTAssertTrue(delegate.sentSystemQuit)
        // Outside an Apple Event (tests) there is no quit reason.
        XCTAssertNil(HelperAppDelegate.currentQuitReason())
    }

    func testSystemQuitCarriesTheLogoutReason() {
        var sent: [String?] = []
        let delegate = HelperAppDelegate(quitReason: { "logout" }) { sent.append($0) }
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateNow)
        XCTAssertEqual(sent, ["logout"])
    }

    // MARK: #4 watchdog

    final class Box: @unchecked Sendable {
        var now: TimeInterval = 1000
        var aborts: [TimeInterval] = []
    }

    func testWatchdogAbortsOnlyWhileArmedAndNotAsleep() {
        let box = Box()
        var armed = true
        let watchdog = MainThreadWatchdog(clock: { box.now }, isArmed: { armed }, onAbort: { box.aborts.append($0) })
        watchdog.beat()
        XCTAssertTrue(watchdog.isArmedForTests)
        box.now += 3.5
        watchdog.check()
        XCTAssertTrue(box.aborts.isEmpty, "3.5 s only warns")
        box.now += 5
        watchdog.check()
        watchdog.check()
        XCTAssertEqual(box.aborts, [8.5], "aborts once at ≥ 8 s")

        // Nothing visible: a long gap is not a stall.
        let idle = Box()
        armed = false
        let quiet = MainThreadWatchdog(clock: { idle.now }, isArmed: { armed }, onAbort: { idle.aborts.append($0) })
        quiet.beat()
        idle.now += 60
        quiet.check()
        XCTAssertTrue(idle.aborts.isEmpty)

        // Sleep pauses it; waking resets the clock.
        let sleepy = Box()
        armed = true
        let napper = MainThreadWatchdog(clock: { sleepy.now }, isArmed: { armed }, onAbort: { sleepy.aborts.append($0) })
        napper.beat()
        napper.setSleeping(true)
        sleepy.now += 600
        napper.check()
        napper.setSleeping(false)
        sleepy.now += 1
        napper.check()
        XCTAssertTrue(sleepy.aborts.isEmpty)
        sleepy.now += 8
        napper.check()
        XCTAssertEqual(sleepy.aborts.count, 1, "a real stall after the wake still aborts")
    }

    func testOpenedIslandSurvivesACaptionStorm() throws {
        // #4 stress, headless: the opened card list re-laid out for 400 streaming snapshots.
        let model = IslandViewModel(geometry: IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                                             hasNotch: true, notchSize: CGSize(width: 185, height: 32)))
        model.apply(IslandConfig(visible: true))
        model.open(reason: .demo)
        let host = NSHostingView(rootView: IslandView(model: model))
        host.frame = CGRect(origin: .zero, size: CGSize(width: 1512, height: 820))
        let long = String(repeating: "A long caption that wraps over several lines in the opened island card. ", count: 4)
        var rows: [CaptionRow] = []
        var worst: TimeInterval = 0
        let started = Date()
        for i in 0 ..< 400 {
            let id = "r\(i / 8)"
            rows.removeAll { $0.id == id }
            rows.append(CaptionRow(id: id, source: String(long.prefix(40 + (i % 8) * 40)), translation: String(long.prefix((i % 8) * 30)),
                                   sourceDone: i % 8 == 7, translationDone: i % 8 == 7))
            rows = Array(rows.suffix(CaptionSnapshot.maxRows))
            let t0 = Date()
            model.apply(CaptionSnapshot(sessionId: "s", status: .recording, elapsedMs: i * 50, display: .bilingual, rows: rows))
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date())
            worst = max(worst, Date().timeIntervalSince(t0))
        }
        XCTAssertLessThan(worst, 1.0, "one update never blocks the main thread for a second")
        XCTAssertLessThan(Date().timeIntervalSince(started), 30)
        XCTAssertEqual(IslandCardsScroll.key(rows), "\(rows.last!.id)|\(rows.last!.source.count)|\(rows.last!.translation.count)")
        XCTAssertEqual(IslandCardsScroll.key([]), "")
    }

    func testPressOnTheIslandKeepsItInteractiveUntilRelease() throws {
        let coordinator = makeCoordinator()
        let island = coordinator.island
        coordinator.apply(IslandConfig(visible: true))
        let inside = CGPoint(x: island.model.hitRect.midX, y: island.model.hitRect.midY)
        let outside = CGPoint(x: island.model.geometry.screenFrame.minX + 2, y: island.model.geometry.screenFrame.minY + 2)
        var buttonDown = true
        island.isLeftButtonDown = { buttonDown }
        island.handle(type: .leftMouseDown, local: true, at: inside)
        XCTAssertTrue(island.pressing)
        XCTAssertFalse(island.panelIgnoresMouseForTests)
        island.handle(type: .leftMouseDragged, local: true, at: outside)
        XCTAssertFalse(island.panelIgnoresMouseForTests, "a drag-select that leaves the island keeps the mouse")
        buttonDown = false
        island.handle(type: .leftMouseUp, local: true, at: outside)
        XCTAssertFalse(island.pressing)
        XCTAssertTrue(island.panelIgnoresMouseForTests, "released outside: click-through again")
    }

    func testAPressWhoseReleaseAMenuConsumedDoesNotKeepCatchingClicks() throws {
        let coordinator = makeCoordinator()
        let island = coordinator.island
        coordinator.apply(IslandConfig(visible: true))
        let inside = CGPoint(x: island.model.hitRect.midX, y: island.model.hitRect.midY)
        let outside = CGPoint(x: island.model.geometry.screenFrame.minX + 2, y: island.model.geometry.screenFrame.minY + 2)
        var buttonDown = true
        island.isLeftButtonDown = { buttonDown }
        // ⌃-click: the menu's tracking loop eats the leftMouseUp; no monitor sees it.
        island.handle(type: .leftMouseDown, local: true, at: inside)
        XCTAssertTrue(island.pressing)
        buttonDown = false
        island.handle(type: .mouseMoved, local: false, at: outside)
        XCTAssertFalse(island.pressing, "no button is down any more")
        XCTAssertTrue(island.panelIgnoresMouseForTests, "clicks outside the island pass through again")
        // The menu-closed callback ends the press as well.
        buttonDown = true
        island.handle(type: .leftMouseDown, local: true, at: inside)
        island.endPressAfterMenu()
        XCTAssertFalse(island.pressing)
    }

    func testAPinnedOpenIslandReservesItsOpenedHeightForTopDockedSubtitles() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .both))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        let closed = try XCTUnwrap(subtitles.islandReserve).height
        coordinator.island.model.togglePin()
        XCTAssertTrue(coordinator.island.model.isOpen)
        let pinned = try XCTUnwrap(subtitles.islandReserve).height
        XCTAssertGreaterThan(pinned, closed, "synced when the pinned island opened")
        coordinator.island.model.togglePin()
        XCTAssertEqual(try XCTUnwrap(subtitles.islandReserve).height, closed, "un-pinning closes it and restores the reserve")
    }

    // MARK: D8 click-only + pin

    func testNoHoverOpenAndPinKeepsTheIslandOpen() throws {
        let coordinator = makeCoordinator()
        let island = coordinator.island
        coordinator.apply(IslandConfig(visible: true))
        let inside = CGPoint(x: island.model.hitRect.midX, y: island.model.hitRect.midY)
        let outside = CGPoint(x: island.model.geometry.screenFrame.minX + 2, y: island.model.geometry.screenFrame.minY + 2)
        island.handle(type: .mouseMoved, local: false, at: inside)
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        XCTAssertFalse(island.model.isOpen, "hovering never opens (D8)")
        island.model.open(reason: .click)
        XCTAssertTrue(island.model.isOpen)
        island.handle(type: .leftMouseDown, local: false, at: outside)
        XCTAssertFalse(island.model.isOpen, "an outside click closes an unpinned island")

        actions.removeAll()
        island.model.togglePin()
        XCTAssertTrue(island.model.pinned)
        XCTAssertTrue(island.model.isOpen, "pinning opens at once")
        island.handle(type: .leftMouseDown, local: false, at: outside)
        XCTAssertTrue(island.model.isOpen, "a pinned island ignores outside clicks")
        coordinator.apply(IslandConfig(visible: true, pinned: false))
        XCTAssertTrue(island.model.pinned, "the pre-pin value in flight is stale for 1.5 s")
        island.model.togglePin()
        XCTAssertFalse(island.model.pinned)
        XCTAssertFalse(island.model.isOpen, "un-pinning closes at once")
        XCTAssertEqual(actions, [.pin, .unpin])

        // Electron's echo / a restored config: pinned opens whenever the island is shown.
        clock += 2
        coordinator.apply(IslandConfig(visible: false, pinned: true))
        XCTAssertFalse(island.model.isOpen, "hidden: nothing to open")
        coordinator.apply(IslandConfig(visible: true))
        XCTAssertTrue(island.model.isOpen, "shown again: a pinned island opens")
        coordinator.apply(IslandConfig(visible: true, clickThrough: true))
        XCTAssertFalse(island.model.isOpen, "click-through wins over the pin")
        coordinator.apply(IslandConfig(visible: true, clickThrough: false))
        XCTAssertTrue(island.model.isOpen, "and the pin comes back with the clicks")
        coordinator.apply(IslandConfig(visible: true, pinned: false))
        XCTAssertFalse(island.model.isOpen, "pinned:false from Electron closes it")
    }

    // MARK: D7 width

    func testWidthPresetsScaleTheIslandWithinLimits() throws {
        let notch = IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), hasNotch: true, notchSize: CGSize(width: 185, height: 32))
        let pill = IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 2560, height: 1440), hasNotch: false, notchSize: .zero)
        for geometry in [notch, pill] {
            for locale in UILocale.allCases {
                let model = IslandViewModel(geometry: geometry)
                model.apply(IslandConfig(visible: true, locale: locale))
                model.apply(CaptionSnapshot(sessionId: "s", status: .recording))
                let standard = model.closedSize.width
                let opened = model.openedSize.width
                model.apply(IslandConfig(visible: true, width: .narrow))
                XCTAssertLessThan(model.closedSize.width, standard, "\(locale) narrow")
                XCTAssertGreaterThanOrEqual(model.closedSize.width, standard * 0.8 - 0.5)
                // 第19条 (decision 4a): 窄 narrows the opened panel too, down to its icon-only control row.
                XCTAssertLessThan(model.openedSize.width, opened, "\(locale) narrow opened")
                XCTAssertGreaterThanOrEqual(model.openedSize.width, opened * 0.8 - 0.5)
                model.apply(CaptionSnapshot(sessionId: "m", status: .recording, kind: .meeting, microphone: .locked))
                XCTAssertLessThan(model.closedSize.width, standard, "a meeting narrows too (icon-only microphone capsule)")
                model.apply(CaptionSnapshot(sessionId: "s", status: .recording))
                model.apply(IslandConfig(visible: true, width: .wide))
                XCTAssertEqual(model.closedSize.width, min(geometry.screenFrame.width - 40, standard * 1.3), accuracy: 0.5)
                XCTAssertGreaterThan(model.openedSize.width, opened)
            }
        }
    }

    func testWidthPickedOnTheIslandIsSentAndEchoGuarded() throws {
        let coordinator = makeCoordinator()
        let island = coordinator.island
        coordinator.apply(IslandConfig(visible: true, width: .standard))
        actions.removeAll()
        island.model.pickWidth(.wide)
        island.model.pickWidth(.wide)
        XCTAssertEqual(actions, [.islandWidthChanged(.wide)], "one event per change")
        coordinator.apply(IslandConfig(visible: true, width: .standard))
        XCTAssertEqual(island.model.width, .wide, "the pre-change value in flight is ignored")
        coordinator.apply(IslandConfig(visible: true, width: .narrow))
        XCTAssertEqual(island.model.width, .narrow, "any other value applies at once")
    }

    // MARK: #6 menu: hide / use subtitles

    func testIslandMenuHideAndUseSubtitles() throws {
        let coordinator = makeCoordinator()
        let island = coordinator.island
        coordinator.apply(IslandConfig(visible: true, surface: .island, locale: .en))
        let menu = try XCTUnwrap(island.contextMenu())
        XCTAssertEqual(menu.items.map(\.title), ["Hide top floating captions", "Use bottom captions instead", "", "Keep open", "Floating captions width"])
        XCTAssertEqual(menu.items.last?.submenu?.items.map(\.title), ["Narrow", "Standard", "Wide"])
        XCTAssertEqual(menu.items.last?.submenu?.items.map(\.state), [.off, .on, .off])

        actions.removeAll()
        (menu.items[0] as? ClosureMenuItem)?.performForTests()
        XCTAssertEqual(actions, [.hide])
        XCTAssertFalse(island.isVisible, "hidden at once, here")
        coordinator.apply(IslandConfig(visible: true))
        XCTAssertFalse(island.isVisible, "a config already in flight cannot bring it back")
        clock += 1.6
        coordinator.apply(IslandConfig(visible: true))
        XCTAssertTrue(island.isVisible, "after 1.5 s Electron decides (it keeps it hidden for the session)")

        actions.removeAll()
        (try XCTUnwrap(island.contextMenu()).items[1] as? ClosureMenuItem)?.performForTests()
        XCTAssertEqual(actions, [.useSubtitles])
        XCTAssertEqual(coordinator.surface, .subtitles)
        XCTAssertFalse(island.isVisible)
        XCTAssertTrue(try XCTUnwrap(coordinator.subtitles).isArmed, "the bottom subtitles take over")
        coordinator.apply(IslandConfig(visible: true, surface: .island))
        XCTAssertEqual(coordinator.surface, .subtitles, "the pre-change surface in flight is ignored")
        XCTAssertTrue(IslandAction.useSubtitles.isShellLocal && IslandAction.hide.isShellLocal)

        coordinator.apply(IslandConfig(visible: true, surface: .both))
        XCTAssertTrue(island.isVisible)
        island.model.apply(IslandConfig(visible: true, previewHold: true))
        XCTAssertNil(island.contextMenu(), "no menu while the island is a click-through preview")
    }

    // MARK: #9 preview hold

    func testPreviewHoldShowsTheIslandSampleClickThrough() throws {
        let coordinator = makeCoordinator()
        let island = coordinator.island
        coordinator.apply(IslandConfig(visible: false, surface: .island, previewHold: true))
        XCTAssertTrue(island.isVisible, "held: shown even with visible:false")
        XCTAssertTrue(island.model.effectiveClickThrough)
        XCTAssertTrue(island.panelIgnoresMouseForTests)
        island.model.open(reason: .click)
        XCTAssertFalse(island.model.isOpen, "never opens while held")
        // 第20条: the sample follows 字幕显示 (双语 by default → two lines).
        XCTAssertEqual(island.model.stripLines, CaptionPresentation.islandPreviewLines(display: .bilingual))
        XCTAssertEqual(island.model.stripLines.map(\.text), ["This is how your subtitles will look", "顶部字幕会显示在这里"])
        XCTAssertEqual(island.model.closedSize.height, island.model.geometry.headerHeight + 15 + 19 + 10, accuracy: 0.01)
        coordinator.update(CaptionSnapshot(sessionId: "", status: .idle))
        XCTAssertEqual(island.model.stripLines.map(\.text), ["This is how your subtitles will look", "顶部字幕会显示在这里"],
                       "an idle snapshot does not wipe the sample")
        XCTAssertTrue(island.model.snapshot.rows.isEmpty, "the sample is never written into the snapshot")
        coordinator.apply(IslandConfig(visible: false, display: .source, surface: .island, previewHold: true))
        XCTAssertEqual(island.model.stripLines, [CaptionLine(text: "This is how your subtitles will look", role: .primary, done: true)])
        coordinator.apply(IslandConfig(visible: false, display: .translation, surface: .island, previewHold: true))
        XCTAssertEqual(island.model.stripLines, [CaptionPresentation.islandPreviewLine()])
        coordinator.apply(IslandConfig(visible: false, display: .bilingual, surface: .island, previewHold: true))
        // 第20条 R6: a finished session's stale rows never replace the sample while it is held.
        var finished = recording("上一场的译文")
        finished.status = .finished
        coordinator.update(finished)
        XCTAssertEqual(island.model.stripLines.map(\.text), ["This is how your subtitles will look", "顶部字幕会显示在这里"],
                       "the held sample wins over a finished session's rows")
        // The shell releases the hold while a session is live: real captions then.
        coordinator.apply(IslandConfig(visible: true, surface: .island, previewHold: false))
        coordinator.update(recording())
        XCTAssertEqual(island.model.stripLines.map(\.text), ["Hello everyone", "大家好"], "real captions once released")
        coordinator.update(CaptionSnapshot(sessionId: "", status: .idle))
        coordinator.apply(IslandConfig(visible: false, previewHold: false))
        XCTAssertFalse(island.isVisible)
        XCTAssertFalse(island.model.effectiveClickThrough)
        XCTAssertTrue(island.model.stripLines.isEmpty)

        coordinator.apply(IslandConfig(visible: false, surface: .subtitles, previewHold: true))
        XCTAssertFalse(island.isVisible, "the island sample only shows when the surface has the island")
    }

    func testPreviewHoldKeepsTheBottomSampleUntilReleased() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: false, surface: .both, previewHold: true))
        let subtitles = try XCTUnwrap(coordinator.subtitles, "a hold creates the bottom subtitles")
        XCTAssertTrue(subtitles.isShown)
        XCTAssertEqual(subtitles.model.visibleContent, .preview)
        clock += 60
        subtitles.refreshContent()
        XCTAssertEqual(subtitles.model.visibleContent, .preview, "no 5 s expiry while held")
        coordinator.apply(IslandConfig(visible: false, subtitles: SubtitleConfig(alignment: .left)))
        XCTAssertEqual(subtitles.model.alignment, .left)
        XCTAssertEqual(subtitles.model.visibleContent, .preview, "style changes keep the sample (live)")
        XCTAssertTrue(coordinator.island.isVisible)

        // A live session's captions win over the sample.
        coordinator.apply(IslandConfig(visible: true))
        coordinator.update(recording())
        XCTAssertEqual(subtitles.model.visibleContent, .text)

        coordinator.update(CaptionSnapshot(sessionId: "", status: .idle))
        coordinator.apply(IslandConfig(visible: false, previewHold: false))
        XCTAssertEqual(subtitles.model.visibleContent, .none)
        XCTAssertFalse(subtitles.isShown)
        XCTAssertFalse(coordinator.anySurfaceVisible)
    }

    // MARK: #10 opacity, island reserve

    func testOpacityAppliesWithEchoAndTheButtonCycles() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(opacity: 0.5)))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertEqual(subtitles.model.opacity, 0.5)
        actions.removeAll()
        subtitles.model.cycleOpacity()
        XCTAssertEqual(subtitles.model.opacity, 1.0)
        subtitles.model.cycleOpacity()
        XCTAssertEqual(subtitles.model.opacity, 0.75)
        XCTAssertEqual(actions, [.subtitlesOpacityChanged(1.0), .subtitlesOpacityChanged(0.75)])
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(opacity: 1.0)))
        XCTAssertEqual(subtitles.model.opacity, 0.75, "a pre-change value in flight is ignored")
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(opacity: 0.3)))
        XCTAssertEqual(subtitles.model.opacity, 0.3)
        // Merged: a later config without opacity keeps it (and a newly created controller is seeded with it).
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(backdrop: true)))
        XCTAssertEqual(subtitles.model.opacity, 0.3)
        XCTAssertEqual(CaptionSurfaceCoordinator.merge(nil, SubtitleConfig(opacity: 0.6)).opacity, 0.6)
    }

    func testTopDockedSubtitlesStayBelowAVisibleIsland() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertNil(subtitles.islandReserve, "no island, nothing reserved")
        coordinator.apply(IslandConfig(visible: true, surface: .both))
        let reserve = try XCTUnwrap(subtitles.islandReserve)
        XCTAssertEqual(reserve.displayId, NSScreen.screens.first?.displayId)
        XCTAssertGreaterThan(reserve.height, 0)
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        XCTAssertNil(subtitles.islandReserve)
    }

    // MARK: #10 方案 2 / 7: centre guide line, one-time move hint

    func testCentreGuideShowsOnlyWhileADropWouldSnap() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        let start = subtitles.panelFrame
        subtitles.dragBeganForTests()
        subtitles.dragMovedForTests()
        XCTAssertFalse(subtitles.snapGuideVisible, "a press that has not moved the panel shows no guide")
        subtitles.panelForTests.setFrameOrigin(CGPoint(x: start.minX + 18, y: start.minY + 200))
        subtitles.dragMovedForTests()
        XCTAssertTrue(subtitles.snapGuideVisible)
        XCTAssertEqual(subtitles.snapGuideRect, SubtitleLayout.centreGuideRect(in: screenA))
        subtitles.panelForTests.setFrameOrigin(CGPoint(x: start.minX + 60, y: start.minY + 200))
        subtitles.dragMovedForTests()
        XCTAssertFalse(subtitles.snapGuideVisible, "farther than 24 pt: no snap, no guide")
        subtitles.panelForTests.setFrameOrigin(CGPoint(x: start.minX - 10, y: start.minY + 200))
        subtitles.dragMovedForTests()
        XCTAssertTrue(subtitles.snapGuideVisible)
        subtitles.finishDrag()
        XCTAssertFalse(subtitles.snapGuideVisible, "the drop ends the guide")
        XCTAssertEqual(SubtitleLayout.anchor(fromWindowFrame: subtitles.panelFrame).x, screenA.visibleFrame.midX, accuracy: 0.5)
        // Not dragging: nothing.
        subtitles.dragMovedForTests()
        XCTAssertFalse(subtitles.snapGuideVisible)
    }

    func testMoveHintShowsOnceDuringTheSettingsPreviewAndReportsIt() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(moveHint: true)))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertFalse(subtitles.model.moveHintVisible, "no captions yet: nothing to move")
        actions.removeAll()
        // README §3 #10 方案 7: never at the start of a live session, only on the settings page or a preview.
        coordinator.update(recording())
        XCTAssertTrue(subtitles.model.contentShowing)
        XCTAssertFalse(subtitles.model.moveHintVisible, "live captions alone never show the hint")
        XCTAssertEqual(actions, [])
        // The settings page opens (preview hold) over the live captions.
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(moveHint: true), previewHold: true))
        coordinator.update(recording("第二句"))
        XCTAssertEqual(subtitles.model.visibleContent, .text)
        XCTAssertTrue(subtitles.model.moveHintVisible)
        XCTAssertFalse(subtitles.model.barVisible, "the hint never opens the bar")
        XCTAssertTrue(subtitles.panelIgnoresMouse, "and never takes clicks")
        XCTAssertEqual(actions, [.subtitlesMoveHintSeen])
        // Electron saves moveHintSeen and answers moveHint:false: the hint on screen stays until it ends.
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(moveHint: false)))
        XCTAssertTrue(subtitles.model.moveHintVisible)
        clock += SubtitleLayout.moveHintDuration / 2
        coordinator.update(recording("第三句")) // keeps the text up past the hint's end
        clock += SubtitleLayout.moveHintDuration / 2 + 0.1
        subtitles.refreshContent()
        XCTAssertTrue(subtitles.model.contentShowing)
        XCTAssertFalse(subtitles.model.moveHintVisible, "ends after its duration")
        // Never again in this run, even if a stale config still allows it.
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(moveHint: true)))
        coordinator.update(recording("第四句"))
        XCTAssertFalse(subtitles.model.moveHintVisible)
        XCTAssertEqual(actions, [.subtitlesMoveHintSeen])
    }

    func testMoveHintEndsOnHoverOrDragAndNeedsTheShell() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(moveHint: true), previewHold: true))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        coordinator.update(recording())
        XCTAssertTrue(subtitles.model.moveHintVisible)
        // Hover the hint row itself (it says 「拖这里」), above the text's own hover margin.
        let hint = subtitles.moveHintRect
        XCTAssertFalse(hint.isNull)
        XCTAssertGreaterThanOrEqual(hint.minY, subtitles.contentRect.maxY, "the row sits above the text, in the bar's place")
        pointer = CGPoint(x: hint.midX, y: hint.midY)
        XCTAssertFalse(subtitles.contentRect.insetBy(dx: -6, dy: -6).contains(pointer))
        subtitles.handleMouse(type: .mouseMoved)
        drain(0.05)
        XCTAssertTrue(subtitles.model.barVisible, "hovering the hint brings up the real ⠿ 移动 handle")
        XCTAssertFalse(subtitles.model.moveHintVisible)
        XCTAssertTrue(subtitles.barRect.contains(pointer), "the bar shows where the hint was")

        // A drag also ends it.
        let second = makeCoordinator()
        second.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(moveHint: true), previewHold: true))
        let other = try XCTUnwrap(second.subtitles)
        second.update(recording())
        XCTAssertTrue(other.model.moveHintVisible)
        other.dragBeganForTests()
        XCTAssertFalse(other.model.moveHintVisible)
        other.finishDrag()

        // The text fading out between sentences ends it: nothing left under it to drag.
        let third = makeCoordinator()
        third.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(moveHint: true), previewHold: true))
        let faded = try XCTUnwrap(third.subtitles)
        third.update(recording())
        XCTAssertTrue(faded.model.moveHintVisible)
        clock += SubtitleFade.hold + 0.1
        faded.refreshContent()
        XCTAssertFalse(faded.model.contentShowing)
        XCTAssertFalse(faded.model.moveHintVisible, "no hint floating alone over faded captions")
        XCTAssertTrue(faded.moveHintRect.isNull)

        // An older shell (no moveHint) or one that saved moveHintSeen (false): never shown, nothing reported.
        for config in [SubtitleConfig(), SubtitleConfig(moveHint: false)] {
            let quiet = makeCoordinator()
            actions.removeAll()
            quiet.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: config, previewHold: true))
            quiet.update(recording())
            XCTAssertFalse(try XCTUnwrap(quiet.subtitles).model.moveHintVisible)
            XCTAssertEqual(actions, [])
        }
    }

    func testMoveHintShowsWithTheSettingsSampleButNotWhileLocked() throws {
        let held = makeCoordinator()
        held.apply(IslandConfig(visible: false, surface: .subtitles, subtitles: SubtitleConfig(moveHint: true), previewHold: true))
        let sample = try XCTUnwrap(held.subtitles)
        XCTAssertEqual(sample.model.visibleContent, .preview)
        XCTAssertTrue(sample.model.moveHintVisible, "the settings sample is a good moment for it")

        let locked = makeCoordinator()
        actions.removeAll()
        locked.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(locked: true, moveHint: true), previewHold: true))
        locked.update(recording())
        XCTAssertFalse(try XCTUnwrap(locked.subtitles).model.moveHintVisible, "locked subtitles cannot move")
        XCTAssertEqual(actions, [])
    }

    private func drain(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    // MARK: D13

    func testNoSyntheticTagInTheSubtitleBlock() {
        let metrics = SubtitleMetrics(fontScale: 1, maxLines: 2)
        let plain = SubtitleLines(rowId: "1", secondary: "Hi", primary: "你好", primaryIsTranslation: true)
        var synthetic = plain
        synthetic.synthetic = true
        XCTAssertEqual(SubtitleTextMeasurer.blockSize(content: .text, lines: synthetic, metrics: metrics, textWidth: 600),
                       SubtitleTextMeasurer.blockSize(content: .text, lines: plain, metrics: metrics, textWidth: 600),
                       "no room is taken by a 「AI 合成声音」 tag any more")
    }
}
