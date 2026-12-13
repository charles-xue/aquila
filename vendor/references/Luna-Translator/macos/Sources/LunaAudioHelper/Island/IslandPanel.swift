// Captions island window, derived from SaySo NotchWindow.swift (NotchPanel)
// and NotchShape.swift. Borderless non-activating NSPanel above the menu bar,
// visible on every Space and over full-screen apps; mouse events are toggled
// by IslandController so everything outside the island stays click-through.

import AppKit
import LunaAudioCore
import SwiftUI

final class IslandPanel: NSPanel {
    /// #6: the island menu (隐藏顶部悬浮窗 / 改用底部字幕 / 固定展开 / 悬浮窗宽度) for a right-click
    /// or ⌃-click on the island; nil = no menu (click-through, hidden).
    var contextMenuProvider: (@MainActor () -> NSMenu?)?
    /// The context menu closed: its tracking loop consumed the mouse-up of the press (IslandController.pressing).
    var onContextMenuClosed: (@MainActor () -> Void)?

    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        isOpaque = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        // Every Space, including other apps' full-screen Spaces; above the menu bar.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        hidesOnDeactivate = false
        allowsToolTipsWhenApplicationIsInactive = true
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = false
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Last resort for a stale ignoresMouseEvents: a click that reaches the panel on its transparent area is
    /// dropped (the click is lost, it does not fall through: reposting it would need Accessibility) and the
    /// panel goes back to click-through. IslandController keeps this rare: it re-checks the pointer whenever
    /// the island resizes and every 80 ms while armed (第17条), so the next click reaches the app underneath.
    override func sendEvent(_ event: NSEvent) {
        if [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp].contains(event.type),
           let contentView, contentView.hitTest(event.locationInWindow) == nil {
            ignoresMouseEvents = true
            return
        }
        // Handled here rather than by a view: SwiftUI's hosting view may swallow rightMouseDown.
        let isContextClick = event.type == .rightMouseDown
            || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        if isContextClick, let contentView, let menu = contextMenuProvider?() {
            NSMenu.popUpContextMenu(menu, with: event, for: contentView)
            onContextMenuClosed?()
            return
        }
        super.sendEvent(event)
    }
}

/// Island outline (SaySo / MyIsland NotchShape): concave top corners blending
/// into the screen edge, convex bottom corners.
struct IslandShape: Shape {
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + topCornerRadius, y: rect.minY + topCornerRadius),
                          control: CGPoint(x: rect.minX + topCornerRadius, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + topCornerRadius, y: rect.maxY - bottomCornerRadius))
        path.addQuadCurve(to: CGPoint(x: rect.minX + topCornerRadius + bottomCornerRadius, y: rect.maxY),
                          control: CGPoint(x: rect.minX + topCornerRadius, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - topCornerRadius - bottomCornerRadius, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - topCornerRadius, y: rect.maxY - bottomCornerRadius),
                          control: CGPoint(x: rect.maxX - topCornerRadius, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - topCornerRadius, y: rect.minY + topCornerRadius))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                          control: CGPoint(x: rect.maxX - topCornerRadius, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        return path
    }
}

/// 第22条: the island's outline. Top centre keeps the notch ears (IslandShape); a corner island is a rounded card
/// (no ears: it floats below the menu bar, away from the screen edge).
struct IslandOutline: Shape {
    var ears: Bool
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat

    init(ears: Bool, isOpen: Bool) {
        self.ears = ears
        topCornerRadius = isOpen ? IslandTokens.openedTopRadius : IslandTokens.closedTopRadius
        bottomCornerRadius = isOpen ? IslandTokens.openedBottomRadius : IslandTokens.closedBottomRadius
    }

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    /// Corner radius of the card: the closed strip is short, so it never exceeds half its height.
    static func cardRadius(bottomCornerRadius: CGFloat, height: CGFloat) -> CGFloat {
        min(bottomCornerRadius * 0.75, height / 2)
    }

