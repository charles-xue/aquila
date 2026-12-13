// #2: macOS terminates the helper itself on logout, on 「退出并重新打开」 after a
// privacy (TCC) change and on `tell application … to quit`. Without a delegate
// NSApplication just exits(0) and Electron, seeing a quiet exit, restarts the
// helper. The delegate tells Electron first (`{"event":"systemQuit"}`, plus
// `reason` logout / restart / shutdown from kAEQuitReason), then
// lets the termination proceed at once: no capture teardown on the main
// thread (it waits on the control queue and could hold the quit).

import AppKit
import LunaAudioCore

final class HelperAppDelegate: NSObject, NSApplicationDelegate {
    private let notifySystemQuit: (String?) -> Void
    private let quitReason: () -> String?
    private(set) var sentSystemQuit = false

    /// `notifySystemQuit` sends the event (with the quit reason, nil for a plain quit) and waits (bounded)
    /// for it to reach the socket. `quitReason` reads the reason of the Apple Event being handled.
    init(quitReason: @escaping () -> String? = HelperAppDelegate.currentQuitReason,
         notifySystemQuit: @escaping (String?) -> Void) {
        self.quitReason = quitReason
        self.notifySystemQuit = notifySystemQuit
    }

    /// logout / restart / shutdown from the current `quit` Apple Event's `kAEQuitReason` (`why?`) attribute.
    static func currentQuitReason() -> String? {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              let descriptor = event.attributeDescriptor(forKeyword: HelperEventMessage.fourCharCode("why?")) else { return nil }
        let code = descriptor.enumCodeValue != 0 ? descriptor.enumCodeValue : descriptor.typeCodeValue
        return HelperEventMessage.systemQuitReason(fourCharCode: code)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if !sentSystemQuit {
            sentSystemQuit = true
            let reason = quitReason()
            Log.info("macOS asked the helper to quit (\(reason ?? "quit")); telling Electron (systemQuit)")
            notifySystemQuit(reason)
        }
        return .terminateNow
    }
}
