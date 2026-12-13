import AppKit
import LunaAudioCore
@testable import LunaAudioHelper
import XCTest

@MainActor
final class SubtitleDockPresetHostTests: XCTestCase {
    private let landscape = SubtitleScreen(id: 101, frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                           visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 950))
    private let portrait = SubtitleScreen(id: 202, frame: CGRect(x: 1512, y: -300, width: 1080, height: 1920),
                                          visibleFrame: CGRect(x: 1512, y: -300, width: 1080, height: 1895))
    private var live: [SubtitleScreen] = []
    private var clock = Date(timeIntervalSince1970: 1_000_000)
    private var coordinators: [CaptionSurfaceCoordinator] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "no display")
        live = [landscape, portrait]
    }

    override func tearDown() async throws {
        for c in coordinators { c.apply(IslandConfig(visible: false, previewHold: false, pinned: false, captionsOff: false)) }
        coordinators.removeAll()
    }

    private func makeCoordinator() -> CaptionSurfaceCoordinator {
        let coordinator = CaptionSurfaceCoordinator()
        coordinator.now = { [unowned self] in clock }
        coordinator.island.model.now = { [unowned self] in clock }
        coordinator.subtitleScreensProvider = { [unowned self] in
            live.enumerated().map { ScreenDescriptor(id: $1.id, uuid: "UUID-\($1.id)", name: "D\($1.id)", isMain: $0 == 0) }
        }
        coordinator.configureSubtitles = { [unowned self] controller in
            controller.screensProvider = { [unowned self] in live }
            controller.mainDisplayIdProvider = { 101 }
            controller.mouseLocation = { CGPoint(x: -10_000, y: -10_000) }
            controller.model.now = { [unowned self] in clock }
            controller.revealDelay = 0
            controller.hideDelay = 0
            controller.unlockRevealDelay = 0
            controller.fadeInDuration = 0
        }
        coordinators.append(coordinator)
        return coordinator
    }

    private func recording() -> CaptionSnapshot {
        CaptionSnapshot(sessionId: "s", status: .recording, elapsedMs: 1000, display: .bilingual, rows: [
            CaptionRow(id: "1", source: "Hello everyone", translation: "大家好", sourceDone: true, translationDone: true)])
    }

    /// The anchors Electron writes per preset (captionSurface.ts placementPresetAnchor; 下方 removes the saved one).
    private func presets(on screen: SubtitleScreen) -> [(String, SubtitlePosition?)] {
        let defaultY = Double(0.08 * screen.frame.height / screen.visibleFrame.height)
        return [("topLeft", SubtitlePosition(x: 0, y: 1)), ("top", SubtitlePosition(x: 0.5, y: 1)), ("topRight", SubtitlePosition(x: 1, y: 1)),
                ("bottomLeft", SubtitlePosition(x: 0, y: defaultY)), ("bottom", nil), ("bottomRight", SubtitlePosition(x: 1, y: defaultY))]
    }

    /// Where the caption text sits on its screen: column (0 left / 1 centre / 2 right) and row (0 top / 1 bottom).
    private func cell(_ rect: CGRect, on screen: SubtitleScreen) -> (column: Int, row: Int) {
        let vf = screen.visibleFrame
        let x = (rect.midX - vf.minX) / vf.width, y = (rect.midY - vf.minY) / vf.height
        return (x < 1 / 3 ? 0 : x > 2 / 3 ? 2 : 1, y > 0.5 ? 0 : 1)
    }

    /// 第34条: with 对齐 following the position (居中, which Electron now sends with every dock pick) each of the six presets
    /// puts the caption text in its own cell of the screen, on a landscape and on a portrait display (placed below and
    /// right of the menu-bar display, so the global coordinates are offset and partly negative).
    func testEachPresetPutsTheTextInItsCellOnLandscapeAndPortraitScreens() throws {
        let expected: [String: (Int, Int)] = ["topLeft": (0, 0), "top": (1, 0), "topRight": (2, 0), "bottomLeft": (0, 1), "bottom": (1, 1), "bottomRight": (2, 1)]
        for screen in [landscape, portrait] {
            let coordinator = makeCoordinator()
            coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(alignment: .center, preferredDisplayId: screen.id)))
            coordinator.update(recording())
            let subtitles = try XCTUnwrap(coordinator.subtitles)
            for (name, position) in presets(on: screen) {
                let placement = SubtitlePlacement(lastDisplayId: screen.id, positions: position.map { [screen.id: $0] } ?? [:])
                coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(alignment: .center, placement: placement)))
                XCTAssertTrue(subtitles.isShown)
                XCTAssertTrue(screen.visibleFrame.contains(subtitles.panelFrame), "\(name) on \(screen.id): the window stays on its screen")
                let got = cell(subtitles.contentRect, on: screen)
                XCTAssertEqual([got.column, got.row], [expected[name]!.0, expected[name]!.1], "\(name) on \(screen.id)")
                XCTAssertEqual(subtitles.model.topDocked, name.hasPrefix("top"), name)
            }
        }
    }

    /// The root cause of 第34条: a 左 / 右 kept from before beat the corner (the text of 右下 sat left of the centre).
    /// Electron now resets it with the pick; the helper still honours an explicit 左 / 右 afterwards.
    func testAKeptLeftAlignmentPullsTheTextOfBottomRightAwayFromTheCorner() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles, subtitles: SubtitleConfig(alignment: .left, preferredDisplayId: 101)))
        coordinator.update(recording())
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        let defaultY = Double(0.08 * landscape.frame.height / landscape.visibleFrame.height)
        let corner = SubtitlePlacement(lastDisplayId: 101, positions: [101: SubtitlePosition(x: 1, y: defaultY)])
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(placement: corner)))
        XCTAssertNotEqual(cell(subtitles.contentRect, on: landscape).column, 2, "左 keeps the text away from 右下")
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(alignment: .center, placement: corner)))
        XCTAssertEqual(cell(subtitles.contentRect, on: landscape).column, 2, "居中 hugs the right corner")
    }

    /// Mac 多屏字幕: the dock row acts on the first chosen display (menu-bar first); the other copy keeps its place.
    func testADockPresetMovesTheFirstChosenDisplaysCopyOnly() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles,
                                       subtitles: SubtitleConfig(alignment: .center, screens: .displays(["UUID-202", "UUID-101"]))))
        coordinator.update(recording())
        XCTAssertEqual(coordinator.subtitleDisplayIds, [101, 202])
        let first = try XCTUnwrap(coordinator.subtitleCopies.first { $0.pinnedDisplayId == 101 })
        let second = try XCTUnwrap(coordinator.subtitleCopies.first { $0.pinnedDisplayId == 202 })
        let defaultY = Double(0.08 * landscape.frame.height / landscape.visibleFrame.height)
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(alignment: .center, placement: SubtitlePlacement(
            lastDisplayId: 101, positions: [101: SubtitlePosition(x: 0, y: defaultY)]))))
        XCTAssertEqual([cell(first.contentRect, on: landscape).column, cell(first.contentRect, on: landscape).row], [0, 1])
        XCTAssertEqual([cell(second.contentRect, on: portrait).column, cell(second.contentRect, on: portrait).row], [1, 1])
        // Only the portrait display chosen: the dock acts there (the menu-bar display shows no copy).
        coordinator.apply(IslandConfig(visible: true, subtitles: SubtitleConfig(alignment: .center, placement: SubtitlePlacement(
            lastDisplayId: 202, positions: [202: SubtitlePosition(x: 1, y: 1)]), screens: .displays(["UUID-202"]))))
        XCTAssertEqual(coordinator.subtitleCopies.compactMap(\.pinnedDisplayId), [202])
        let only = try XCTUnwrap(coordinator.subtitles)
        XCTAssertEqual([cell(only.contentRect, on: portrait).column, cell(only.contentRect, on: portrait).row], [2, 0])
    }
}
