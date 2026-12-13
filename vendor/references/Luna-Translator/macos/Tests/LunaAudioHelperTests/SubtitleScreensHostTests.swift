import AppKit
import LunaAudioCore
@testable import LunaAudioHelper
import XCTest

/// Mac 多屏字幕 (capability subtitleScreens) on the helper side: one bottom-subtitle copy per chosen display, each at its
/// own saved position (M2-A), every hover-bar action applied to all copies and reported once (M3-A), copies following
/// displays plugged in / out, and the single copy unchanged without a choice. Screens, pointer and clock are injected.
@MainActor
final class SubtitleScreensHostTests: XCTestCase {
    private let screenA = SubtitleScreen(id: 101, frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                         visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 950))
    private let screenB = SubtitleScreen(id: 202, frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
                                         visibleFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1415))
    private let screenC = SubtitleScreen(id: 303, frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
                                         visibleFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1055))
    private let uuidA = "AAAAAAAA-0000-0000-0000-000000000101"
    private let uuidB = "BBBBBBBB-0000-0000-0000-000000000202"
    private let uuidC = "CCCCCCCC-0000-0000-0000-000000000303"
    private var live: [SubtitleScreen] = []
    private var clock = Date(timeIntervalSince1970: 1_000_000)
    private var pointer = CGPoint(x: -10_000, y: -10_000)
    private var actions: [IslandAction] = []
    private var coordinators: [CaptionSurfaceCoordinator] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "no display")
        live = [screenA, screenB, screenC]
    }

    override func tearDown() async throws {
        for coordinator in coordinators {
            coordinator.apply(IslandConfig(visible: false, previewHold: false, pinned: false, captionsOff: false))
        }
        coordinators.removeAll()
    }

    private func uuid(_ id: UInt32) -> String { [101: uuidA, 202: uuidB, 303: uuidC][id] ?? String(format: "DDDDDDDD-0000-0000-0000-%012d", id) }

    private func makeCoordinator() -> CaptionSurfaceCoordinator {
        let coordinator = CaptionSurfaceCoordinator()
        coordinator.now = { [unowned self] in clock }
        coordinator.island.model.now = { [unowned self] in clock }
        coordinator.onAction = { [unowned self] in actions.append($0) }
        coordinator.subtitleScreensProvider = { [unowned self] in
            live.enumerated().map { ScreenDescriptor(id: $1.id, uuid: uuid($1.id), name: "Display \($1.id)", isMain: $0 == 0) }
        }
        coordinator.configureSubtitles = { [unowned self] controller in
            controller.screensProvider = { [unowned self] in live }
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

    private func recording(_ text: String = "大家好") -> CaptionSnapshot {
        CaptionSnapshot(sessionId: "s", status: .recording, elapsedMs: 1000, display: .bilingual, rows: [
            CaptionRow(id: "1", source: "Hello everyone", translation: text, sourceDone: true, translationDone: true),
        ])
    }

    private func screen(of copy: SubtitleController) -> UInt32? {
        let anchor = SubtitleLayout.anchor(fromWindowFrame: copy.panelFrame)
        return live.first { $0.frame.contains(anchor) }?.id
    }

    private func copy(on id: UInt32, _ coordinator: CaptionSurfaceCoordinator) throws -> SubtitleController {
        try XCTUnwrap(coordinator.subtitleCopies.first { $0.pinnedDisplayId == id }, "no copy on \(id)")
    }

    // MARK: selection

    func testWithoutAChoiceOneCopyShowsAsBefore() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(preferredDisplayId: 202)))
        coordinator.update(recording())
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertEqual(coordinator.subtitleCopies.count, 1)
        XCTAssertNil(subtitles.pinnedDisplayId)
        XCTAssertNil(coordinator.subtitleDisplayIds)
        XCTAssertEqual(screen(of: subtitles), 202, "the preferred display, as before")
    }

    func testTwoOfThreeDisplaysEachShowACopyWithTheSameCaption() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(screens: .displays([uuidC, uuidA]))))
        coordinator.update(recording())
        XCTAssertEqual(coordinator.subtitleDisplayIds, [101, 303], "screen order, menu-bar display first")
        XCTAssertEqual(coordinator.subtitleCopies.count, 2)
        XCTAssertEqual(coordinator.subtitles?.pinnedDisplayId, 101)
        for (copy, id) in zip(coordinator.subtitleCopies, [UInt32(101), 303]) {
            XCTAssertTrue(copy.isShown)
            XCTAssertEqual(screen(of: copy), id)
            XCTAssertEqual(copy.model.lines, coordinator.subtitles?.model.lines, "identical text on every display")
        }
        XCTAssertTrue(coordinator.anySurfaceVisible)
    }

    func testFontBaseFollowsEachDisplay() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(screens: .all)))
        coordinator.update(recording())
        let small = try copy(on: 101, coordinator), large = try copy(on: 202, coordinator)
        XCTAssertEqual(small.model.screenFontBase, SubtitleLayout.primaryBase(screenSize: screenA.frame.size), accuracy: 0.01)
        XCTAssertEqual(large.model.screenFontBase, SubtitleLayout.primaryBase(screenSize: screenB.frame.size), accuracy: 0.01)
        XCTAssertGreaterThan(large.model.screenFontBase, small.model.screenFontBase)
        XCTAssertEqual(small.model.fontScale, large.model.fontScale, "A−/A+ is shared")
    }

    func testAllFollowsDisplaysPluggedInAndOut() throws {
        let coordinator = makeCoordinator()
        live = [screenA, screenB]
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(screens: .all)))
        coordinator.update(recording())
        XCTAssertEqual(coordinator.subtitleCopies.compactMap(\.pinnedDisplayId), [101, 202])
        live = [screenA, screenB, screenC]
        coordinator.syncSubtitleCopies()
        XCTAssertEqual(coordinator.subtitleCopies.compactMap(\.pinnedDisplayId), [101, 202, 303], "含之后接入的")
        let added = try copy(on: 303, coordinator)
        XCTAssertTrue(added.isShown, "a new copy shows at once")
        XCTAssertEqual(added.model.lines, coordinator.subtitles?.model.lines)
        live = [screenA, screenC]
        let gone = try copy(on: 202, coordinator)
        coordinator.syncSubtitleCopies()
        XCTAssertEqual(coordinator.subtitleCopies.compactMap(\.pinnedDisplayId), [101, 303])
        XCTAssertFalse(gone.isShown, "the unplugged display's copy is disposed")
    }

    func testAChosenDisplayUnpluggedDisappearsAndComesBack() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(screens: .displays([uuidB, uuidC]))))
        coordinator.update(recording())
        XCTAssertEqual(coordinator.subtitleCopies.compactMap(\.pinnedDisplayId), [202, 303])
        let primary = try XCTUnwrap(coordinator.subtitles)
        // The first chosen display (the primary copy's) is unplugged: the primary moves to the other one.
        live = [screenA, screenC]
        coordinator.syncSubtitleCopies()
        XCTAssertEqual(coordinator.subtitleCopies.count, 1)
        XCTAssertEqual(primary.pinnedDisplayId, 303)
        XCTAssertEqual(screen(of: primary), 303)
        // Every chosen display unplugged: one copy placed as before (never nothing).
        live = [screenA]
        coordinator.syncSubtitleCopies()
        XCTAssertNil(primary.pinnedDisplayId)
        XCTAssertTrue(primary.isShown)
        XCTAssertEqual(screen(of: primary), 101)
        // Both plugged back in: both copies again.
        live = [screenA, screenB, screenC]
        coordinator.syncSubtitleCopies()
        XCTAssertEqual(coordinator.subtitleCopies.compactMap(\.pinnedDisplayId), [202, 303])
        XCTAssertTrue(coordinator.subtitleCopies.allSatisfy(\.isShown))
    }

    func testOnlyTheBuiltInDisplayChangesNothing() throws {
        live = [screenA]
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(screens: .all)))
        coordinator.update(recording())
        XCTAssertEqual(coordinator.subtitleCopies.count, 1)
        XCTAssertEqual(coordinator.subtitles?.pinnedDisplayId, 101)
        XCTAssertEqual(screen(of: try XCTUnwrap(coordinator.subtitles)), 101)
    }

    // MARK: M2-A per-display positions

    func testEachCopyUsesItsOwnDisplaysPositionAndADragMovesOnlyThatCopy() throws {
        let coordinator = makeCoordinator()
        let placement = SubtitlePlacement(lastDisplayId: 101, positions: [303: SubtitlePosition(x: 0.5, y: 1)])
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles,
                                       subtitles: SubtitleConfig(placement: placement, screens: .displays([uuidA, uuidC]))))
        coordinator.update(recording())
        let onA = try copy(on: 101, coordinator), onC = try copy(on: 303, coordinator)
        XCTAssertFalse(onA.model.topDocked, "no saved position on A: the default bottom anchor")
        XCTAssertTrue(onC.model.topDocked, "C's saved position is the top edge")
        let frameA = onA.panelFrame
        // Drag the copy on C; drop it over display B: it stays on C (clamped), A does not move.
        actions.removeAll()
        onC.dragBeganForTests()
        onC.panelForTests.setFrameOrigin(CGPoint(x: screenC.frame.minX + 300, y: 200))
        onC.finishDrag()
        XCTAssertEqual(screen(of: onC), 303)
        XCTAssertEqual(onA.panelFrame, frameA, "only the dragged copy moves")
        guard case let .subtitlesMoved(displayId, _, _)? = actions.last else { return XCTFail("no move reported: \(actions)") }
        XCTAssertEqual(displayId, 303)
        XCTAssertNotNil(onA.model.placement.positions[303], "the shared placement learns C's position")
        XCTAssertNil(onA.model.placement.positions[101])
        let fromC = onC.panelFrame
        onC.dragBeganForTests()
        onC.panelForTests.setFrameOrigin(CGPoint(x: screenB.frame.midX, y: 300))
        onC.finishDrag()
        XCTAssertEqual(screen(of: onC), 303, "a copy never leaves its display")
        XCTAssertNotEqual(onC.panelFrame, fromC)
    }

    func testADockPresetForOneDisplayMovesOnlyThatCopy() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(screens: .displays([uuidA, uuidB]))))
        coordinator.update(recording())
        let onA = try copy(on: 101, coordinator), onB = try copy(on: 202, coordinator)
        let frameA = onA.panelFrame
        // Electron writes the preset as B's saved position (the page's dock row targets one display).
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(
            placement: SubtitlePlacement(lastDisplayId: 202, positions: [202: SubtitlePosition(x: 0.5, y: 1)]))))
        XCTAssertTrue(onB.model.topDocked)
        XCTAssertFalse(onA.model.topDocked)
        XCTAssertEqual(onA.panelFrame, frameA)
    }

    // MARK: M3-A shared hover-bar actions

    func testEveryCopyHasTheHoverBarAndItsActionsApplyToAll() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles,
                                       subtitles: SubtitleConfig(backdrop: false, fontScale: 1, alignment: .center, opacity: 1,
                                                                 screens: .displays([uuidA, uuidB, uuidC]))))
        coordinator.update(recording())
        let second = try copy(on: 202, coordinator)
        // Hover the second copy: its own bar shows (and takes the mouse there only).
        pointer = CGPoint(x: second.contentRect.midX, y: second.contentRect.midY)
        second.handleMouse(type: .mouseMoved)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(second.model.barVisible)
        XCTAssertFalse(try copy(on: 101, coordinator).model.barVisible)
        actions.removeAll()
        second.model.stepFont(1)
        second.model.toggleBackdrop()
        second.model.cycleAlignment()
        second.model.cycleOpacity()
        XCTAssertEqual(actions, [.subtitlesFontScaleChanged(1.1), .subtitlesBackdropChanged(true), .subtitlesAlignmentChanged(.right),
                                 .subtitlesOpacityChanged(0.75)], "reported once each")
        for copy in coordinator.subtitleCopies {
            XCTAssertEqual(copy.model.fontScale, 1.1, accuracy: 1e-9)
            XCTAssertTrue(copy.model.backdrop)
            XCTAssertEqual(copy.model.alignment, .right)
            XCTAssertEqual(copy.model.opacity, 0.75, accuracy: 1e-9)
        }
        // A config from before the change is stale on every copy alike; the echo confirms it.
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(fontScale: 1)))
        XCTAssertTrue(coordinator.subtitleCopies.allSatisfy { abs($0.model.fontScale - 1.1) < 1e-9 })
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(fontScale: 1.1)))
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(fontScale: 1.3)))
        XCTAssertTrue(coordinator.subtitleCopies.allSatisfy { abs($0.model.fontScale - 1.3) < 1e-9 }, "the page's later change reaches all")
        // Lock on the third copy locks all (click-through everywhere); 解锁 on the first unlocks all.
        actions.removeAll()
        try copy(on: 303, coordinator).model.lock()
        XCTAssertEqual(actions, [.subtitlesLockChanged(true)])
        XCTAssertTrue(coordinator.subtitleCopies.allSatisfy { $0.model.locked && $0.panelIgnoresMouse && !$0.model.barVisible })
        try copy(on: 101, coordinator).model.unlock()
        XCTAssertEqual(actions, [.subtitlesLockChanged(true), .subtitlesLockChanged(false)])
        XCTAssertTrue(coordinator.subtitleCopies.allSatisfy { !$0.model.locked })
        // ✕ on any copy closes every copy.
        actions.removeAll()
        second.model.close()
        XCTAssertEqual(actions, [.subtitlesClose])
        XCTAssertTrue(coordinator.subtitleCopies.allSatisfy { !$0.isShown })
    }

    /// 第41条: ✕ on the hover bar of a settings sample closes it at once on every copy, with the pointer still on the
    /// bar (a sample otherwise lasts as long as its bar is hovered); 关闭 from the settings does the same.
    func testCloseOnAHoveredSampleHidesEveryCopyAtOnce() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: false, surface: .subtitles, subtitles: SubtitleConfig(preview: true, screens: .displays([uuidA, uuidB]))))
        XCTAssertEqual(coordinator.subtitleCopies.count, 2)
        XCTAssertTrue(coordinator.subtitleCopies.allSatisfy { $0.isShown && $0.model.visibleContent == .preview })
        let second = try copy(on: 202, coordinator)
        pointer = CGPoint(x: second.contentRect.midX, y: second.contentRect.midY)
        second.handleMouse(type: .mouseMoved)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(second.model.barVisible)
        clock += 6
        second.refreshContent()
        XCTAssertEqual(second.model.visibleContent, .preview, "the hovered sample outlives its 5 s")
        actions.removeAll()
        second.model.close()
        XCTAssertEqual(actions, [.subtitlesClose])
        XCTAssertTrue(coordinator.captionsOff)
        for copy in coordinator.subtitleCopies {
            XCTAssertFalse(copy.isShown, "copy \(copy.pinnedDisplayId ?? 0) hidden at once")
            XCTAssertFalse(copy.model.barVisible)
            XCTAssertNil(copy.model.previewUntil)
            XCTAssertEqual(copy.model.visibleContent, .none)
        }
        // The pointer keeps moving over where the bar was: nothing comes back; a display plugged in later is not
        // seeded with the sample either.
        second.handleMouse(type: .mouseMoved)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertFalse(second.isShown)
        coordinator.apply(IslandConfig(visible: false, subtitles: SubtitleConfig(screens: .displays([uuidA, uuidB, uuidC]))))
        XCTAssertTrue(coordinator.subtitleCopies.allSatisfy { !$0.isShown && $0.model.previewUntil == nil })

        // 关闭 from the settings page (captions off) while a fresh sample is hovered: hidden at once too.
        clock += 2
        coordinator.apply(IslandConfig(visible: false, surface: .subtitles, subtitles: SubtitleConfig(preview: true), captionsOff: false))
        let first = try copy(on: 101, coordinator)
        XCTAssertTrue(first.isShown)
        pointer = CGPoint(x: first.contentRect.midX, y: first.contentRect.midY)
        first.handleMouse(type: .mouseMoved)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(first.model.barVisible)
        coordinator.apply(IslandConfig(visible: false, surface: .island))
        XCTAssertTrue(coordinator.subtitleCopies.allSatisfy { !$0.isShown && !$0.model.barVisible && $0.model.previewUntil == nil })
    }

    func testPauseAndDisplayPickOnACopyAreSharedToo() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .both, subtitles: SubtitleConfig(screens: .all)))
        coordinator.update(recording())
        actions.removeAll()
        let third = try copy(on: 303, coordinator)
        third.model.togglePause()
        XCTAssertEqual(actions, [.pause], "one pause for the session")
        third.model.pickDisplay(.translation)
        XCTAssertTrue(coordinator.subtitleCopies.allSatisfy { $0.model.display == .translation })
        XCTAssertEqual(coordinator.island.model.display, .translation)
    }

    func testMoveHintShowsOnceInAll() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(moveHint: true, screens: .all),
                                       previewHold: true))
        coordinator.update(recording())
        XCTAssertEqual(actions.filter { $0 == .subtitlesMoveHintSeen }.count, 1)
        XCTAssertEqual(coordinator.subtitleCopies.filter(\.model.moveHintVisible).count, 1, "on one copy only")
        live = [screenA, screenB, screenC, SubtitleScreen(id: 404, frame: CGRect(x: 0, y: 2000, width: 1920, height: 1080),
                                                           visibleFrame: CGRect(x: 0, y: 2000, width: 1920, height: 1055))]
        coordinator.syncSubtitleCopies()
        coordinator.update(recording("第二句"))
        XCTAssertEqual(actions.filter { $0 == .subtitlesMoveHintSeen }.count, 1, "a later copy never shows it again")
        XCTAssertFalse(try copy(on: 404, coordinator).model.moveHintVisible)
    }

    func testIslandReserveAppliesOnlyOnTheIslandsDisplay() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(
            placement: SubtitlePlacement(positions: [101: SubtitlePosition(x: 0.5, y: 1), 202: SubtitlePosition(x: 0.5, y: 1)]),
            screens: .displays([uuidA, uuidB]))))
        coordinator.update(recording())
        let onA = try copy(on: 101, coordinator), onB = try copy(on: 202, coordinator)
        let topA = onA.panelFrame.maxY, topB = onB.panelFrame.maxY
        for copy in coordinator.subtitleCopies { copy.islandReserve = (displayId: 101, height: 60) }
        XCTAssertLessThan(onA.panelFrame.maxY, topA - 30, "the copy under the island keeps clear of it")
        XCTAssertEqual(onB.panelFrame.maxY, topB, accuracy: 0.5, "the other display has no island")
    }

    // MARK: review fixes (2026-11-23)

    func testUseSubtitlesFromTheIslandMenuCreatesEveryChosenCopyAtOnce() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .island, subtitles: SubtitleConfig(screens: .displays([uuidB, uuidC]))))
        coordinator.update(recording())
        XCTAssertNil(coordinator.subtitles, "the island only: no subtitles created yet in this helper run")
        // 改用底部字幕 in the island menu (reapplyVisibility creates the subtitles), before Electron's echo.
        coordinator.island.onAction?(.useSubtitles)
        XCTAssertEqual(coordinator.surface, .subtitles)
        XCTAssertEqual(coordinator.subtitleCopies.compactMap(\.pinnedDisplayId), [202, 303], "every chosen copy, no jump later")
        XCTAssertEqual(coordinator.subtitleCopies.count, 2)
        for (copy, id) in zip(coordinator.subtitleCopies, [UInt32(202), 303]) {
            XCTAssertTrue(copy.isShown)
            XCTAssertEqual(screen(of: copy), id)
        }
        // Electron's echo changes nothing.
        let frames = coordinator.subtitleCopies.map(\.panelFrame)
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(screens: .displays([uuidB, uuidC]))))
        XCTAssertEqual(coordinator.subtitleCopies.map(\.panelFrame), frames)
    }

    func testACopyAddedWhileAnEchoIsInFlightKeepsTheNewValue() throws {
        live = [screenA, screenB]
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(fontScale: 1, screens: .all)))
        coordinator.update(recording())
        try copy(on: 202, coordinator).model.stepFont(1)
        XCTAssertTrue(coordinator.subtitleCopies.allSatisfy { abs($0.model.fontScale - 1.1) < 1e-9 })
        // A display is plugged in, and a config from before A+ arrives: C's copy is created in that same pass.
        live = [screenA, screenB, screenC]
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(fontScale: 1)))
        XCTAssertEqual(coordinator.subtitleCopies.compactMap(\.pinnedDisplayId), [101, 202, 303])
        for copy in coordinator.subtitleCopies {
            XCTAssertEqual(copy.model.fontScale, 1.1, accuracy: 1e-9, "copy on \(copy.pinnedDisplayId ?? 0) keeps the new size")
        }
        XCTAssertNotNil(coordinator.reapplyAt, "the dropped value is settled once the window ends")
        // The echo confirms it on every copy; the page's later change reaches the new copy too.
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(fontScale: 1.1)))
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(fontScale: 1.3)))
        XCTAssertTrue(coordinator.subtitleCopies.allSatisfy { abs($0.model.fontScale - 1.3) < 1e-9 })
    }

    func testTheScreenParametersNotificationAddsAndRemovesCopies() throws {
        live = [screenA, screenB]
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(screens: .all)))
        coordinator.update(recording())
        XCTAssertEqual(coordinator.subtitleCopies.compactMap(\.pinnedDisplayId), [101, 202])
        live = [screenA, screenB, screenC]
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(coordinator.subtitleCopies.compactMap(\.pinnedDisplayId), [101, 202, 303], "plugged in: a copy appears")
        XCTAssertTrue(try copy(on: 303, coordinator).isShown)
        live = [screenA]
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(coordinator.subtitleCopies.compactMap(\.pinnedDisplayId), [101], "unplugged: their copies go")
    }

    func testAChosenCopyDraggedOverAnotherDisplayShowsNoGuideThereAndIsClampedBack() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(screens: .displays([uuidA, uuidB]))))
        coordinator.update(recording())
        let onA = try copy(on: 101, coordinator)
        let width = onA.panelFrame.width, y = onA.panelFrame.minY + 200
        onA.dragBeganForTests()
        // Over B's centre line: an unpinned copy would snap to B there; a copy chosen for A shows no guide on B.
        onA.panelForTests.setFrameOrigin(CGPoint(x: screenB.visibleFrame.midX - width / 2, y: y))
        onA.dragMovedForTests()
        XCTAssertFalse(onA.snapGuideVisible)
        // Over its own display's centre line it does.
        onA.panelForTests.setFrameOrigin(CGPoint(x: screenA.visibleFrame.midX - width / 2 + 10, y: y))
        onA.dragMovedForTests()
        XCTAssertTrue(onA.snapGuideVisible)
        XCTAssertEqual(onA.snapGuideRect, SubtitleLayout.centreGuideRect(in: screenA))
        // Dropped over B: clamped back onto A.
        onA.panelForTests.setFrameOrigin(CGPoint(x: screenB.visibleFrame.midX - width / 2, y: y))
        onA.finishDrag()
        XCTAssertEqual(screen(of: onA), 101)
        XCTAssertEqual(onA.pinnedDisplayId, 101)
        XCTAssertFalse(onA.snapGuideVisible)
    }

    func testADisposedCopyReleasesItsMonitorsAndObserversAndIsFreed() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(screens: .all)))
        coordinator.update(recording())
        weak var gone: SubtitleController?
        try autoreleasepool {
            let onC = try copy(on: 303, coordinator)
            // Hover it so its pointer monitors and timers are live.
            pointer = CGPoint(x: onC.contentRect.midX, y: onC.contentRect.midY)
            onC.handleMouse(type: .mouseMoved)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            XCTAssertGreaterThan(onC.liveRegistrationsForTests, 0)
            live = [screenA, screenB]
            coordinator.syncSubtitleCopies()
            XCTAssertFalse(onC.isShown)
            XCTAssertEqual(onC.liveRegistrationsForTests, 0, "monitors, observers and the disarm timer released")
            gone = onC
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertNil(gone, "nothing keeps a disposed copy alive")
        XCTAssertEqual(coordinator.subtitleCopies.count, 2)
    }

    func testCapabilityIsAdvertised() {
        XCTAssertTrue(HelperSession.capabilities(qrScreen: false).contains(HelperCapability.subtitleScreens))
    }
}
