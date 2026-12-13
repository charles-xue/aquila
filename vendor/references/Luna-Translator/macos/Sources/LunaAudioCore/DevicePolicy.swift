import Foundation

/// Where the TTS player should be routed after a CoreAudio change.
///
/// Headphones first: when the device the player is bound to disappears, the
/// player pauses and reports it. It never re-routes to whatever the system
/// picks next (usually the built-in speakers), because translated speech on
/// speakers leaks into the microphone and the room.
public enum OutputRouteDecision: Equatable, Sendable {
    /// Nothing to do.
    case keep
    /// Bind the player to this device UID (it exists).
    case rebind(String)
    /// The device the player is (or was asked to be) on is gone: pause.
    case lost(String)
}

/// Whether an output is heard only by the user (headphones) or by the room.
public enum OutputListeningKind: String, Equatable, Sendable {
    case headphones
    case speakers
    /// Virtual / aggregate / anything we cannot tell. Treated like headphones
    /// when it is the device we play on, never as a safe fallback target.
    case unknown
}

/// The device the player is bound to and what it was when it was bound.
public struct OutputBinding: Equatable, Sendable {
    public var uid: String
    public var kind: OutputListeningKind

    public init(uid: String, kind: OutputListeningKind) {
        self.uid = uid
        self.kind = kind
    }
}

/// What CoreAudio reports right now.
public struct OutputRouteObservation: Equatable, Sendable {
    /// UIDs of the current output devices.
    public var available: Set<String>
    /// UID of the current default output device.
    public var currentDefault: String?
    /// Current kind per UID (missing = `.unknown`). Only the bound device and
    /// the default need an entry.
    public var kinds: [String: OutputListeningKind]
    /// UIDs still listed but reporting `kAudioDevicePropertyDeviceIsAlive == 0`.
    public var notAlive: Set<String>

    public init(available: Set<String>, currentDefault: String?,
                kinds: [String: OutputListeningKind] = [:], notAlive: Set<String> = []) {
        self.available = available
        self.currentDefault = currentDefault
        self.kinds = kinds
        self.notAlive = notAlive
    }

    public func isPresent(_ uid: String) -> Bool { available.contains(uid) && !notAlive.contains(uid) }
    public func kind(_ uid: String) -> OutputListeningKind { kinds[uid] ?? .unknown }
}

public enum OutputRoutePolicy {
    /// - Parameters:
    ///   - selected: UID chosen with `setOutput`; nil = follow the system default.
    ///   - bound: device the player is currently bound to (and its kind when
    ///     bound); nil = never bound yet.
    ///
    /// Rules:
    /// - The bound device vanished, is no longer alive, or was headphones and
    ///   now reports speakers (jack pulled on a device whose headphone jack and
    ///   speakers share one CoreAudio device, e.g. Intel Macs): `.lost`.
    /// - Explicit selection: never replaced by another device.
    /// - Follow-default: a default change is followed only when it cannot be
    ///   the system falling back from headphones to the room, i.e. when the old
    ///   device was speakers or the new default is headphones. Otherwise
    ///   `.lost`: CoreAudio does not order "default changed" before or after
    ///   "device removed", so a default that moved off headphones to speakers
    ///   while the headphones are still listed is treated as a loss; only
    ///   `setOutput` moves TTS to speakers.
    public static func evaluate(selected: String?, bound: OutputBinding?, observed: OutputRouteObservation) -> OutputRouteDecision {
        if let bound, bound.uid == (selected ?? bound.uid) {
            if !observed.isPresent(bound.uid) { return .lost(bound.uid) }
            if bound.kind != .speakers, observed.kind(bound.uid) == .speakers { return .lost(bound.uid) }
        }
        if let selected {
            guard observed.isPresent(selected) else { return .lost(selected) }
            return bound?.uid == selected ? .keep : .rebind(selected)
        }
        if let bound {
            guard let next = observed.currentDefault, next != bound.uid, observed.isPresent(next) else { return .keep }
            if bound.kind == .speakers || observed.kind(next) == .headphones { return .rebind(next) }
            return .lost(bound.uid)
        }
        guard let next = observed.currentDefault, observed.isPresent(next) else { return .keep }
        return .rebind(next)
    }

