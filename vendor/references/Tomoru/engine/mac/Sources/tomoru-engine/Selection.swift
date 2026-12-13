import ApplicationServices
import Cocoa
import Carbon

func selectionAccess() -> String { tccPreflight("kTCCServiceAccessibility") }

private func attribute(_ e: AXUIElement, _ name: String) -> AnyObject? {
    var v: AnyObject?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
}

private func parameterized(_ e: AXUIElement, _ name: String, _ p: AnyObject) -> AnyObject? {
    var v: AnyObject?
    return AXUIElementCopyParameterizedAttributeValue(e, name as CFString, p, &v) == .success ? v : nil
}

private func selectedText(of e: AXUIElement) -> String?? {
    if attribute(e, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole { return .some(nil) }
    if let t = attribute(e, kAXSelectedTextAttribute) as? String, !t.isEmpty { return t }
    if let range = attribute(e, "AXSelectedTextMarkerRange"),
       let t = parameterized(e, "AXStringForTextMarkerRange", range) as? String, !t.isEmpty {
        return t
    }
    return nil
}

private func owner(at p: CGPoint) -> pid_t? {
    let wide = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(wide, 0.3)
    var hit: AXUIElement?
    var pid: pid_t = 0
    guard AXUIElementCopyElementAtPosition(wide, Float(p.x), Float(p.y), &hit) == .success, let hit,
          AXUIElementGetPid(hit, &pid) == .success else { return NSWorkspace.shared.frontmostApplication?.processIdentifier }
    return pid
}

func readSelection(at p: CGPoint) -> String? {
    guard !IsSecureEventInputEnabled(), let pid = owner(at: p) else { return nil }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.3)
    AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    guard let focused = attribute(app, kAXFocusedUIElementAttribute) else { return nil }
    var e = focused as! AXUIElement
    for _ in 0..<6 {
        if let found = selectedText(of: e) { return found }
        guard let parent = attribute(e, kAXParentAttribute) else { return nil }
        e = parent as! AXUIElement
    }
    return nil
}

let selectionReadDelays: [TimeInterval] = [0.05, 0.15]

final class SelectionWatcher {
    private var monitors: [Any] = []
    private var down = CGPoint.zero
    private var released = 0
    private var before: String?

    func start() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .scrollWheel]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] in self?.handle($0) }) {
            monitors.append(m)
        }
    }

    private func handle(_ event: NSEvent) {
        let at = pointer()
        switch event.type {
        case .leftMouseDown:
            down = at
            dismiss(at)
            if event.clickCount == 1 {
                DispatchQueue.main.async { [self] in before = readSelection(at: at) }
            }
        case .rightMouseDown, .otherMouseDown, .scrollWheel:
            dismiss(at)
        case .leftMouseUp:
            if hypot(at.x - down.x, at.y - down.y) >= minDrag || event.clickCount >= 2 {
                released += 1
                read(at, released, selectionReadDelays)
            }
        default:
            break
        }
    }

    private func dismiss(_ at: CGPoint) {
        released += 1
        send(.dismiss(at))
    }

    private func read(_ at: CGPoint, _ release: Int, _ delays: [TimeInterval]) {
        guard let delay = delays.first else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [self] in
            guard release == released else { return }
            guard let text = readSelection(at: at) else {
                read(at, release, Array(delays.dropFirst()))
                return
            }
            if text != before, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                send(.selection(text, at))
            }
        }
    }
}

func watchSelection() -> Never {
    if selectionAccess() != "granted" { fail("no-permission", "Accessibility is off for this app") }
    Thread.detachNewThread {
        while readLine() != nil {}
        exit(0)
    }
    signal(SIGINT) { _ in exit(0) }
    signal(SIGTERM) { _ in exit(0) }
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let watcher = SelectionWatcher()
    watcher.start()
    withExtendedLifetime(watcher) { app.run() }
    exit(0)
}
