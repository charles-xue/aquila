import AppKit
import CoreGraphics
import Foundation
import LunaAudioCore

let usage = """
usage:
  LunaAudioHelper --socket <path>          connect to Electron's Unix socket (see PROTOCOL.md)
  LunaAudioHelper list-devices
  LunaAudioHelper capture --source mic|system --seconds N --out file.wav [--device UID] [--exclude-pid PID ...] [--aec]
  LunaAudioHelper selftest-echo [--seconds 6]
  LunaAudioHelper selftest-aec [--volume 0.5] [--trials 3] [--skip-foreign]   (plays a short speech clip on the default output)
  LunaAudioHelper island-demo [--seconds 8] [--open] [--display source|translation|bilingual] [--font-scale 1.0] [--click-through]
                              [--surface island|subtitles|both] [--backdrop] [--subtitle-font-scale 1.0] [--locked] [--preview] [--bar]
                              [--paused] [--confirm-stop] [--show-unlock]
                              [--subtitle-align left|center|right] [--subtitle-lines 1|2|3] [--subtitle-width narrow|standard|wide]
                              [--backdrop-opacity 0.45] [--meeting on|off|locked|requested]
                              [--preview-hold] [--pinned] [--island-width narrow|standard|wide] [--subtitle-opacity 0.75] [--move-hint]
                              [--island-placement top|topLeft|topRight]
                              [--screen WxH [--notch-width 185]] [--subtitle-preset top|bottomLeft|bottomRight]
                              [--stress] [--debug-stall-main SECONDS (debug builds)]
"""

struct Arguments {
    var positional: [String] = []
    var options: [String: [String]] = [:]

    init(_ argv: [String]) {
        var i = 0
        while i < argv.count {
            let arg = argv[i]
            if arg.hasPrefix("--") {
                let key = String(arg.dropFirst(2))
                let value = i + 1 < argv.count && !argv[i + 1].hasPrefix("--") ? argv[i + 1] : ""
                options[key, default: []].append(value)
                i += value.isEmpty ? 1 : 2
            } else {
                positional.append(arg)
                i += 1
            }
        }
    }

    func value(_ key: String) -> String? { options[key]?.last.flatMap { $0.isEmpty ? nil : $0 } }
    func double(_ key: String, default fallback: Double) -> Double { value(key).flatMap(Double.init) ?? fallback }
}

func printLine(_ object: [String: Any]) {
    FileHandle.standardOutput.write(Data((JSONLine.string(object) + "\n").utf8))
}

/// Runs an async CLI command on the cooperative pool while the main queue keeps
/// servicing (AVAudioEngine / SCK deliver some work there), then exits.
func runAsync(_ body: @escaping () async -> [String: Any]) -> Never {
    Task.detached {
        let result = await body()
        printLine(result)
        exit(result["error"] == nil ? 0 : 2)
    }
    dispatchMain()
}

/// Socket mode and island-demo run AppKit (the captions island) on the main
/// thread: an accessory app, so no Dock icon, no menu bar, no activation.
/// The main dispatch queue keeps being serviced by the NSApplication run loop.
/// `delegate` (socket mode: HelperAppDelegate) is kept alive for the process lifetime.
func runAccessoryApp(delegate: NSApplicationDelegate? = nil, _ setup: @escaping () -> Void) -> Never {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    if let delegate {
        app.delegate = delegate
        _ = Unmanaged.passRetained(delegate as AnyObject)
    }
    DispatchQueue.main.async(execute: setup)
    app.run()
    exit(0)
}

signal(SIGPIPE, SIG_IGN)
_ = CGMainDisplayID() // establishes the WindowServer connection SCK needs in a CLI process

let args = Arguments(Array(CommandLine.arguments.dropFirst()))

if let socketPath = args.value("socket") {
    do {
        let connection = try IPCConnection.connect(path: socketPath)
        _ = NSApplication.shared // before any window is created (the island is created lazily)
        let island = IslandHost()
        let session = HelperSession(connection: connection, island: island)
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { connection.close(reason: "signal \(sig)") }
            source.resume()
            _ = Unmanaged.passRetained(source) // keep alive for process lifetime
        }
        session.run()
        // #4: abort on an 8 s main-thread stall while a caption surface is visible (Electron restarts us).
        let watchdog = MainThreadWatchdog(isArmed: { island.surfacesVisible }, onAbort: { [weak session] stalled in
            session?.notifyWatchdogAbort(stalled: stalled)
            MainThreadWatchdog.abortForCrashReport(stalled: stalled)
        })
        let delegate = HelperAppDelegate { [weak session] reason in session?.notifySystemQuit(reason: reason) }
        withExtendedLifetime((session, watchdog)) {
            runAccessoryApp(delegate: delegate) {
                MainActor.assumeIsolated { watchdog.start() }
            }
        }
    } catch {
        Log.error("\(error)")
        exit(1)
    }
}