    /// Kind of a device the player stays bound to after a `.keep`: a device
    /// that became headphones (jack plugged in) is held to the headphone rule
    /// from now on; one that turned into speakers keeps its recorded kind (that
    /// case is `.lost` before it gets here).
    public static func refreshedKind(recorded: OutputListeningKind, current: OutputListeningKind) -> OutputListeningKind {
        current == .headphones ? .headphones : recorded
    }

    /// Classifies an output device from its CoreAudio properties.
    /// - Parameters:
    ///   - transport: `AudioDevices` transport name (`built_in`, `bluetooth`, `usb`, ...).
    ///   - dataSource: output-scope `kAudioDevicePropertyDataSource`, if the device has one.
    ///   - jackConnected: output-scope `kAudioDevicePropertyJackIsConnected`, if supported.
    public static func classify(transport: String, name: String, dataSource: UInt32?, jackConnected: Bool?) -> OutputListeningKind {
        if let dataSource {
            switch dataSource {
            case DataSource.headphones: return .headphones
            case DataSource.internalSpeaker, DataSource.externalSpeaker: return .speakers
            default: break
            }
        }
        if let jackConnected { return jackConnected ? .headphones : .speakers }
        switch transport {
        case "hdmi", "displayport", "airplay": return .speakers
        default: break
        }
        let lower = name.lowercased()
        if ["headphone", "headset", "earphone", "earbud", "airpods", "耳机"].contains(where: lower.contains) { return .headphones }
        if ["speaker", "扬声器"].contains(where: lower.contains) { return .speakers }
        switch transport {
        case "bluetooth", "bluetooth_le", "usb": return .headphones
        case "built_in": return .speakers
        default: return .unknown
        }
    }

    /// Output data source codes (IOAudioTypes `kIOAudioOutputPortSubType*`).
    public enum DataSource {
        public static let headphones = fourCC("hdpn")
        public static let internalSpeaker = fourCC("ispk")
        public static let externalSpeaker = fourCC("espk")
    }

    static func fourCC(_ code: String) -> UInt32 {
        code.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }
}

/// Bounded restart schedule for a failing capture stream: up to
/// `maxAttempts` restarts per `window` seconds, with exponential delays.
public struct RestartPolicy: Sendable {
    public let delays: [TimeInterval]
    public let window: TimeInterval
    private var failures: [Date] = []

    public init(delays: [TimeInterval] = [0.5, 1, 2, 4], window: TimeInterval = 60) {
        precondition(!delays.isEmpty)
        self.delays = delays
        self.window = window
    }

    public var maxAttempts: Int { delays.count }

    /// Records a failure at `now` and returns the delay before the next
    /// restart, or nil when the stream has failed too often: give up.
    public mutating func recordFailure(at now: Date) -> TimeInterval? {
        failures = failures.filter { now.timeIntervalSince($0) < window }
        failures.append(now)
        guard failures.count <= delays.count else { return nil }
        return delays[failures.count - 1]
    }

    public mutating func reset() { failures.removeAll() }
}

/// CoreAudio posts bursts of identical property notifications (one device
/// change can fire devices + default input + default output several times).
/// Only a change in what the page can see is worth an event.
public struct DeviceChangeFilter: Sendable {
    private var last: String?

    public init() {}

    /// `signature` = a stable rendering of the device list + defaults.
    public mutating func shouldEmit(signature: String) -> Bool {
        defer { last = signature }
        return last != nil && last != signature
    }

    /// Seeds the baseline without emitting (call once at startup).
    public mutating func prime(signature: String) { last = signature }

    public static func signature(inputs: [String], outputs: [String], defaultInput: String?, defaultOutput: String?) -> String {
        "in:\(inputs.sorted().joined(separator: ","))|out:\(outputs.sorted().joined(separator: ","))|din:\(defaultInput ?? "-")|dout:\(defaultOutput ?? "-")"
    }
}
