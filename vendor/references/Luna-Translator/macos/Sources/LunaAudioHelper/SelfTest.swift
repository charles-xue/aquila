import AVFoundation
import Foundation
import LunaAudioCore

/// CLI self-test subcommands. Each prints exactly one JSON line to stdout.
enum SelfTest {
    static let toneHz = 1000.0
    /// Quiet enough not to startle anyone near the speakers; the ratio is level-independent.
    static let toneAmplitude = 0.2
    /// Ratio thresholds for "tone present" / "tone absent" (fraction of captured energy at 1 kHz).
    static let presentThreshold = 0.3
    static let absentThreshold = 0.05

    static func listDevices() -> [String: Any] {
        var out = AudioDevices.listJSON()
        out["ok"] = true
        out["screenRecordingPreflight"] = SystemCapture.preflightPermission()
        out["microphonePermission"] = MicCapture.permissionStatus()
        return out
    }

    // MARK: capture

    static func capture(source: CaptureSource, seconds: Double, out: String, device: String?, excludePids: [Int32],
                        echoCancellation: Bool = false) async -> [String: Any] {
        var result: [String: Any] = ["source": source.rawValue, "seconds": seconds, "out": out]
        let pcm: Data
        do {
            switch source {
            case .mic:
                guard await MicCapture.ensurePermission() else {
                    return error("microphone_permission", "microphone access is \(MicCapture.permissionStatus())")
                }
                if echoCancellation {
                    let collector = Collector()
                    let vpio = VoiceProcessingCapture()
                    let info = try vpio.start(deviceUID: device) { collector.append($0) }
                    try await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
                    vpio.stop()
                    pcm = collector.data
                    result["echoCancellation"] = true
                    result["inputDevice"] = info.deviceUID ?? NSNull()
                    result["inputDeviceName"] = info.deviceName ?? NSNull()
                    result["inputDeviceFallback"] = info.fellBack
                    result["aecOutputDevice"] = info.outputDeviceUID ?? NSNull()
                    result["agcDisabled"] = info.agcDisabled
                    result["ducking"] = info.ducking
                    break
                }
                let (data, info) = try await captureMic(seconds: seconds, device: device)
                pcm = data
                result["inputDevice"] = info.deviceUID ?? NSNull()
                result["inputDeviceName"] = info.deviceName ?? NSNull()
                result["inputDeviceFallback"] = info.fellBack
                result["hardwareSampleRate"] = info.hardwareSampleRate
                result["hardwareChannels"] = info.hardwareChannels
            case .system:
                let (data, info) = try await captureSystem(seconds: seconds, excludePids: excludePids)
                pcm = data
                result["excludedPids"] = info.excludedPids
                result["unlistedPids"] = info.unlistedPids
            case .dual:
                return error("bad_args", "capture supports --source mic|system")
            }
        } catch {
            let (code, message) = HelperSession.describe(error)
            return self.error(code, message)
        }
        // Run the bytes through the same re-chunker the socket path uses.
        var chunker = FrameChunker()
        let frames = chunker.append(pcm).count
        do {
            try WAV.pcm16Mono(sampleRate: UplinkFormat.sampleRate, pcm: pcm).write(to: URL(fileURLWithPath: out))
        } catch {
            return self.error("write_failed", error.localizedDescription)
        }
        let rms = DSP.rms(DSP.int16Samples(pcm))
        result["ok"] = true
        result["bytes"] = pcm.count
        result["capturedSeconds"] = round3(Double(pcm.count) / 2 / Double(UplinkFormat.sampleRate))
        result["frames"] = frames
        result["rms"] = round4(rms)
        result["dbfs"] = round1(DSP.dbfs(rms: rms))
        return result
    }

    // MARK: selftest-echo

    static func echo(seconds: Double) async -> [String: Any] {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("luna-helper-selftest-\(getpid())")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let wavURL = tmp.appendingPathComponent("tone-1khz.wav")
        let toneSeconds = seconds + 3
        do {
            let tone48k = DSP.sine(frequency: toneHz, sampleRate: 48000, seconds: toneSeconds, amplitude: toneAmplitude)
            try WAV.pcm16Mono(sampleRate: 48000, pcm: DSP.pcm16Data(tone48k)).write(to: wavURL)
        } catch {
            return self.error("write_failed", error.localizedDescription)
        }

        // Phase 1: the helper's own player, captured with excludesCurrentProcessAudio = true
        // (must be silent) and, as a control, = false (must contain the tone, proving the
        // player really is audible to SCK).
        let selfPhase: [String: Any]
        let selfControlPhase: [String: Any]
        do {
            selfPhase = try await selfPlayerPhase(seconds: seconds, excludeSelf: true)
            selfControlPhase = try await selfPlayerPhase(seconds: seconds, excludeSelf: false)
        } catch {
            let (code, message) = HelperSession.describe(error)
            if code == "screen_recording_permission" {
                return ["error": code, "detail": message, "screenRecordingPreflight": SystemCapture.preflightPermission()]
            }
            return self.error(code, message)
        }

        // Phases 2/3: a foreign process (afplay) plays the same tone.
        let notExcluded: [String: Any]
        let excluded: [String: Any]
        do {
            notExcluded = try await foreignPhase(wav: wavURL, seconds: seconds, exclude: false)
            excluded = try await foreignPhase(wav: wavURL, seconds: seconds, exclude: true)
        } catch {
            let (code, message) = HelperSession.describe(error)
            return code == "screen_recording_permission" ? ["error": code, "detail": message] : self.error(code, message)
        }

        let selfRatio = selfPhase["toneRatio"] as? Double ?? 0
        let selfControlRatio = selfControlPhase["toneRatio"] as? Double ?? 0
        let foreignRatio = notExcluded["toneRatio"] as? Double ?? 0
        let foreignExcludedRatio = excluded["toneRatio"] as? Double ?? 0
        let afplayListed = (excluded["unlistedPids"] as? [Int32] ?? []).isEmpty
        let verdict: String
        if foreignRatio < presentThreshold {
            verdict = "inconclusive_capture_missed_foreign_tone"
        } else if selfControlRatio < presentThreshold {
            verdict = "inconclusive_player_not_audible_to_sck"
        } else if selfRatio >= absentThreshold {
            verdict = "fail_self_audio_leaks_into_capture"
        } else if foreignExcludedRatio >= absentThreshold {
            verdict = afplayListed ? "fail_pid_exclusion_not_effective" : "partial_self_excluded_but_afplay_not_listed_by_sck"
        } else {
            verdict = "pass"
        }
        return [
            "ok": true,
            "selfToneRatio": selfRatio,
            "foreignNotExcludedRatio": foreignRatio,
            "foreignExcludedRatio": foreignExcludedRatio,
            "selfNotExcludedRatio": selfControlRatio,
            "verdict": verdict,
            "thresholds": ["present": presentThreshold, "absent": absentThreshold],
            "secondsPerPhase": seconds,
            "phases": ["self": selfPhase, "selfNotExcluded": selfControlPhase, "foreignNotExcluded": notExcluded, "foreignExcluded": excluded],
        ]
    }

