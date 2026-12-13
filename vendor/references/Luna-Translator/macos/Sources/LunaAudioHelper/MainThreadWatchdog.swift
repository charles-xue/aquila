// #4: the island and the bottom subtitles live on the main thread; when it
// stalls the helper keeps running (audio, IPC) but every caption surface
// freezes and nothing outside can tell. A 0.5 s heartbeat on the main run loop
// (common modes) is checked once a second from a background queue, only while
// a caption surface or a preview is visible. A 3 s stall logs a WARN; an 8 s
// stall aborts, so ReportCrash writes a .ips with the main-thread stack and
// Electron restarts the helper (reason "watchdog", PROTOCOL.md § Main-thread
// watchdog). A second probe on the `.default` mode only logs (the run loop is
// stuck in a tracking mode while common-mode timers still fire).

import AppKit
import LunaAudioCore

final class MainThreadWatchdog: @unchecked Sendable {
    static let heartbeatInterval: TimeInterval = 0.5
    static let checkInterval: TimeInterval = 1

    private let lock = NSLock()
    private var lastBeat: TimeInterval
    private var lastDefaultBeat: TimeInterval
    private var armed = false
    private var sleeping = false
    private var detector = MainThreadStallDetector()
    private var trackingWarned = false

    private let clock: @Sendable () -> TimeInterval
    private let onAbort: @Sendable (TimeInterval) -> Void
    private let isArmed: @MainActor () -> Bool
    private let queue = DispatchQueue(label: "luna.watchdog", qos: .userInitiated)
    private var checker: DispatchSourceTimer?
    private var timers: [Timer] = []
    private var observers: [NSObjectProtocol] = []
    private var activity: NSObjectProtocol?

    /// `isArmed` runs on the main thread at every heartbeat: true while a caption surface or a preview is visible.
    init(clock: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         isArmed: @escaping @MainActor () -> Bool,
         onAbort: @escaping @Sendable (TimeInterval) -> Void = { MainThreadWatchdog.abortForCrashReport(stalled: $0) }) {
        self.clock = clock
        self.isArmed = isArmed
        self.onAbort = onAbort
        let now = clock()
        lastBeat = now
        lastDefaultBeat = now
    }

    @Sendable static func abortForCrashReport(stalled: TimeInterval) {
        Log.error("main thread stalled \(Int(stalled))s, aborting for crash report")
        abort()
    }

    // MARK: lifecycle

    @MainActor
    func start() {
        guard checker == nil else { return }
        let common = Timer(timeInterval: Self.heartbeatInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.beat() }
        }
        common.tolerance = 0.05
        RunLoop.main.add(common, forMode: .common)
        let probe = Timer(timeInterval: Self.heartbeatInterval, repeats: true) { [weak self] _ in self?.defaultBeat() }
        probe.tolerance = 0.05
        RunLoop.main.add(probe, forMode: .default)
        timers = [common, probe]
        beat()

        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { [weak self] _ in
            self?.setSleeping(true)
        })
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [weak self] _ in
            self?.setSleeping(false)
        })

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Self.checkInterval, repeating: Self.checkInterval, leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in self?.check() }
        timer.resume()
        checker = timer
    }

    @MainActor
    func stop() {
        checker?.cancel()
        checker = nil
        timers.forEach { $0.invalidate() }
        timers.removeAll()
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers.removeAll()
        updateActivity(false)
    }

    // MARK: heartbeats (main thread)

    @MainActor
    func beat() {
        let nowArmed = isArmed()
        let now = clock()
        lock.lock()
        lastBeat = now
        let changed = nowArmed != armed
        armed = nowArmed
        lock.unlock()
        if changed { updateActivity(nowArmed) }
    }

    func defaultBeat() {
        let now = clock()
        lock.lock()
        lastDefaultBeat = now
        let warned = trackingWarned
        trackingWarned = false
        lock.unlock()
        if warned { Log.info("[watchdog] main run loop left the tracking mode") }
    }

    /// While armed, App Nap must not slow the heartbeat into a false stall.
    @MainActor
    private func updateActivity(_ on: Bool) {
        if on, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep],
                                                             reason: "Luna captions visible")
        } else if !on, let token = activity {
            ProcessInfo.processInfo.endActivity(token)
            activity = nil
        }
    }

    func setSleeping(_ value: Bool) {
        let now = clock()
        lock.lock()
        sleeping = value
        if !value {
            // The time asleep is not a stall.
            lastBeat = now
            lastDefaultBeat = now
            detector.reset()
            trackingWarned = false
        }
        lock.unlock()
        Log.info("[watchdog] \(value ? "system sleeping: paused" : "system woke: reset")")
    }

    // MARK: checker (background queue; also called directly by tests)

    func check() {
        let now = clock()
        lock.lock()
        if sleeping {
            lock.unlock()
            return
        }
        let verdict = detector.check(now: now, lastBeat: lastBeat, armed: armed)
        let commonFresh = now - lastBeat < MainThreadStallDetector.warnAfter
        let defaultStalled = now - lastDefaultBeat
        var logTracking = false
        if armed, commonFresh, defaultStalled >= MainThreadStallDetector.warnAfter, !trackingWarned {
            trackingWarned = true
            logTracking = true
        }
        lock.unlock()
        if logTracking {
            Log.warn("[watchdog] main run loop has not run its default mode for \(Int(defaultStalled))s (tracking loop?)")
        }
        switch verdict {
        case let .warn(stalled):
            Log.warn("[watchdog] main thread stalled \(Int(stalled))s")
        case let .recovered(stalled):
            Log.warn("[watchdog] main thread recovered after \(String(format: "%.1f", stalled))s")
        case let .abort(stalled):
            onAbort(stalled)
        case nil:
            break
        }
    }

    var isArmedForTests: Bool {
        lock.lock()
        defer { lock.unlock() }
        return armed
    }
}
