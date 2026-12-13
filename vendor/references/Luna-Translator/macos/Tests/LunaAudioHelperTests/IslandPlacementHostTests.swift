import AppKit
import LunaAudioCore
@testable import LunaAudioHelper
import SwiftUI
import XCTest

/// 第22条: island placement presets 顶部居中 / 左上 / 右上 (capability islandPlacement). One islandRect drives the hit
/// rect, the view and the panel height; corners are a notch-less card below the menu bar.
@MainActor
final class IslandPlacementHostTests: XCTestCase {
    private let notched = IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), hasNotch: true,
                                         notchSize: CGSize(width: 185, height: 32), menuBarHeight: 37)
    private let plain = IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080), hasNotch: false,
                                       notchSize: .zero, menuBarHeight: 24)
    /// A secondary screen left of the main one (minX ≠ 0).
    private let secondary = IslandGeometry(screenFrame: CGRect(x: -2560, y: 120, width: 2560, height: 1440), hasNotch: false,
                                           notchSize: .zero, menuBarHeight: 25)
    private var fixtures: [IslandGeometry] { [notched, plain, secondary] }

    private var clock = Date(timeIntervalSince1970: 2_000_000)
    private var pointer = CGPoint(x: -10_000, y: -10_000)
    private var actions: [IslandAction] = []
    private var coordinators: [CaptionSurfaceCoordinator] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "no display")
    }

    override func tearDown() async throws {
        for coordinator in coordinators {
            var config = IslandConfig(visible: false, previewHold: false, pinned: false, autoHide: false)
            config.placement = .top
            coordinator.apply(config)
        }
        coordinators.removeAll()
    }

    private func makeCoordinator(_ geometry: IslandGeometry) -> CaptionSurfaceCoordinator {
        let coordinator = CaptionSurfaceCoordinator()
        coordinator.now = { [unowned self] in clock }
        coordinator.island.model.now = { [unowned self] in clock }
        coordinator.onAction = { [unowned self] in actions.append($0) }
        let island = coordinator.island
        island.geometryOverride = (geometry, 101, geometry.menuBarHeight)
        island.mouseLocation = { [unowned self] in pointer }
        island.isLeftButtonDown = { false }
        island.autoHideRevealDelay = 0.05
        island.autoHideConcealDelay = 0.08
        island.autoHideFadeDuration = 0
        coordinators.append(coordinator)
        return coordinator
    }

    private func config(_ placement: IslandPlacement?, visible: Bool = true, pinned: Bool? = nil, autoHide: Bool? = nil,
                        mainWindowAway: Bool? = nil) -> IslandConfig {
        var config = IslandConfig(visible: visible, pinned: pinned, mainWindowAway: mainWindowAway, autoHide: autoHide)
        config.placement = placement
        return config
    }

    private func spin(_ seconds: TimeInterval = 0.2) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    // MARK: wire format

    func testCapabilityConfigAndActionWireFormat() throws {
        XCTAssertTrue(HelperSession.capabilities(qrScreen: false).contains(HelperCapability.islandPlacement))
        XCTAssertEqual(HelperCapability.islandPlacement, "islandPlacement")
        XCTAssertEqual(try IslandConfig(json: ["visible": true, "placement": "topLeft"]).placement, .topLeft)
        XCTAssertEqual(try IslandConfig(json: ["visible": true, "placement": "topRight"]).placement, .topRight)
        XCTAssertEqual(try IslandConfig(json: ["visible": true, "placement": "top"]).placement, .top)
        XCTAssertNil(try IslandConfig(json: ["visible": true]).placement, "absent: keep the current one")
        XCTAssertNil(try IslandConfig(json: ["visible": true, "placement": "bottomLeft"]).placement, "unknown: ignored, never an error")
        XCTAssertNil(try IslandConfig(json: ["visible": true, "placement": 3]).placement)

        let event = IslandAction.islandPlacementChanged(.topRight).event
        XCTAssertEqual(event["action"] as? String, "islandPlacementChanged")
        XCTAssertEqual(event["placement"] as? String, "topRight")
        XCTAssertEqual(IslandAction(event: event), .islandPlacementChanged(.topRight))
        XCTAssertNil(IslandAction(event: ["event": "island.action", "action": "islandPlacementChanged", "placement": "middle"]))
        XCTAssertNil(IslandAction(event: ["event": "island.action", "action": "islandPlacementChanged"]))
        XCTAssertTrue(IslandAction.islandPlacementChanged(.topLeft).isShellLocal, "the shell saves it; never forwarded to the page")
        XCTAssertEqual(IslandPlacement.allCases.map(\.label), ["顶部居中", "左上", "右上"])
    }

    // MARK: geometry

    func testIslandRectPerPlacementOnEveryScreen() {
        for geometry in fixtures {
            for placement in IslandPlacement.allCases {
                for open in [false, true] {
                    var g = geometry
                    g.placement = placement
                    let model = IslandViewModel(geometry: g)
                    if open { model.open(reason: .demo) }
                    let label = "\(geometry.screenFrame) \(placement) open \(open)"
                    let rect = model.hitRect
                    let frame = geometry.screenFrame
                    XCTAssertTrue(frame.contains(rect), label)
                    XCTAssertEqual(rect.size, model.currentSize, label)
                    XCTAssertLessThanOrEqual(model.openedSize.width, frame.width - 40, "open size clamped: \(label)")
                    switch placement {
                    case .top:
                        XCTAssertEqual(rect.midX, frame.midX, accuracy: 0.01, label)
                        XCTAssertEqual(rect.maxY, frame.maxY, accuracy: 0.01, "hangs from the screen top: \(label)")
                        XCTAssertEqual(g.notchGap, geometry.hasNotch ? 185 : 0, label)
                    case .topLeft, .topRight:
                        let visibleTop = frame.maxY - geometry.menuBarHeight
                        XCTAssertEqual(rect.maxY, visibleTop - 6, accuracy: 0.01, "6 pt below the menu bar: \(label)")
                        if placement == .topLeft {
                            XCTAssertEqual(rect.minX, frame.minX + 12, accuracy: 0.01, label)
                        } else {
                            XCTAssertEqual(rect.maxX, frame.maxX - 12, accuracy: 0.01, label)
                        }
                        XCTAssertEqual(g.notchGap, 0, "no notch gap off centre: \(label)")
                        XCTAssertEqual(g.headerHeight, 30, label)
                        XCTAssertFalse(g.usesNotch, label)
                    }
                }
            }
        }
    }

    func testCornerClosedWidthIsTheNotchLessPill() {
        var g = notched
        g.placement = .topLeft
        let model = IslandViewModel(geometry: g)
        XCTAssertEqual(model.closedSize.width, 340, accuracy: 0.5, "closedBaseWidth(hasNotch: false) on a 1512 pt screen")
        var wide = secondary
        wide.placement = .topRight
        XCTAssertEqual(IslandViewModel(geometry: wide).closedSize.width, min(460, (0.18 * 2560).rounded()), accuracy: 0.5, "18 % on ≥ 2240 pt, at most 460")
    }

    func testPanelFrameContainsTheOpenedCornerIsland() {
        for geometry in fixtures {
            for placement in IslandPlacement.allCases {
                for fontScale in [1.0, 2.0] {
                    var g = geometry
                    g.placement = placement
                    let model = IslandViewModel(geometry: g)
                    model.fontScale = CGFloat(fontScale)
                    model.open(reason: .demo)
                    let panel = IslandController.windowFrame(screenFrame: g.screenFrame, openedHeight: model.openedSize.height,
                                                             topOffset: g.topOffset)
                    let label = "\(geometry.screenFrame) \(placement) fs \(fontScale)"
                    XCTAssertTrue(panel.contains(model.hitRect), label)
                    XCTAssertEqual(panel.maxY, g.screenFrame.maxY, label)
                    XCTAssertLessThanOrEqual(panel.height, g.screenFrame.height, label)
                }
            }
        }
        // A tall opened island near 75 % of the screen: the corner offset is added, the screen still caps it.
        XCTAssertEqual(IslandMetrics.panelHeight(screenHeight: 1440, openedHeight: 1000, topOffset: 31), 1071)
        XCTAssertEqual(IslandMetrics.panelHeight(screenHeight: 1440, openedHeight: 1000), 1040)
        XCTAssertEqual(IslandMetrics.panelHeight(screenHeight: 1080, openedHeight: 1060, topOffset: 31), 1080)
    }

    // MARK: controller

    func testConfigMovesTheIslandAndThePanelFollows() throws {
        let coordinator = makeCoordinator(notched)
        let island = coordinator.island
        coordinator.apply(config(nil))
        XCTAssertEqual(island.model.placement, .top)
        XCTAssertEqual(island.model.hitRect.midX, notched.screenFrame.midX, accuracy: 0.01)
        coordinator.apply(config(.topRight))
        XCTAssertEqual(island.model.placement, .topRight)
        XCTAssertEqual(island.model.hitRect.maxX, notched.screenFrame.maxX - 12, accuracy: 0.01)
        island.model.open(reason: .demo)
        island.updatePanelFrame()
        XCTAssertTrue(island.panelFrame.contains(island.model.hitRect))
        // A later config without `placement` keeps it; an unknown one never reaches here (parsed as nil).
        coordinator.apply(config(nil))
        XCTAssertEqual(island.model.placement, .topRight)
        // A screen change keeps the user's placement.
        island.geometryOverride = (plain, 102, 24)
        XCTAssertEqual(island.model.placement, .topRight)
        XCTAssertEqual(island.model.hitRect.maxX, plain.screenFrame.maxX - 12, accuracy: 0.01)
    }

    func testSubtitleTopReservePerPlacement() throws {
        let coordinator = makeCoordinator(notched)
        let island = coordinator.island
        coordinator.apply(config(.top))
        let centre = try XCTUnwrap(island.subtitleTopReserve)
        XCTAssertEqual(centre.height, island.model.closedMaxHeight - 37 + 4, accuracy: 0.01, "top centre: today's formula")

        coordinator.apply(config(.topLeft))
        let corner = try XCTUnwrap(island.subtitleTopReserve)
        XCTAssertEqual(corner.displayId, 101)
        XCTAssertEqual(corner.height, 6 + island.model.closedMaxHeight + 4, accuracy: 0.01, "corner: 6 + h + 4 below the menu bar")

        coordinator.apply(config(.topLeft, pinned: true))
        XCTAssertTrue(island.model.isOpen, "pinned opens")
        let pinned = try XCTUnwrap(island.subtitleTopReserve)
        XCTAssertEqual(pinned.height, 6 + max(island.model.closedMaxHeight, island.model.openedSize.height) + 4, accuracy: 0.01,
                       "pinned open: the opened height")
        XCTAssertEqual(coordinator.subtitles?.islandReserve?.height ?? pinned.height, pinned.height, accuracy: 0.01)
    }

    func testIslandMenuOffersThePositionsOnlyWhenTheShellSavesThem() throws {
        let coordinator = makeCoordinator(notched)
        let island = coordinator.island
        coordinator.apply(config(nil))
        let titles = { (menu: NSMenu) in menu.items.map(\.title) }
        XCTAssertFalse(titles(try XCTUnwrap(island.contextMenu())).contains("悬浮窗位置"), "an older shell never sent placement")

        coordinator.apply(config(.top))
        let menu = try XCTUnwrap(island.contextMenu())
        let item = try XCTUnwrap(menu.items.first { $0.title == "悬浮窗位置" })
        let submenu = try XCTUnwrap(item.submenu)
        XCTAssertEqual(titles(submenu), ["顶部居中", "左上", "右上"])
        XCTAssertEqual(submenu.items.map(\.state), [.on, .off, .off])

        actions.removeAll()
        try XCTUnwrap(submenu.items[1] as? ClosureMenuItem).performForTests()
        XCTAssertEqual(actions, [.islandPlacementChanged(.topLeft)])
        XCTAssertEqual(island.model.placement, .topLeft, "applied at once")
        XCTAssertEqual(island.model.hitRect.minX, 12, accuracy: 0.01)
        let reserve = try XCTUnwrap(island.subtitleTopReserve)
        XCTAssertEqual(reserve.height, 6 + island.model.closedMaxHeight + 4, accuracy: 0.01)

        // Electron's in-flight config from before the pick does not move it back; the echo confirms it.
        coordinator.apply(config(.top))
        XCTAssertEqual(island.model.placement, .topLeft, "stale value inside the echo window is dropped")
        coordinator.apply(config(.topLeft))
        clock = clock.addingTimeInterval(2)
        coordinator.apply(config(.topRight))
        XCTAssertEqual(island.model.placement, .topRight, "a later change from the shell applies")

        let english = try XCTUnwrap({ () -> NSMenu? in
            var c = config(nil)
            c.locale = .en
            coordinator.apply(c)
            return island.contextMenu()
        }())
        XCTAssertTrue(titles(english).contains("Floating captions position"))
    }

    func testCornerClicksDisarmOutsideTheCard() throws {
        // 第17条 at a corner: the panel takes the mouse only over the card.
        let coordinator = makeCoordinator(notched)
        let island = coordinator.island
        coordinator.apply(config(.topLeft))
        let card = island.model.hitRect
        pointer = CGPoint(x: card.midX, y: card.midY)
        island.handle(type: .mouseMoved, local: false, at: pointer)
        XCTAssertFalse(island.panelIgnoresMouseForTests, "armed over the card")
        XCTAssertTrue(island.disarmTimerRunningForTests)
        // Where the island would be at top centre: now the app underneath.
        pointer = CGPoint(x: notched.screenFrame.midX, y: notched.screenFrame.maxY - 20)
        spin(0.15)
        XCTAssertTrue(island.panelIgnoresMouseForTests, "the disarm timer re-checks the pointer")
        XCTAssertFalse(island.disarmTimerRunningForTests)
        // Between the card and the screen top (the menu bar row above the card): click-through.
        island.handle(type: .mouseMoved, local: false, at: CGPoint(x: card.midX, y: card.maxY + 3))
        XCTAssertTrue(island.panelIgnoresMouseForTests)
    }

    func testAutoHideHotZoneFollowsThePlacement() throws {
        // 第19条 at a corner: resting on the card's header row reveals it; the notch does not.
        let coordinator = makeCoordinator(notched)
        let island = coordinator.island
        coordinator.apply(config(.topRight, autoHide: true))
        XCTAssertTrue(island.concealed)
        let zone = island.autoHideHotZone
        XCTAssertEqual(zone.maxX, notched.screenFrame.maxX - 12, accuracy: 0.01)
        XCTAssertEqual(zone.maxY, notched.screenFrame.maxY - 37 - 6, accuracy: 0.01, "below the menu bar (status items never reveal it)")
        XCTAssertEqual(zone.height, 30)

        pointer = CGPoint(x: notched.screenFrame.midX, y: notched.screenFrame.maxY - 10)
        island.handle(type: .mouseMoved, local: false, at: pointer)
        spin()
        XCTAssertTrue(island.concealed, "the notch is not the hot zone at a corner")

        pointer = CGPoint(x: zone.midX, y: zone.midY)
        island.handle(type: .mouseMoved, local: false, at: pointer)
        spin()
        XCTAssertFalse(island.concealed, "revealed after resting on the card's header")
        XCTAssertFalse(island.panelIgnoresMouseForTests)

        pointer = CGPoint(x: 40, y: 40)
        island.handle(type: .mouseMoved, local: false, at: pointer)
        spin()
        XCTAssertTrue(island.concealed, "hidden again after leaving")
        XCTAssertNil(island.subtitleTopReserve, "no reserve while auto-hidden (any placement)")
    }

    func testTapAtACornerReturnsToTheMeetingWhileTheMainWindowIsAway() throws {
        // N10 composes with the placement: the tap hits the corner card.
        let coordinator = makeCoordinator(plain)
        let island = coordinator.island
        coordinator.apply(config(.topLeft, mainWindowAway: true))
        let card = island.model.hitRect
        XCTAssertEqual(card.minX, 12, accuracy: 0.01)
        actions.removeAll()
        island.model.tap()
        XCTAssertEqual(actions, [.openMain])
        XCTAssertFalse(island.model.isOpen)

        coordinator.apply(config(.topLeft, mainWindowAway: false))
        island.model.tap()
        XCTAssertTrue(island.model.isOpen, "D8: a tap opens the corner island")
        XCTAssertTrue(island.panelFrame.contains(island.model.hitRect))
    }

    func testCornerOutlineHasNoEarsAndStaysInsideTheCard() {
        let rect = CGRect(x: 0, y: 0, width: 340, height: 74)
        let card = IslandOutline(ears: false, isOpen: false).path(in: rect)
        XCTAssertEqual(card.boundingRect, rect, "a rounded card fills its rect (no concave ears)")
        XCTAssertFalse(card.contains(CGPoint(x: 0.5, y: 0.5)), "rounded top corners")
        let ears = IslandOutline(ears: true, isOpen: false).path(in: rect)
        XCTAssertFalse(ears.contains(CGPoint(x: 5, y: 40)), "top centre keeps the ears (inset sides)")
        XCTAssertTrue(card.contains(CGPoint(x: 5, y: 40)))
        XCTAssertEqual(IslandLayoutAnchor.alignment(.topLeft), .topLeading)
        XCTAssertEqual(IslandLayoutAnchor.alignment(.topRight), .topTrailing)
        XCTAssertEqual(IslandLayoutAnchor.alignment(.top), .top)
    }
}
