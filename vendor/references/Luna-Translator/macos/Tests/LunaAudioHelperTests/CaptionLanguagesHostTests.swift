import AppKit
import LunaAudioCore
@testable import LunaAudioHelper
import XCTest

/// 多语言字幕 on the live controllers: the closed island and the bottom subtitles' top clearance grow with the extra
/// languages, the subtitle window keeps room for them, the measured block stacks them, and rows without
/// `translations` (older pages) lay out exactly as before.
@MainActor
final class CaptionLanguagesHostTests: XCTestCase {
    private let fixture = SubtitleScreen(id: 101, frame: CGRect(x: 0, y: 0, width: 2560, height: 1080),
                                         visibleFrame: CGRect(x: 0, y: 70, width: 2560, height: 985))
    private var coordinators: [CaptionSurfaceCoordinator] = []
    private var clock = Date(timeIntervalSince1970: 2_000_000)

    override func setUp() async throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "no display")
    }

    override func tearDown() async throws {
        for coordinator in coordinators { coordinator.apply(IslandConfig(visible: false)) }
        coordinators.removeAll()
    }

    private func drain(_ seconds: TimeInterval = 0.05) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func makeCoordinator() -> CaptionSurfaceCoordinator {
        let coordinator = CaptionSurfaceCoordinator()
        coordinator.now = { [unowned self] in clock }
        coordinator.configureSubtitles = { [unowned self] controller in
            controller.screensProvider = { [unowned self] in [fixture] }
            controller.mainDisplayIdProvider = { 101 }
            controller.mouseLocation = { CGPoint(x: -10_000, y: -10_000) }
            controller.model.now = { [unowned self] in clock }
            controller.revealDelay = 0
            controller.hideDelay = 0
            controller.fadeInDuration = 0
        }
        coordinators.append(coordinator)
        return coordinator
    }

    private func snapshot(extras: Int) -> CaptionSnapshot {
        let extraEntries = [("ja", "日", "こんにちは"), ("ko", "韩", "안녕하세요")].prefix(extras)
            .map { CaptionTranslation(language: $0.0, label: $0.1, text: $0.2, done: true) }
        let translations = extras == 0 ? [] : [CaptionTranslation(language: "en", label: "英", text: "Hello", done: true)] + extraEntries
        return CaptionSnapshot(sessionId: "s", status: .recording, elapsedMs: 1000, display: .bilingual, ttsEnabled: false, rows: [
            CaptionRow(id: "1", source: "你好", translation: "Hello", sourceDone: true, translationDone: true, translations: translations),
        ])
    }

    func testCapabilityIsAnnounced() {
        XCTAssertTrue(HelperSession.capabilities(qrScreen: false).contains(HelperCapability.captionLanguages))
    }

    func testClosedIslandAndReserveGrowWithExtraLanguages() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .both))
        let island = coordinator.island
        coordinator.update(snapshot(extras: 0))
        drain()
        let plainHeight = island.model.closedMaxHeight
        let plainClosed = island.model.closedSize.height
        let plainReserve = try XCTUnwrap(coordinator.subtitles?.islandReserve).height

        coordinator.update(snapshot(extras: 2))
        drain()
        XCTAssertEqual(island.model.closedMaxHeight - plainHeight, 2 * 17 * island.model.fontScale, accuracy: 1e-6)
        XCTAssertEqual(island.model.closedSize.height - plainClosed, 2 * 17 * island.model.fontScale, accuracy: 1e-6,
                       "the closed strip shows one more line per language")
        let reserve = try XCTUnwrap(coordinator.subtitles?.islandReserve).height
        XCTAssertEqual(reserve - plainReserve, 2 * 17 * island.model.fontScale, accuracy: 1e-6,
                       "the bottom subtitles keep clear of the taller island")

        coordinator.update(snapshot(extras: 0))
        drain()
        XCTAssertEqual(island.model.closedMaxHeight, plainHeight, accuracy: 1e-6, "back to one language")
    }

    func testSubtitleWindowKeepsRoomForExtrasAndOlderRowsAreUnchanged() throws {
        let coordinator = makeCoordinator()
        coordinator.apply(IslandConfig(visible: true, surface: .subtitles))
        coordinator.update(snapshot(extras: 0))
        drain()
        let subtitles = try XCTUnwrap(coordinator.subtitles)
        let plainMetrics = subtitles.model.metrics
        let plainHeight = subtitles.panelFrame.height
        XCTAssertEqual(plainMetrics.extraLines, 0)

        coordinator.update(snapshot(extras: 2))
        drain()
        let metrics = subtitles.model.metrics
        XCTAssertEqual(metrics.extraLines, 2)
        XCTAssertEqual(metrics.maxLines, plainMetrics.maxLines, "the primary keeps its lines")
        XCTAssertEqual(subtitles.panelFrame.height - plainHeight, 2 * (metrics.lineGap + metrics.extraLineHeight), accuracy: 0.5,
                       "the window grew by the two extra lines")
        XCTAssertEqual(subtitles.model.lines?.extras, ["こんにちは", "안녕하세요"])

        // The measured block (hit rects) stacks the extras under the primary.
        let lines = try XCTUnwrap(subtitles.model.lines)
        var plainLines = lines
        plainLines.extras = []
        let with = SubtitleTextMeasurer.blockSize(content: .text, lines: lines, metrics: metrics, textWidth: 600)
        let without = SubtitleTextMeasurer.blockSize(content: .text, lines: plainLines, metrics: metrics, textWidth: 600)
        XCTAssertGreaterThan(with.height - without.height, 2 * metrics.lineGap + metrics.extraLineHeight)
        XCTAssertLessThanOrEqual(with.height - without.height, 2 * (metrics.lineGap + metrics.extraLineHeight) + 0.5)
        // Hidden extras (no room): only the shown ones are measured.
        let fewer = SubtitleTextMeasurer.blockSize(content: .text, lines: lines, metrics: metrics.withExtraLines(1), textWidth: 600)
        XCTAssertLessThan(fewer.height, with.height)
        // A pending extra keeps its line of height.
        var pending = lines
        pending.extras = ["", ""]
        XCTAssertEqual(SubtitleTextMeasurer.blockSize(content: .text, lines: pending, metrics: metrics, textWidth: 600).height,
                       without.height + 2 * (metrics.lineGap + metrics.extraLineHeight), accuracy: 0.5)

        coordinator.update(snapshot(extras: 0))
        drain()
        XCTAssertEqual(subtitles.panelFrame.height, plainHeight, accuracy: 0.5, "an older page's rows lay out as before")
    }
}
