// 第22条 M17 (capability islandScreen): the connected displays as ScreenDescriptor (CGDirectDisplayID, CGDisplay UUID,
// localized name, menu-bar display) and the `displays` event that keeps Electron's list fresh. The choice itself is
// LunaAudioCore.ScreenSelection (pure, unit-tested over fake lists).

import AppKit
import CoreGraphics
import LunaAudioCore

enum IslandScreens {
    /// CGDisplay UUID of a CGDirectDisplayID (stable across reconnects), upper-case; nil when CoreGraphics has none.
    static func uuid(of displayId: UInt32) -> String? {
        guard let cf = CGDisplayCreateUUIDFromDisplayID(displayId)?.takeRetainedValue(),
              let string = CFUUIDCreateString(nil, cf) as String? else { return nil }
        return IslandScreenTarget.normalizedUUID(string)
    }

    /// NSScreen.screens as descriptors, paired with their screen (menu-bar display first, as NSScreen orders them).
    /// A screen without a display id or UUID is left out (it cannot be picked; follow-main still reaches it).
    static func live(_ screens: [NSScreen] = NSScreen.screens) -> [(screen: NSScreen, descriptor: ScreenDescriptor)] {
        screens.enumerated().compactMap { index, screen in
            guard let id = screen.displayId, let uuid = uuid(of: id) else { return nil }
            let name = screen.localizedName.trimmingCharacters(in: .whitespacesAndNewlines)
            return (screen, ScreenDescriptor(id: id, uuid: uuid, name: name.isEmpty ? "Display \(index + 1)" : name, isMain: index == 0))
        }
    }

    /// The NSScreen for `target`: a chosen display while it is connected, else the menu-bar screen (as before M17).
    /// 跟随主屏 never goes through the descriptor list: a menu-bar screen without a UUID (left out of `live`) must not
    /// hand the island to the next display.
    static func screen(for target: IslandScreenTarget, screens: [NSScreen] = NSScreen.screens) -> NSScreen {
        let menuBar = screens.first ?? NSScreen.main ?? NSScreen()
        guard case .display = target else { return menuBar }
        let pairs = live(screens)
        guard let id = ScreenSelection.chosenConnectedId(target, screens: pairs.map(\.descriptor)),
              let match = pairs.first(where: { $0.descriptor.id == id }) else { return menuBar }
        return match.screen
    }
}

/// Sends the `displays` event once when started and again whenever the list (ids, UUIDs, names, main) changes.
/// Main thread only (NSScreen); `send` must be safe to call from it (IPCConnection writes are queue-serialised).
@MainActor
final class DisplayListReporter {
    private var observer: NSObjectProtocol?
    private var last: [ScreenDescriptor]?
    private let send: ([String: Any]) -> Void
    /// Test hook: the current list (IslandScreens.live in the app).
    var current: () -> [ScreenDescriptor] = { IslandScreens.live().map(\.descriptor) }

    init(send: @escaping ([String: Any]) -> Void) {
        self.send = send
    }

    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.report() } }
        report()
    }

    /// Emits the list unless it is the one sent last (a resolution change alone sends nothing).
    func report() {
        let list = current()
        guard list != last else { return }
        last = list
        send(ScreenSelection.displaysEvent(list))
    }
}
