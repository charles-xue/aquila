import AppKit
import Foundation
import LunaCommunityMacCore
import SwiftUI

private func parseSmokeArgs(_ args: [String]) -> (url: String, password: String)? {
    guard args.contains("--smoke") else { return nil }
    var url = "http://localhost:8088"
    var password = ProcessInfo.processInfo.environment["ADMIN_PASSWORD"] ?? ""
    var i = 1
    while i < args.count {
        switch args[i] {
        case "--url" where i + 1 < args.count:
            url = args[i + 1]
            i += 2
        case "--password" where i + 1 < args.count:
            password = args[i + 1]
            i += 2
        default:
            i += 1
        }
    }
    return (url, password)
}

if let smoke = parseSmokeArgs(CommandLine.arguments) {
    let semaphore = DispatchSemaphore(value: 0)
    var exitCode: Int32 = 1
    Task {
        do {
            let result = try await MacSmokeRunner.run(address: smoke.url, password: smoke.password)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(result)
            print(String(decoding: data, as: UTF8.self))
            exitCode = result.ok ? 0 : 2
        } catch {
            fputs("smoke failed: \(error.localizedDescription)\n", stderr)
            exitCode = 1
        }
        semaphore.signal()
    }
    semaphore.wait()
    exit(exitCode)
}

@MainActor
final class LunaCommunityAppDelegate: NSObject, NSApplicationDelegate {
    let workspace = MacWorkspace()
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        buildMenu()

        let rootView = LunaCommunityRootView(workspace: workspace)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Luna Translator — macOS Community"
        window.center()
        window.contentView = NSHostingView(rootView: rootView)
        window.makeKeyAndOrderFront(nil)
        self.window = window

        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    @objc private func toggleMuteMenuAction() {
        workspace.toggleMute()
    }

    @objc private func toggleFloatingSubtitlesMenuAction() {
        workspace.toggleFloatingSubtitles()
    }

    private func buildMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Luna Translator", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let controlsMenuItem = NSMenuItem()
        mainMenu.addItem(controlsMenuItem)
        let controlsMenu = NSMenu(title: "Session")
        let muteItem = NSMenuItem(
            title: "Mute / Unmute Translated Audio",
            action: #selector(toggleMuteMenuAction),
            keyEquivalent: "m"
        )
        muteItem.target = self
        controlsMenu.addItem(muteItem)

        let subtitleItem = NSMenuItem(
            title: "Toggle Floating Subtitles",
            action: #selector(toggleFloatingSubtitlesMenuAction),
            keyEquivalent: "S"
        )
        subtitleItem.target = self
        controlsMenu.addItem(subtitleItem)
        controlsMenuItem.submenu = controlsMenu

        NSApp.mainMenu = mainMenu
    }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { LunaCommunityAppDelegate() }
app.delegate = delegate
app.run()
