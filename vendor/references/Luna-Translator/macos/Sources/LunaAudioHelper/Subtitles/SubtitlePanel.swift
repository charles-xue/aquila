// Bottom-subtitles window: a borderless, non-activating, never-key panel that
// floats over every app (including full-screen Spaces) and lets every click
// through except on the hover bar. It never takes focus: only
// orderFrontRegardless() / orderOut(nil) are used on it.

import AppKit
import SwiftUI

final class SubtitlePanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Order matters: isFloatingPanel resets the level, so set it first.
        isFloatingPanel = true
        level = .statusBar // 25: above normal / floating windows, below the island (.mainMenu + 3)
        becomesKeyOnlyIfNeeded = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = true // only through performDrag(with:) from the drag handle
        isMovableByWindowBackground = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isExcludedFromWindowsMenu = true
        hidesOnDeactivate = false
        allowsToolTipsWhenApplicationIsInactive = true
        ignoresMouseEvents = true
        acceptsMouseMovedEvents = false
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)
        // sharingType stays at the default: subtitles appear in screen shares / recordings (D6).
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Last resort: a mouse-down that reaches the panel outside the bar (a
    /// stale ignoresMouseEvents) is dropped and the panel goes back to
    /// click-through. Reposting it would need Accessibility.
    override func sendEvent(_ event: NSEvent) {
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type),
           let contentView, contentView.hitTest(event.locationInWindow) == nil {
            ignoresMouseEvents = true
            return
        }
        super.sendEvent(event)
    }
}

/// Buttons work on the first click in a never-key panel; everything outside
/// the hover bar returns nil from hitTest so clicks fall through.
final class SubtitleHostingView<Content: View>: NSHostingView<Content> {
    /// Flipped (top-left origin) local rect of the hover bar; `.null` when there is no bar.
    var interactiveRectLocal: CGRect = .null

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !interactiveRectLocal.isNull else { return nil }
        let local = convert(point, from: superview)
        let topLeft = isFlipped ? local : CGPoint(x: local.x, y: bounds.height - local.y)
        guard interactiveRectLocal.contains(topLeft) else { return nil }
        return super.hitTest(point)
    }
}
