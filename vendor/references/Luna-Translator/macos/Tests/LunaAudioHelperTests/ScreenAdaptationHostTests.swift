import AppKit
import LunaAudioCore
@testable import LunaAudioHelper
import XCTest

/// Screen-size adaptation on the live controllers: edge sentinels, per-screen font, em-capped column, corner
/// pinning, line trim, screen drift, island sizes. Screens, pointer and clock are injected.
@MainActor
final class ScreenAdaptationHostTests: XCTestCase {
    private let fixture = SubtitleScreen(id: 101, frame: CGRect(x: 0, y: 0, width: 2560, height: 1080),
                                         visibleFrame: CGRect(x: 0, y: 70, width: 2560, height: 985))
    private let big = SubtitleScreen(id: 101, frame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
                                     visibleFrame: CGRect(x: 0, y: 70, width: 2560, height: 1346))
    private let laptop = SubtitleScreen(id: 202, frame: CGRect(x: 2560, y: 0, width: 1440, height: 900),
                                        visibleFrame: CGRect(x: 2560, y: 70, width: 1440, height: 806))
    private var screens: [SubtitleScreen] = []
    private var clock = Date(timeIntervalSince1970: 2_000_000)
    private var actions: [IslandAction] = []
    private var coordinators: [CaptionSurfaceCoordinator] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "no display")
        screens = [fixture]
        actions = []
    }

    override func tearDown() async throws {
        for coordinator in coordinators { coordinator.apply(IslandConfig(visible: false)) }
        coordinators.removeAll()
    }

    private func drain(_ seconds: TimeInterval = 0.05) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func makeCoordinator(main: UInt32 = 101) -> CaptionSurfaceCoordinator {
        let coordinator = CaptionSurfaceCoordinator()
        coordinator.now = { [unowned self] in clock }
        coordinator.onAction = { [unowned self] in actions.append($0) }
        coordinator.configureSubtitles = { [unowned self] controller in
            controller.screensProvider = { [unowned self] in screens }
            controller.mainDisplayIdProvider = { main }
            controller.mouseLocation = { CGPoint(x: -10_000, y: -10_000) }
            controller.model.now = { [unowned self] in clock }
            controller.revealDelay = 0
            controller.hideDelay = 0
            controller.fadeInDuration = 0
        }
        coordinators.append(coordinator)
        return coordinator
    }

    private func recording(_ text: String = "大家好") -> CaptionSnapshot {
        CaptionSnapshot(sessionId: "s", status: .recording, elapsedMs: 1000, display: .translation, ttsEnabled: false, rows: [
            CaptionRow(id: "1", source: "Hello", translation: text, sourceDone: true, translationDone: true),
        ])
    }

    private func anchor(_ subtitles: SubtitleController) -> CGPoint { SubtitleLayout.anchor(fromWindowFrame: subtitles.panelFrame) }

    /// Drags the panel so its anchor lands at `target` (screen coordinates) and drops it.
    private func drag(_ subtitles: SubtitleController, to target: CGPoint) {
        subtitles.dragBeganForTests()
        let frame = subtitles.panelFrame
        let now = anchor(subtitles)
        subtitles.panelForTests.setFrameOrigin(CGPoint(x: frame.minX + target.x - now.x, y: frame.minY + target.y - now.y))
        subtitles.dragMovedForTests()
        subtitles.finishDrag()
    }

    // MARK: (1) edge sentinels

    func testTopDockSurvivesIslandFontLinesAndScreenChanges() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        coordinator.update(recording())
        subtitles.islandReserve = (101, 54)
        let metrics = subtitles.model.metrics
        let clampTop = fixture.visibleFrame.maxY - 54 - metrics.windowHeight + SubtitleMetrics.edge
        actions.removeAll()
        drag(subtitles, to: CGPoint(x: fixture.visibleFrame.midX, y: clampTop - 20))
        guard case let .subtitlesMoved(displayId, x, y)? = actions.last else { return XCTFail("\(actions)") }
        XCTAssertEqual(displayId, 101)
        XCTAssertEqual(x, 0.5, accuracy: 1e-6)
        XCTAssertEqual(y, 1, "a drop 20 pt below the top clamp is saved as the top sentinel")
        XCTAssertTrue(subtitles.model.topDocked)
        XCTAssertEqual(subtitles.panelFrame.maxY, fixture.visibleFrame.maxY - 54, accuracy: 0.5, "snapped to the top at once")

        // The island hides: the subtitles move up to the menu bar instead of undocking.
        subtitles.islandReserve = nil
        XCTAssertTrue(subtitles.model.topDocked)
        XCTAssertEqual(subtitles.panelFrame.maxY, fixture.visibleFrame.maxY, accuracy: 0.5)

        // 行数 2 → 1 shrinks the window by 62 pt (more than the 24 pt tolerance).
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(maxLines: 1)))
        XCTAssertEqual(subtitles.model.metrics.maxLines, 1)
        XCTAssertTrue(subtitles.model.topDocked)
        XCTAssertEqual(subtitles.panelFrame.maxY, fixture.visibleFrame.maxY, accuracy: 0.5)

        // Two A− steps.
        subtitles.model.stepFont(-1)
        subtitles.model.stepFont(-1)
        XCTAssertEqual(subtitles.model.fontScale, 0.8, accuracy: 1e-9)
        XCTAssertTrue(subtitles.model.topDocked)
        XCTAssertEqual(subtitles.panelFrame.maxY, fixture.visibleFrame.maxY, accuracy: 0.5)

        // A taller visible frame (smaller Dock), reported by didChangeScreenParameters.
        let taller = SubtitleScreen(id: 101, frame: fixture.frame, visibleFrame: CGRect(x: 0, y: 4, width: 2560, height: 1051))
        screens = [taller]
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        drain()
        XCTAssertTrue(subtitles.model.topDocked)
        XCTAssertEqual(subtitles.panelFrame.maxY, taller.visibleFrame.maxY, accuracy: 0.5)
    }

    func testBottomAndSideDropsAreSavedAsSentinels() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        coordinator.update(recording())
        actions.removeAll()
        drag(subtitles, to: CGPoint(x: -400, y: -300))
        guard case let .subtitlesMoved(_, x, y)? = actions.last else { return XCTFail("\(actions)") }
        XCTAssertEqual(x, 0, "dropped against the left clamp: pinned left")
        XCTAssertEqual(y, 0, "dropped against the bottom clamp")
        XCTAssertEqual(subtitles.model.edgePinned, .left)
        // The whole column is on screen, 8 pt from the left edge.
        let a = anchor(subtitles)
        XCTAssertEqual(a.x - subtitles.model.textWidth / 2 - SubtitleMetrics.platePadH, fixture.visibleFrame.minX + SubtitleMetrics.edge, accuracy: 0.5)
        XCTAssertEqual(a.y, fixture.visibleFrame.minY + SubtitleMetrics.edge, accuracy: 0.5)

        // Dragged away from the edge: a plain position again.
        drag(subtitles, to: CGPoint(x: 1500, y: 400))
        guard case let .subtitlesMoved(_, x2, y2)? = actions.last else { return XCTFail("\(actions)") }
        XCTAssertNil(subtitles.model.edgePinned)
        XCTAssertEqual(x2, (1500 - fixture.visibleFrame.minX) / fixture.visibleFrame.width, accuracy: 1e-3)
        XCTAssertEqual(y2, (400 - fixture.visibleFrame.minY) / fixture.visibleFrame.height, accuracy: 1e-3)
    }

    func testFreeDropNearThePinnedPlaceIsNotPinnedButAPinnedColumnStaysPinned() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        coordinator.update(recording())
        XCTAssertNil(subtitles.model.edgePinned)
        // Where a left-pinned column's anchor would sit, + 10 pt: inside the 24 pt drift band.
        let metrics = subtitles.model.metrics
        let pinned = SubtitleLayout.clampAnchor(CGPoint(x: 0, y: 400), metrics: metrics, in: fixture, barWidth: subtitles.model.barTargetWidth,
                                                edgePinned: .left, fraction: subtitles.model.width.fraction)
        let band = CGPoint(x: pinned.x + 10, y: 400)
        actions.removeAll()
        drag(subtitles, to: band)
        guard case let .subtitlesMoved(_, x, _)? = actions.last else { return XCTFail("\(actions)") }
        XCTAssertNil(subtitles.model.edgePinned, "a free drop is never pinned by the drift band")
        XCTAssertEqual(x, (band.x - fixture.visibleFrame.minX) / fixture.visibleFrame.width, accuracy: 1e-3)
        XCTAssertEqual(anchor(subtitles).x, band.x, accuracy: 0.5, "the column stays where it was dropped")
        XCTAssertEqual(subtitles.model.effectiveAlignment, .center)

        // Pinned (dropped against the left clamp), then dragged up with 10 pt of sideways drift: still pinned.
        drag(subtitles, to: CGPoint(x: -400, y: 300))
        XCTAssertEqual(subtitles.model.edgePinned, .left)
        drag(subtitles, to: CGPoint(x: anchor(subtitles).x + 10, y: 500))
        guard case let .subtitlesMoved(_, x2, _)? = actions.last else { return XCTFail("\(actions)") }
        XCTAssertEqual(x2, 0)
        XCTAssertEqual(subtitles.model.edgePinned, .left)
    }

    // MARK: (2) font per screen

    func testPortraitDisplayKeepsTheBaseFont() throws {
        let portrait = SubtitleScreen(id: 101, frame: CGRect(x: 0, y: 0, width: 1080, height: 1920),
                                      visibleFrame: CGRect(x: 0, y: 70, width: 1080, height: 1826))
        screens = [portrait]
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertEqual(subtitles.model.metrics.primaryFontSize, 30, "the column is 60 % of 1080 pt: no big-screen font")
    }

    func testFontBaseFollowsTheScreen() throws {
        screens = [big]
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertEqual(subtitles.model.metrics.primaryFontSize, 38)
        // (The panel frame is rounded to whole points.)
        XCTAssertEqual(subtitles.panelFrame.height, SubtitleMetrics(fontScale: 1, primaryBase: 38).windowHeight, accuracy: 1)

        // The same display switched to 1440x900.
        let scaled = SubtitleScreen(id: 101, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                    visibleFrame: CGRect(x: 0, y: 70, width: 1440, height: 806))
        screens = [scaled]
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        drain()
        XCTAssertEqual(subtitles.model.metrics.primaryFontSize, 30)
        XCTAssertEqual(subtitles.panelFrame.height, SubtitleMetrics(fontScale: 1).windowHeight, accuracy: 0.5)

        // A test / caller can pin the base.
        subtitles.fontBaseProvider = { _ in 32 }
        subtitles.relayout()
        XCTAssertEqual(subtitles.model.metrics.primaryFontSize, 32)
    }

    func testFontChangesOnlyWhenADragEndsOnAnotherDisplay() throws {
        screens = [big, laptop]
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        coordinator.update(recording())
        XCTAssertEqual(subtitles.currentScreen?.id, 101)
        XCTAssertEqual(subtitles.model.metrics.primaryFontSize, 38)
        subtitles.dragBeganForTests()
        let frame = subtitles.panelFrame
        let target = CGPoint(x: laptop.visibleFrame.midX + 100, y: laptop.visibleFrame.minY + 200)
        let now = anchor(subtitles)
        subtitles.panelForTests.setFrameOrigin(CGPoint(x: frame.minX + target.x - now.x, y: frame.minY + target.y - now.y))
        subtitles.dragMovedForTests()
        subtitles.relayout() // ignored while dragging
        XCTAssertEqual(subtitles.model.metrics.primaryFontSize, 38, "no size jump under the pointer")
        subtitles.finishDrag()
        XCTAssertEqual(subtitles.currentScreen?.id, 202)
        XCTAssertEqual(subtitles.model.metrics.primaryFontSize, 30)
        XCTAssertEqual(subtitles.panelFrame.height, SubtitleMetrics(fontScale: 1, display: .translation).windowHeight, accuracy: 0.5)
    }

    // MARK: (3) em-capped column

    func testColumnIsCappedInEmsOnWideScreens() throws {
        screens = [big]
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(width: .wide)))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertEqual(subtitles.model.textWidth, 1672, accuracy: 0.5, "44 em of 38 pt, not 80 % of 2560")
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(width: .standard)))
        XCTAssertEqual(subtitles.model.textWidth, 1216, accuracy: 0.5)
        // A+ widens the cap with the font (characters per line stay about the same).
        subtitles.model.stepFont(2)
        XCTAssertEqual(subtitles.model.textWidth, 32 * 38 * 1.2, accuracy: 0.5)
    }

    // MARK: (4) corner presets

    func testBottomLeftPresetHugsTheCorner() throws {
        screens = [big]
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(
            width: .wide, placement: SubtitlePlacement(lastDisplayId: 101, positions: [101: SubtitlePosition(x: 0, y: 0.08)])
        )))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        coordinator.update(recording())
        XCTAssertEqual(subtitles.model.edgePinned, .left)
        XCTAssertEqual(subtitles.model.alignment, .center, "the saved alignment is untouched")
        XCTAssertEqual(subtitles.model.effectiveAlignment, .left)
        XCTAssertEqual(subtitles.model.textWidth, 1672, accuracy: 0.5, "the wide preset applies at the corner")
        let a = anchor(subtitles)
        let columnMinX = a.x - subtitles.model.textWidth / 2 - SubtitleMetrics.platePadH
        XCTAssertEqual(columnMinX, big.visibleFrame.minX + SubtitleMetrics.edge, accuracy: 0.5)
        XCTAssertFalse(subtitles.contentRect.isNull)
        // contentRect is the plate (text + platePadH): it starts at the column's left edge, the text platePadH inside.
        XCTAssertEqual(subtitles.contentRect.minX, columnMinX, accuracy: 0.5, "a short line sits at the corner")
        XCTAssertLessThan(subtitles.contentRect.width, subtitles.model.textWidth / 2, "a short line")
        XCTAssertTrue(big.visibleFrame.contains(subtitles.panelFrame))

        // 屏幕右下 mirrors it; a user-picked 左对齐 wins over the pin.
        clock += 2
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(
            alignment: .left, placement: SubtitlePlacement(lastDisplayId: 101, positions: [101: SubtitlePosition(x: 1, y: 0.08)])
        )))
        XCTAssertEqual(subtitles.model.edgePinned, .right)
        XCTAssertEqual(subtitles.model.effectiveAlignment, .left)
        let b = anchor(subtitles)
        XCTAssertEqual(b.x + subtitles.model.textWidth / 2 + SubtitleMetrics.platePadH, big.visibleFrame.maxX - SubtitleMetrics.edge, accuracy: 0.5)
    }

    func testAlignmentButtonFollowsThePinnedCorner() throws {
        screens = [big]
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(
            placement: SubtitlePlacement(lastDisplayId: 101, positions: [101: SubtitlePosition(x: 0, y: 0.08)])
        )))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        coordinator.update(recording())
        XCTAssertEqual(subtitles.model.edgePinned, .left)
        XCTAssertEqual(subtitles.model.alignment, .center)
        // The button shows what is drawn (左), not the saved 居中.
        XCTAssertEqual(SubtitleHoverBar.alignmentSymbol(subtitles.model.effectiveAlignment), "text.alignleft")
        XCTAssertEqual(SubtitleHoverBar.alignmentHelp(subtitles.model.effectiveAlignment, locale: subtitles.model.locale),
                       Strings.format("字幕对齐：{0}", subtitles.model.locale, SubtitleAlignment.left.label(subtitles.model.locale)))
        // Every click visibly changes the text: 左 → 右 → 左 (居中 would look like 左 here).
        actions.removeAll()
        var drawn = subtitles.model.effectiveAlignment
        for expected in [SubtitleAlignment.right, .left, .right] {
            clock += 2
            subtitles.model.cycleAlignment()
            XCTAssertNotEqual(subtitles.model.effectiveAlignment, drawn)
            XCTAssertEqual(subtitles.model.effectiveAlignment, expected)
            drawn = subtitles.model.effectiveAlignment
        }
        let sent: [SubtitleAlignment] = actions.compactMap { action -> SubtitleAlignment? in
            if case let .subtitlesAlignmentChanged(a) = action { return a }
            return nil
        }
        XCTAssertEqual(sent, [.right, .left, .right])
    }

    // MARK: (6) line trim

    func testShortScreensTrimTheLinesForDisplayOnly() throws {
        screens = [SubtitleScreen(id: 101, frame: CGRect(x: 0, y: 0, width: 1280, height: 800),
                                  visibleFrame: CGRect(x: 0, y: 70, width: 1280, height: 705))]
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(fontScale: 1.6, maxLines: 3)))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertEqual(subtitles.model.maxLines, 3, "the saved setting stays")
        XCTAssertEqual(subtitles.model.metrics.maxLines, 2)
        XCTAssertEqual(subtitles.panelFrame.height, SubtitleMetrics(fontScale: 1.6, maxLines: 2).windowHeight, accuracy: 1)
        XCTAssertFalse(actions.contains { if case .subtitlesMoved = $0 { return true } else { return false } })
        // The island showing does not change the line count.
        subtitles.islandReserve = (101, 54)
        XCTAssertEqual(subtitles.model.metrics.maxLines, 2)
        // A taller screen gives the third line back.
        screens = [SubtitleScreen(id: 101, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                  visibleFrame: CGRect(x: 0, y: 70, width: 1440, height: 806))]
        subtitles.relayout()
        XCTAssertEqual(subtitles.model.metrics.maxLines, 3)
    }

    // MARK: (7) screen drift

    func testVisibleFrameDriftRelaysOutOnRefresh() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        XCTAssertEqual(anchor(subtitles).y, SubtitleLayout.defaultAnchor(screen: fixture).y, accuracy: 0.5)
        XCTAssertFalse(subtitles.relayoutIfScreenDrifted(), "nothing moved")
        // The Dock auto-hides (70 → 4 pt) without a screen-parameters notification.
        let moved = SubtitleScreen(id: 101, frame: fixture.frame, visibleFrame: CGRect(x: 0, y: 4, width: 2560, height: 1051))
        screens = [moved]
        subtitles.refreshContent()
        XCTAssertEqual(subtitles.currentScreen, moved)
        XCTAssertEqual(anchor(subtitles).y, moved.visibleFrame.minY + SubtitleLayout.bottomFraction * moved.frame.height, accuracy: 0.5)
        XCTAssertFalse(subtitles.relayoutIfScreenDrifted())
    }

    // MARK: (5) island

    func testIslandPillAndPanelOnBigScreens() {
        let pill = IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 3440, height: 1440), hasNotch: false, notchSize: .zero)
        let model = IslandViewModel(geometry: pill)
        model.apply(IslandConfig(visible: true))
        model.apply(CaptionSnapshot(sessionId: "s", status: .recording))
        XCTAssertEqual(model.closedSize.width, 460)
        model.apply(IslandConfig(visible: true, width: .narrow))
        XCTAssertEqual(model.closedSize.width, 368)
        model.apply(IslandConfig(visible: true, width: .wide))
        XCTAssertEqual(model.closedSize.width, 598)
        let small = IslandViewModel(geometry: IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080), hasNotch: false, notchSize: .zero))
        small.apply(CaptionSnapshot(sessionId: "s", status: .recording))
        XCTAssertEqual(small.closedSize.width, 340, "1920: menu bar room for app menus")

        let fixtures = [
            IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), hasNotch: false, notchSize: .zero),
            IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), hasNotch: true, notchSize: CGSize(width: 185, height: 32)),
            IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1728, height: 1117), hasNotch: true, notchSize: CGSize(width: 224, height: 32)),
            IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080), hasNotch: false, notchSize: .zero),
            pill,
        ]
        for geometry in fixtures {
            for fs: CGFloat in [1, 1.5, 2] {
                let m = IslandViewModel(geometry: geometry)
                m.apply(IslandConfig(visible: true, fontScale: Double(fs)))
                let frame = IslandController.windowFrame(screenFrame: geometry.screenFrame, openedHeight: m.openedSize.height)
                XCTAssertGreaterThanOrEqual(frame.height, m.openedSize.height, "\(geometry.screenFrame.size) fs \(fs)")
                XCTAssertEqual(frame.maxY, geometry.screenFrame.maxY)
                XCTAssertEqual(frame.width, geometry.screenFrame.width)
                XCTAssertLessThanOrEqual(m.openedSize.height, geometry.screenFrame.height * 0.75)
            }
        }
        let tall = IslandViewModel(geometry: IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 2560, height: 1440), hasNotch: false, notchSize: .zero))
        XCTAssertEqual(tall.openedSize.height, 30 + 52 + 518.4 + 14, accuracy: 1e-6, "the opened list grows with the screen")
    }

    func testIslandGeometryOverrideMovesThePanelAndTheReserve() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .both))
        let island = coordinator.island
        let geometry = IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 2560, height: 1440), hasNotch: false, notchSize: .zero)
        island.geometryOverride = (geometry, 101, 24)
        XCTAssertEqual(island.model.geometry, geometry)
        XCTAssertEqual(island.panelFrame.width, 2560)
        XCTAssertEqual(island.panelFrame.maxY, 1440)
        let reserve = try XCTUnwrap(coordinator.subtitles?.islandReserve)
        XCTAssertEqual(reserve.displayId, 101, "the coordinator re-syncs the reserve when the island's screen changes")
        XCTAssertEqual(reserve.height, island.model.closedMaxHeight - 24 + 4, accuracy: 1e-6)
        // A larger font grows the opened island: the panel follows.
        coordinator.apply(IslandConfig(visible: true, fontScale: 1.5))
        drain()
        XCTAssertGreaterThanOrEqual(island.panelFrame.height, island.model.openedSize.height)
        XCTAssertEqual(island.panelFrame.height, IslandMetrics.panelHeight(screenHeight: 1440, openedHeight: island.model.openedSize.height), accuracy: 0.5)
    }

    func testDemoVirtualScreen() {
        XCTAssertEqual(IslandDemo.VirtualScreen.parse("1512x982"), CGSize(width: 1512, height: 982))
        XCTAssertEqual(IslandDemo.VirtualScreen.parse("3440X1440"), CGSize(width: 3440, height: 1440))
        XCTAssertNil(IslandDemo.VirtualScreen.parse("1512"))
        XCTAssertNil(IslandDemo.VirtualScreen.parse("10x10"))
        let notched = IslandDemo.VirtualScreen(size: CGSize(width: 1728, height: 1117), displayId: 7)
        XCTAssertTrue(notched.islandGeometry.hasNotch)
        XCTAssertEqual(notched.islandGeometry.notchSize.width, 224)
        XCTAssertEqual(notched.subtitleScreen.visibleFrame, CGRect(x: 0, y: 70, width: 1728, height: 1117 - 70 - 38))
        let plain = IslandDemo.VirtualScreen(size: CGSize(width: 1920, height: 1080), displayId: 7)
        XCTAssertFalse(plain.islandGeometry.hasNotch)
        XCTAssertEqual(plain.menuBarHeight, 24)
        XCTAssertTrue(IslandDemo.VirtualScreen(size: CGSize(width: 1920, height: 1080), notchWidth: 200, displayId: 7).islandGeometry.hasNotch)
    }

    func testReadyAdvertisesSubtitleAutoSize() {
        XCTAssertTrue(HelperSession.capabilities(qrScreen: false).contains(HelperCapability.subtitleAutoSize))
        XCTAssertEqual(HelperCapability.subtitleAutoSize, "subtitleAutoSize")
    }
}
