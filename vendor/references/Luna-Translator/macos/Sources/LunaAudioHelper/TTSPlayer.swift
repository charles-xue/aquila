// Translated-TTS playback. Runs inside the helper process on purpose: SCK's
// excludesCurrentProcessAudio then strips it from the system-audio capture.
//
// AVAudioEngine + AVAudioPlayerNode: PCM16LE mono chunks at any sample rate are
// converted to Float32, resampled (one streaming AVAudioConverter per input
// rate) to a single fixed playback format, and scheduled back-to-back (gapless
// while the queue is fed). Because the node's format never changes, a new
// input rate never drops audio that is already queued; only clear() does. The
// main mixer then resamples to the output device. Output device is bound
// by UID on the engine's output AUHAL. Never touches engine.inputNode (that
// would open the mic and trigger a permission prompt).
//
// Routing (headphones first, see OutputRoutePolicy): with an explicit
// `setOutput` UID the player stays on that device; with none it follows the
// current system default (never pinned to the default seen at startup), but
// only from speakers to anything or from anything to headphones. If the device
// it plays on disappears, stops being alive, turns from headphones into
// speakers (jack pulled on a shared headphone/speaker device), or the default
// moves off it to non-headphones, the player drops its queue, pauses
// (incoming chunks are discarded) and reports `onOutputDeviceLost`; it never
// moves the audio to the built-in speakers by itself. The next
// `setOutputDevice` call resumes.

import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation
import LunaAudioCore

