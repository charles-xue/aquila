import Foundation

/// #4 main-thread watchdog, pure part (PROTOCOL.md § Main-thread watchdog). A heartbeat on the
/// main run loop records when it last ran and whether a caption surface was visible then; a
/// background checker feeds both into `check` once a second. Times are monotonic seconds
/// (`ProcessInfo.systemUptime`), never wall-clock dates.
public struct MainThreadStallDetector: Equatable, Sendable {
    /// A stall this long logs a WARN.
    public static let warnAfter: TimeInterval = 3
    /// A stall this long aborts the helper (ReportCrash writes a .ips; Electron restarts it).
    public static let abortAfter: TimeInterval = 8

    public enum Verdict: Equatable, Sendable {
        /// Stalled ≥ warnAfter (reported once per stall).
        case warn(stalled: TimeInterval)
        /// Stalled ≥ abortAfter (reported once).
        case abort(stalled: TimeInterval)
        /// The heartbeat ran again after a warned stall.
        case recovered(stalled: TimeInterval)
    }

    public private(set) var warned = false
    public private(set) var aborted = false
    private var longest: TimeInterval = 0

    public init() {}

    /// `lastBeat`: uptime of the newest heartbeat; `armed`: a surface / preview was visible at that
    /// heartbeat (nothing visible → nothing to protect, and App Nap may legitimately slow the timer).
    public mutating func check(now: TimeInterval, lastBeat: TimeInterval, armed: Bool) -> Verdict? {
        guard !aborted else { return nil }
        let stalled = max(0, now - lastBeat)
        guard armed else {
            // Disarmed (or reset): forget a pending warning silently.
            warned = false
            longest = 0
            return nil
        }
        if stalled >= Self.abortAfter {
            aborted = true
            return .abort(stalled: stalled)
        }
        if stalled >= Self.warnAfter {
            longest = max(longest, stalled)
            guard !warned else { return nil }
            warned = true
            return .warn(stalled: stalled)
        }
        if warned {
            warned = false
            defer { longest = 0 }
            return .recovered(stalled: longest)
        }
        return nil
    }

    /// After a wake from sleep: the gap is not a stall.
    public mutating func reset() {
        warned = false
        longest = 0
    }
}