    private static func selfPlayerPhase(seconds: Double, excludeSelf: Bool) async throws -> [String: Any] {
        let player = TTSPlayer(sampleRate: 24000)
        defer { player.shutdown() }
        let tone = DSP.sine(frequency: toneHz, sampleRate: 24000, seconds: seconds + 3, amplitude: toneAmplitude)
        // Feed it as 100 ms chunks, the way TTS arrives over the socket.
        let pcm = DSP.pcm16Data(tone)
        for start in stride(from: 0, to: pcm.count, by: 4800) {
            player.enqueue(pcm16: pcm.subdata(in: start ..< min(pcm.count, start + 4800)))
        }
        try await Task.sleep(nanoseconds: 300_000_000)
        let (captured, _) = try await captureSystem(seconds: seconds, excludePids: [], excludeCurrentProcess: excludeSelf)
        var phase = analyse(captured)
        phase["excludesCurrentProcessAudio"] = excludeSelf
        phase["playerQueuedMsAfterCapture"] = player.queuedMs
        return phase
    }

    private static func foreignPhase(wav: URL, seconds: Double, exclude: Bool) async throws -> [String: Any] {
        let afplay = Process()
        afplay.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
        afplay.arguments = [wav.path]
        try afplay.run()
        defer { if afplay.isRunning { afplay.terminate() } }
        let pid = afplay.processIdentifier
        // Give coreaudiod / SCK a moment to register the new client.
        try await Task.sleep(nanoseconds: 600_000_000)
        let (pcm, info) = try await captureSystem(seconds: seconds, excludePids: exclude ? [pid] : [])
        var phase = analyse(pcm)
        phase["afplayPid"] = Int(pid)
        if exclude {
            phase["excludedPids"] = info.excludedPids
            phase["unlistedPids"] = info.unlistedPids
        }
        return phase
    }

    // MARK: shared helpers

    static func captureMic(seconds: Double, device: String?) async throws -> (Data, MicCapture.StartInfo) {
        let collector = Collector()
        let mic = MicCapture()
        let info = try mic.start(deviceUID: device) { collector.append($0) }
        try await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
        mic.stop()
        return (collector.data, info)
    }

    static func captureSystem(seconds: Double, excludePids: [Int32], excludeCurrentProcess: Bool = true) async throws -> (Data, SystemCapture.StartInfo) {
        let collector = Collector()
        let capture = SystemCapture()
        let info = try await capture.start(excludePids: excludePids, excludeCurrentProcess: excludeCurrentProcess) { collector.append($0) }
        try await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
        await capture.stop()
        return (collector.data, info)
    }

    private static func analyse(_ pcm: Data) -> [String: Any] {
        let samples = DSP.int16Samples(pcm)
        let rms = DSP.rms(samples)
        return [
            "toneRatio": round4(DSP.toneRatio(samples, sampleRate: Double(UplinkFormat.sampleRate), frequency: toneHz)),
            "rms": round4(rms),
            "dbfs": round1(DSP.dbfs(rms: rms)),
            "capturedSeconds": round3(Double(samples.count) / Double(UplinkFormat.sampleRate)),
        ]
    }

    static func error(_ code: String, _ detail: String) -> [String: Any] {
        ["error": code, "detail": detail]
    }

    private static func round1(_ v: Double) -> Double { (v * 10).rounded() / 10 }
    private static func round3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
    private static func round4(_ v: Double) -> Double { (v * 10000).rounded() / 10000 }
}

/// Thread-safe byte sink for capture callbacks.
final class Collector: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()

    func append(_ data: Data) {
        lock.lock()
        buffer.append(data)
        lock.unlock()
    }

    var data: Data {
        lock.lock()
        defer { lock.unlock() }
        return buffer
    }
}