switch args.positional.first {
case "list-devices":
    printLine(SelfTest.listDevices())
    exit(0)
case "capture":
    guard let raw = args.value("source"), let source = CaptureSource(wireName: raw), source != .dual,
          let out = args.value("out")
    else {
        printLine(SelfTest.error("bad_args", usage))
        exit(64)
    }
    let pids = (args.options["exclude-pid"] ?? []).compactMap { Int32($0) }
    let seconds = args.double("seconds", default: 3)
    let device = args.value("device")
    let aec = args.options["aec"] != nil
    runAsync { await SelfTest.capture(source: source, seconds: seconds, out: out, device: device, excludePids: pids, echoCancellation: aec) }
case "selftest-echo":
    let seconds = args.double("seconds", default: 6)
    runAsync { await SelfTest.echo(seconds: seconds) }
case "selftest-aec":
    let volume = Float(args.double("volume", default: 0.5))
    let skipForeign = args.options["skip-foreign"] != nil
    let trials = max(1, min(10, Int(args.double("trials", default: 3))))
    runAsync { await SelfTestAEC.run(volume: max(0, min(1, volume)), skipForeign: skipForeign, trials: trials) }
case "island-demo":
    var options = IslandDemo.Options()
    options.seconds = args.double("seconds", default: 8)
    options.open = args.options["open"] != nil
    options.clickThrough = args.options["click-through"] != nil
    options.fontScale = args.double("font-scale", default: 1)
    if let raw = args.value("display") {
        guard let display = IslandDisplay(rawValue: raw) else {
            printLine(SelfTest.error("bad_args", usage))
            exit(64)
        }
        options.display = display
    }
    if let raw = args.options["surface"]?.last {
        guard let surface = CaptionSurface(rawValue: raw) else {
            printLine(SelfTest.error("bad_args", usage))
            exit(64)
        }
        options.surface = surface
    }
    options.backdrop = args.options["backdrop"] != nil
    options.locked = args.options["locked"] != nil
    options.preview = args.options["preview"] != nil
    options.bar = args.options["bar"] != nil
    options.paused = args.options["paused"] != nil
    options.confirmStop = args.options["confirm-stop"] != nil
    options.showUnlock = args.options["show-unlock"] != nil
    options.subtitleFontScale = args.double("subtitle-font-scale", default: 1)
    if let raw = args.value("subtitle-align") {
        guard let alignment = SubtitleAlignment(rawValue: raw) else {
            printLine(SelfTest.error("bad_args", usage))
            exit(64)
        }
        options.subtitleAlignment = alignment
    }
    if let raw = args.value("subtitle-lines") {
        guard let lines = Int(raw), SubtitleConfig.maxLinesRange.contains(lines) else {
            printLine(SelfTest.error("bad_args", usage))
            exit(64)
        }
        options.subtitleMaxLines = lines
    }
    if let raw = args.value("subtitle-width") {
        guard let width = SubtitleWidth(rawValue: raw) else {
            printLine(SelfTest.error("bad_args", usage))
            exit(64)
        }
        options.subtitleWidth = width
    }
    options.backdropOpacity = args.double("backdrop-opacity", default: SubtitleConfig.defaultBackdropOpacity)
    options.previewHold = args.options["preview-hold"] != nil
    options.pinned = args.options["pinned"] != nil
    options.moveHint = args.options["move-hint"] != nil
    options.stress = args.options["stress"] != nil
    if let raw = args.value("island-width") {
        guard let width = IslandWidth(rawValue: raw) else {
            printLine(SelfTest.error("bad_args", usage))
            exit(64)
        }
        options.islandWidth = width
    }
    if let raw = args.value("island-placement") {
        guard let placement = IslandPlacement(rawValue: raw) else {
            printLine(SelfTest.error("bad_args", usage))
            exit(64)
        }
        options.islandPlacement = placement
    }
    if let raw = args.value("subtitle-opacity") {
        guard let opacity = Double(raw) else {
            printLine(SelfTest.error("bad_args", usage))
            exit(64)
        }
        options.subtitleOpacity = SubtitleConfig.clampOpacity(opacity)
    }
    if let raw = args.value("screen") {
        guard let size = IslandDemo.VirtualScreen.parse(raw) else {
            printLine(SelfTest.error("bad_args", usage))
            exit(64)
        }
        options.screen = size
    }
    if let raw = args.value("notch-width") {
        guard let width = Double(raw), width >= 0, width <= 600 else {
            printLine(SelfTest.error("bad_args", usage))
            exit(64)
        }
        options.notchWidth = width
    }
    if let raw = args.value("subtitle-preset") {
        guard ["top", "bottomLeft", "bottomRight"].contains(raw) else {
            printLine(SelfTest.error("bad_args", usage))
            exit(64)
        }
        options.subtitlePreset = raw
    }
    if let raw = args.value("debug-stall-main") { options.debugStallMain = Double(raw) }
    if let raw = args.value("meeting") {
        guard let microphone = MeetingMicrophone(rawValue: raw) else {
            printLine(SelfTest.error("bad_args", usage))
            exit(64)
        }
        options.meeting = microphone
    }
    runAccessoryApp {
        MainActor.assumeIsolated {
            let demo = IslandDemo(options: options)
            demo.run()
            _ = Unmanaged.passRetained(demo) // lives until exit
        }
    }
default:
    FileHandle.standardError.write(Data((usage + "\n").utf8))
    exit(64)
}