final class TTSPlayer: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let queue = DispatchQueue(label: "luna.player", qos: .userInitiated)
    /// Node -> mixer connection format; fixed for the player's lifetime.
    static let playbackRate = 48_000
    private let playbackFormat = TTSPlayer.floatFormat(TTSPlayer.playbackRate)
    /// Rate of incoming 0x03 chunks (set by `play`/`setPlaybackFormat`).
    private var inputRate: Int
    private var inputFormat: AVAudioFormat
    /// inputFormat -> playbackFormat; nil until needed or after a rate change.
    private var converter: AVAudioConverter?
    /// UID chosen with setOutputDevice; nil = follow the system default.
    private var outputUID: String?
    /// Device the output AUHAL is bound to (the default at engine start in
    /// follow mode) and whether it was headphones then.
    private var bound: OutputBinding?
    /// Non-nil while paused because this device disappeared.
    private var lostUID: String?
    private var droppedWhileLost = 0
    private var monitor: DeviceMonitor?
    /// Called on the player queue when the bound output device disappears.
    var onOutputDeviceLost: ((String) -> Void)?
    private var oddByte: UInt8?
    private var generation = 0
    private var scheduledFrames: Int64 = 0
    private var playedFrames: Int64 = 0
    private var volume: Float = 1
    private var configObserver: NSObjectProtocol?

    init(sampleRate: Int = 24_000) {
        inputRate = sampleRate
        inputFormat = Self.floatFormat(sampleRate)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: playbackFormat)
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            self?.queue.async { self?.restartAfterConfigurationChange() }
        }
        let monitor = DeviceMonitor(queue: queue, debounce: 0.1) { [weak self] in self?.reevaluateRouteLocked() }
        monitor.start()
        self.monitor = monitor
    }

    deinit {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        monitor?.stop()
    }

    /// UID of the device playback was paused for, nil while routing is healthy.
    var lostOutputDevice: String? { queue.sync { lostUID } }

    /// Input rate of the chunks that follow (not the node's playback rate).
    var sampleRate: Int { queue.sync { inputRate } }

    /// Milliseconds of audio scheduled but not yet played back.
    var queuedMs: Int {
        queue.sync { Int(Double(max(0, scheduledFrames - playedFrames)) * 1000 / playbackFormat.sampleRate) }
    }

    /// Sets the rate of the chunks that follow. Audio already queued keeps
    /// playing (the unprimed converter holds nothing back, so dropping it
    /// loses no samples).
    func setSampleRate(_ rate: Int) {
        queue.async { [self] in
            guard rate != inputRate else { return }
            converter = nil
            oddByte = nil // a half sample cannot span formats
            inputRate = rate
            inputFormat = Self.floatFormat(rate)
        }
    }

    func setVolume(_ value: Float) {
        queue.async { [self] in
            volume = max(0, min(1, value))
            node.volume = volume
        }
    }

    /// nil = follow the system default output. Returns the UID requested
    /// (nil = default). Also resumes a player paused by a lost device.
    @discardableResult
    func setOutputDevice(uid: String?) throws -> String? {
        try queue.sync { [self] in
            if let uid, AudioDevices.deviceID(forUID: uid) == nil {
                throw HelperError(code: "device_not_found", message: "output device \(uid) not found")
            }
            if lostUID != nil {
                Log.info("player: output re-selected (\(uid ?? "default")); resuming after \(droppedWhileLost) dropped chunks")
            }
            lostUID = nil
            droppedWhileLost = 0
            outputUID = uid
            let wasRunning = engine.isRunning
            if wasRunning {
                clearLocked()
                engine.stop()
            }
            try bindOutputDeviceLocked()
            if wasRunning { startEngineLocked() }
            return uid
        }
    }

    /// Appends PCM16LE mono bytes at the current sample rate. Odd trailing
    /// bytes are carried into the next chunk.
    func enqueue(pcm16 chunk: Data) {
        queue.async { [self] in
            guard lostUID == nil else {
                droppedWhileLost += 1
                return
            }
            var bytes = chunk
            if let carry = oddByte {
                bytes.insert(carry, at: bytes.startIndex)
                oddByte = nil
            }
            if bytes.count % 2 == 1 {
                oddByte = bytes.last
                bytes.removeLast()
            }
            let frames = bytes.count / 2
            guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(frames)),
                  let dst = buffer.floatChannelData?[0]
            else { return }
            buffer.frameLength = AVAudioFrameCount(frames)
            bytes.withUnsafeBytes { raw in
                for i in 0 ..< frames {
                    dst[i] = Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32768
                }
            }
            for output in convertLocked(buffer) { scheduleLocked(output) }
        }
    }

    /// Drops everything queued (e.g. user interrupted / segment replaced).
    func clear() {
        queue.async { [self] in clearLocked() }
    }

    /// Blocks until the queue has played out or `timeout` passes.
    func waitUntilDrained(timeout: TimeInterval) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, queuedMs > 0 { Thread.sleep(forTimeInterval: 0.05) }
    }

    func shutdown() {
        queue.sync { [self] in
            monitor?.stop()
            clearLocked()
            engine.stop()
        }
    }

    // MARK: - private (on `queue`)

    private func clearLocked() {
        generation += 1
        node.stop() // drops scheduled buffers
        scheduledFrames = 0
        playedFrames = 0
        oddByte = nil
        converter = nil // also drops the resampler's buffered input
    }

    /// Resamples one input-rate buffer to playbackFormat. The converter is
    /// streaming (kept across chunks) and unprimed, so chunk boundaries stay
    /// seamless and nothing is held back waiting for the next chunk.
    ///
    /// AVAudioConverter drops input beyond the `packetCount` its input block
    /// asks for, so the block hands out slices of at most that size.
    private func convertLocked(_ input: AVAudioPCMBuffer) -> [AVAudioPCMBuffer] {
        if inputRate == Self.playbackRate { return [input] }
        let converter: AVAudioConverter
        if let existing = self.converter {
            converter = existing
        } else {
            guard let created = AVAudioConverter(from: inputFormat, to: playbackFormat) else {
                Log.error("player: no converter \(inputRate) -> \(Self.playbackRate)")
                return []
            }
            created.primeMethod = .none
            self.converter = created
            converter = created
        }
        guard let source = input.floatChannelData?[0] else { return [] }
        let total = Int(input.frameLength)
        var offset = 0
        let capacity = AVAudioFrameCount((Double(total) * playbackFormat.sampleRate / inputFormat.sampleRate).rounded(.up)) + 64
        var outputs: [AVAudioPCMBuffer] = []
        while true {
            guard let output = AVAudioPCMBuffer(pcmFormat: playbackFormat, frameCapacity: capacity) else { break }
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { [inputFormat] packetCount, inputStatus in
                let take = min(Int(packetCount), total - offset)
                guard take > 0, let slice = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(take)),
                      let dst = slice.floatChannelData?[0]
                else {
                    inputStatus.pointee = .noDataNow
                    return nil
                }
                dst.update(from: source + offset, count: take)
                slice.frameLength = AVAudioFrameCount(take)
                offset += take
                inputStatus.pointee = .haveData
                return slice
            }
            if output.frameLength > 0 { outputs.append(output) }
            if status == .error {
                Log.error("player: resample failed: \(error.map { String(describing: $0) } ?? "unknown")")
                self.converter = nil
                break
            }
            if status != .haveData { break } // .haveData = output full, more pending
        }
        return outputs
    }

    private func scheduleLocked(_ buffer: AVAudioPCMBuffer) {
        if !engine.isRunning { startEngineLocked() }
        guard engine.isRunning, lostUID == nil else { return }
        let gen = generation
        let frames = Int64(buffer.frameLength)
        scheduledFrames += frames
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            self?.queue.async {
                guard let self, self.generation == gen else { return }
                self.playedFrames += frames
            }
        }
        if !node.isPlaying { node.play() }
    }

    private func startEngineLocked() {
        // Never (re)start on a fallback device: if the device we were playing
        // on is gone, pause instead.
        if case let .lost(uid) = routeDecisionLocked() {
            markLostLocked(uid)
            return
        }
        do {
            try bindOutputDeviceLocked()
            node.volume = volume
            engine.prepare()
            try engine.start()
        } catch {
            Log.error("player engine start failed: \(error)")
        }
    }

    /// Binds the explicit UID, or the *current* default output in follow
    /// mode (looked up now, so a later default change is followed by
    /// reevaluateRouteLocked rather than pinned). Records the device's kind
    /// and watches its liveness / data source / jack.
    private func bindOutputDeviceLocked() throws {
        var deviceID = outputUID.flatMap(AudioDevices.deviceID(forUID:)) ?? AudioDevices.defaultOutputID()
        guard deviceID != 0, let unit = engine.outputNode.audioUnit else { return }
        try check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                       &deviceID, UInt32(MemoryLayout<AudioDeviceID>.size)), "bind output device")
        if let uid = AudioDevices.uid(of: deviceID) {
            bound = OutputBinding(uid: uid, kind: AudioDevices.listeningKind(of: deviceID))
            monitor?.watch(device: deviceID)
        }
    }

    private func routeDecisionLocked() -> OutputRouteDecision {
        let outputs = AudioDevices.outputs()
        let defaultID = AudioDevices.defaultOutputID()
        var kinds: [String: OutputListeningKind] = [:]
        var notAlive: Set<String> = []
        for device in outputs where device.uid == bound?.uid || device.id == defaultID {
            kinds[device.uid] = AudioDevices.listeningKind(of: device.id)
            if !AudioDevices.isAlive(device.id) { notAlive.insert(device.uid) }
        }
        let observed = OutputRouteObservation(available: Set(outputs.map(\.uid)), currentDefault: AudioDevices.uid(of: defaultID),
                                              kinds: kinds, notAlive: notAlive)
        let decision = OutputRoutePolicy.evaluate(selected: outputUID, bound: bound, observed: observed)
        if decision == .keep, let current = bound {
            bound?.kind = OutputRoutePolicy.refreshedKind(recorded: current.kind, current: observed.kind(current.uid))
        }
        return decision
    }

    private func markLostLocked(_ uid: String) {
        guard lostUID == nil else { return }
        Log.warn("player: output device \(uid) lost (gone, dead, jack pulled or default moved to speakers); pausing TTS (no fallback)")
        clearLocked()
        engine.stop()
        lostUID = uid
        droppedWhileLost = 0
        onOutputDeviceLost?(uid)
    }

    /// Device list / default output / bound device's liveness, data source or
    /// jack changed (DeviceMonitor, on `queue`).
    private func reevaluateRouteLocked() {
        guard lostUID == nil else { return } // paused until setOutputDevice
        switch routeDecisionLocked() {
        case .keep:
            return
        case let .lost(uid):
            markLostLocked(uid)
        case let .rebind(uid):
            // Follow-default mode picked up a new default (or an explicit
            // device reappeared). Only matters while playing: an idle engine
            // binds the right device when it next starts.
            guard engine.isRunning else { return }
            Log.info("player: re-binding output to \(uid)")
            clearLocked()
            engine.stop()
            startEngineLocked()
        }
    }

    private func restartAfterConfigurationChange() {
        // Device unplugged / default output changed: the engine has stopped and
        // scheduled buffers are gone. Pause if our device is gone; otherwise
        // the next chunk restarts the engine on the right device.
        Log.warn("audio engine configuration changed")
        clearLocked()
        engine.stop()
        guard lostUID == nil else { return }
        if case let .lost(uid) = routeDecisionLocked() { markLostLocked(uid) }
    }

    private static func floatFormat(_ rate: Int) -> AVAudioFormat {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(rate), channels: 1, interleaved: false)!
    }
}