    func path(in rect: CGRect) -> Path {
        if ears {
            return IslandShape(topCornerRadius: topCornerRadius, bottomCornerRadius: bottomCornerRadius).path(in: rect)
        }
        let radius = Self.cardRadius(bottomCornerRadius: bottomCornerRadius, height: rect.height)
        return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect)
    }
}

/// 第22条: where the island anchors inside the full-width panel, and the anchor of its open animation.
enum IslandLayoutAnchor {
    static func alignment(_ placement: IslandPlacement) -> Alignment {
        switch placement {
        case .top: return .top
        case .topLeft: return .topLeading
        case .topRight: return .topTrailing
        }
    }

    static func unitPoint(_ placement: IslandPlacement) -> UnitPoint {
        switch placement {
        case .top: return .top
        case .topLeft: return .topLeading
        case .topRight: return .topTrailing
        }
    }
}

/// SaySo DesignTokens palette + the Luna brand green for primary actions.
enum IslandTokens {
    static let background = Color.black
    /// #181818 cards.
    static let card = Color(red: 24 / 255, green: 24 / 255, blue: 24 / 255)
    /// #121212 list items.
    static let listItem = Color(red: 18 / 255, green: 18 / 255, blue: 18 / 255)
    /// #F55A5A recording dot / destructive.
    static let recording = Color(red: 245 / 255, green: 90 / 255, blue: 90 / 255)
    /// #3CAF85 Luna brand green (Mac upgrade decision U6: the floating surfaces stay dark, only the accent moves from the
    /// old dark-mode #7FBF80 to the iOS phase-2 green). Island 已开麦 / 开麦 / 译音 / 固定 / 双语, the meeting mini window's
    /// 已开麦 / 正在说话 and the bottom-subtitle bar's 双语 / 背景 / 麦克风 all read it. Text on a solid fill stays black.
    static let brandRGB: (red: Int, green: Int, blue: Int) = (0x3C, 0xAF, 0x85)
    static let brand = Color(red: Double(brandRGB.red) / 255, green: Double(brandRGB.green) / 255, blue: Double(brandRGB.blue) / 255)
    static let textPrimary = Color.white
    /// U6 contrast: a selected plain control whose fill is the brand green *tint* (bottom-subtitle 背景 / 麦克风, island
    /// 译音 / 固定) reads white on it; #3CAF85 text on its own 22–28 % tint over the dark surfaces is too faint. The tint
    /// stays the fill, so "selected" still reads green. (Solid brand fills keep black text.)
    static let onBrandTint = textPrimary
    /// The opacity of that tint (island buttons; the subtitle bar uses `subtitleBrandTintOpacity`).
    static let brandTintOpacity: Double = 0.22
    static let subtitleBrandTintOpacity: Double = 0.28
    static let textSecondary = Color(red: 0.69, green: 0.70, blue: 0.72)
    static let textTertiary = Color(red: 0.43, green: 0.44, blue: 0.47)
    static let border = Color.white.opacity(0.10)
    static let surface = Color.white.opacity(0.06)
    static let highlight = Color.yellow

    static let closedTopRadius: CGFloat = 10
    static let closedBottomRadius: CGFloat = 22
    static let openedTopRadius: CGFloat = 19
    static let openedBottomRadius: CGFloat = 24

    static let openAnimation = Animation.spring(response: 0.42, dampingFraction: 0.8, blendDuration: 0)
    static let closeAnimation = Animation.spring(response: 0.45, dampingFraction: 1.0, blendDuration: 0)
}

extension NSScreen {
    var islandHasNotch: Bool { safeAreaInsets.top > 0 }

    /// Notch size (SaySo Extension.swift); a fallback pill size without one.
    var islandNotchSize: CGSize {
        guard safeAreaInsets.top > 0 else { return CGSize(width: 0, height: 0) }
        let left = auxiliaryTopLeftArea?.width ?? 0
        let right = auxiliaryTopRightArea?.width ?? 0
        guard left > 0, right > 0 else { return CGSize(width: 180, height: safeAreaInsets.top) }
        return CGSize(width: frame.width - left - right + 4, height: safeAreaInsets.top)
    }
}
