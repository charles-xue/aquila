import AppKit
import LunaAudioCore
@testable import LunaAudioHelper
import SwiftUI
import XCTest

/// Longer labels (English, Japanese, Korean) must fit the opened island's control row and the bottom
/// subtitles' hover bar; 简体中文 keeps the original sizes. LUNA_RENDER_DIR=<dir> also writes PNGs of
/// every row per locale for a visual check.
@MainActor
final class LocalizedLayoutTests: XCTestCase {
    private func fittingWidth<V: View>(_ view: V) -> CGFloat {
        let host = NSHostingView(rootView: view.fixedSize().environment(\.colorScheme, .dark))
        return host.fittingSize.width
    }

    private func render<V: View>(_ view: V, name: String) {
        guard let dir = ProcessInfo.processInfo.environment["LUNA_RENDER_DIR"] else { return }
        let host = NSHostingView(rootView: view.padding(8).background(Color.gray).environment(\.colorScheme, .dark))
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    private func islandModel(_ locale: UILocale, snapshot: CaptionSnapshot) -> IslandViewModel {
        let model = IslandViewModel(geometry: IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), hasNotch: false, notchSize: .zero))
        model.apply(IslandConfig(visible: true, locale: locale))
        model.apply(snapshot)
        return model
    }

    func testChineseKeepsTheOriginalSizes() {
        // #10 widened the bar (「⠿ 移动」 + ◐): 460 → 530; 第9条 (暂停/继续 + 结束): 530 → 615.
        XCTAssertEqual(SubtitleMetrics.barWidth(meeting: false, locale: .zhHans), 615)
        XCTAssertEqual(SubtitleMetrics.barWidth(meeting: true, locale: .zhHans), 655)
        XCTAssertEqual(SubtitleMetrics.barWidth(meeting: false, locale: .zhHant), 615)
        XCTAssertEqual(IslandMetrics.openedExtraWidth(.zhHans), 0)
        XCTAssertEqual(IslandMetrics.openedExtraWidth(.zhHant), 0)
        let model = islandModel(.zhHans, snapshot: CaptionSnapshot(status: .recording))
        XCTAssertEqual(model.openedSize.width, 580)
    }

    func testIslandControlRowsFitPerLocale() {
        let meeting = CaptionSnapshot(sessionId: "m", status: .recording, kind: .meeting, microphone: .locked)
        let paused = CaptionSnapshot(sessionId: "s", status: .paused, ttsEnabled: true)
        let recording = CaptionSnapshot(sessionId: "s", status: .recording)
        for locale in UILocale.allCases {
            for (name, snapshot, confirming) in [("meeting", meeting, false), ("paused", paused, false), ("confirm", recording, true)] {
                let model = islandModel(locale, snapshot: snapshot)
                model.confirmingStop = confirming
                let content = IslandOpenedContent(model: model)
                let available = model.openedSize.width - 2 * (IslandTokens.openedTopRadius + 4)
                let needed = fittingWidth(content.controls)
                XCTAssertLessThanOrEqual(needed, available, "\(locale.rawValue) \(name): controls \(needed) > \(available)")
                render(content.controls.frame(width: available), name: "island-\(name)-\(locale.rawValue)")
            }
        }
    }

    /// On a notched Mac the closed island leaves (width − padding − notch − 8) / 2 on each side of the
    /// camera; the trailing status (microphone capsule or 原文/译文/双语, plus the 译音 icon) must fit
    /// there or it slides under the notch. 简体中文 / 繁體中文 keep the original 112 pt sides (the
    /// locked capsule already ran 15 pt into the notch in Chinese; the other languages must not).
    func testClosedIslandTrailingStatusClearsTheNotch() {
        let geometry = IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), hasNotch: true, notchSize: CGSize(width: 185, height: 32))
        var snapshots: [(String, CaptionSnapshot)] = MeetingMicrophone.allCases.map {
            ("meeting-\($0.rawValue)", CaptionSnapshot(sessionId: "m", status: .recording, ttsEnabled: true, kind: .meeting, microphone: $0))
        }
        snapshots.append(("session", CaptionSnapshot(sessionId: "s", status: .recording, ttsEnabled: true)))
        for locale in UILocale.allCases {
            for (name, snapshot) in snapshots {
                for display in [IslandDisplay.source, .translation, .bilingual] where display == .bilingual || name == "session" {
                    for open in [false, true] {
                        let model = IslandViewModel(geometry: geometry)
                        model.apply(IslandConfig(visible: true, display: display, locale: locale))
                        model.apply(snapshot)
                        if open { model.open(reason: .click) }
                        let padding = open ? IslandTokens.openedTopRadius + 4 : IslandTokens.closedTopRadius + 12
                        let side = (model.currentSize.width - 2 * padding - geometry.notchGap - 8) / 2
                        let needed = fittingWidth(IslandHeader(model: model).trailing)
                        let label = "\(locale.rawValue) \(name) \(display.rawValue) \(open ? "opened" : "closed")"
                        if locale == .zhHans || locale == .zhHant {
                            if !open { XCTAssertEqual(model.closedSize.width, geometry.notchGap + 2 * 112, label) }
                            if name == "meeting-locked" { continue }
                        }
                        XCTAssertLessThanOrEqual(needed, side, "\(label): trailing \(needed) > \(side)")
                    }
                }
            }
        }
    }

    /// D7 `narrow` on a notched Mac: the timer (up to h:mm:ss) and the trailing status still clear the notch
    /// (第19条: the compact header with its own padding; IslandAutoHideHostTests covers meetings and the opened row).
    func testNarrowClosedIslandClearsTheNotch() {
        let geometry = IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), hasNotch: true, notchSize: CGSize(width: 185, height: 32))
        for locale in UILocale.allCases {
            for display in IslandDisplay.allCases {
                let model = IslandViewModel(geometry: geometry)
                model.apply(IslandConfig(visible: true, display: display, locale: locale, width: .narrow))
                model.apply(CaptionSnapshot(sessionId: "s", status: .recording, elapsedMs: 3_723_000, display: display, ttsEnabled: true))
                let side = (model.currentSize.width - 2 * model.closedPadding - geometry.notchGap - 8) / 2
                let label = "\(locale.rawValue) \(display.rawValue) narrow"
                XCTAssertLessThanOrEqual(fittingWidth(IslandHeader(model: model).trailing), side, label)
                XCTAssertLessThanOrEqual(fittingWidth(IslandHeader(model: model).leading), side, label)
            }
        }
    }

    func testSubtitleHoverBarFitsPerLocale() {
        for locale in UILocale.allCases {
            for meeting in [false, true] {
                let model = SubtitleViewModel()
                model.locale = locale
                if meeting { model.apply(CaptionSnapshot(sessionId: "m", status: .recording, kind: .meeting, microphone: .on)) }
                let bar = SubtitleHoverBar(model: model, hooks: SubtitleRootView.Hooks())
                let needed = fittingWidth(bar)
                XCTAssertLessThanOrEqual(needed, model.barTargetWidth, "\(locale.rawValue) meeting=\(meeting): bar \(needed) > \(model.barTargetWidth)")
                render(bar.frame(width: model.barTargetWidth, height: SubtitleMetrics.barHeight), name: "subtitle-bar-\(meeting ? "meeting" : "solo")-\(locale.rawValue)")
            }
        }
    }

    func testCoordinatorHandsTheLocaleToBothSurfaces() throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "no display")
        let coordinator = CaptionSurfaceCoordinator()
        coordinator.apply(IslandConfig(visible: false, locale: .ko))
        XCTAssertEqual(coordinator.island.model.locale, .ko)
        // Subtitles created later start in the current language; a later config switches both.
        XCTAssertEqual(coordinator.ensureSubtitles().model.locale, .ko)
        coordinator.apply(IslandConfig(visible: false, surface: .both, locale: .en))
        XCTAssertEqual(coordinator.island.model.locale, .en)
        XCTAssertEqual(coordinator.subtitles?.model.locale, .en)
        coordinator.apply(IslandConfig(visible: false))
        XCTAssertEqual(coordinator.subtitles?.model.locale, .en, "a config without locale keeps it")
    }

    func testLabelsFollowTheLocale() {
        let model = islandModel(.en, snapshot: CaptionSnapshot(status: .paused))
        XCTAssertEqual(model.locale, .en)
        XCTAssertEqual(CaptionPresentation.statusLabel(model.snapshot, locale: model.locale), "Paused")
        // A config without a locale keeps the current one (older shells send none).
        model.apply(IslandConfig(visible: true))
        XCTAssertEqual(model.locale, .en)
        XCTAssertEqual(SubtitleTextMeasurer.blockSize(content: .paused, lines: nil, metrics: SubtitleMetrics(fontScale: 1, maxLines: 2), textWidth: 600, locale: .en),
                       SubtitleTextMeasurer.pillSize("Paused"))
    }
}
