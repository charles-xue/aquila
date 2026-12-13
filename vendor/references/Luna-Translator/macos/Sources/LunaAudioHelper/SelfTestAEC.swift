import Accelerate
import AVFoundation
import Foundation
import LunaAudioCore

/// `LunaAudioHelper selftest-aec`: plays a short speech clip through the
/// default output and records the default microphone with the raw path
/// (MicCapture) and with system AEC (VoiceProcessingCapture), for three
/// playback routes:
///   - foreign:   another process (afplay) plays the clip
///   - player:    this process's TTSPlayer (its own AVAudioEngine) plays it
///   - reference: the clip goes through the VPIO unit's own output bus
///                (PlaybackRing), the route HelperSession uses while AEC is on
/// During every AEC phase a raw MicCapture runs on the same microphone at the
/// same time, so "reductionDb" compares what the mic heard with what VPIO
/// delivered in the very same moment (other-audio ducking included).
/// Needs a speaker as the default output (headphones make it meaningless).
enum SelfTestAEC {
    static let text = """
    Testing echo cancellation for the Luna desktop app. The quick brown fox jumps over the lazy dog, \
    and the translated speech should not come back through the microphone. One, two, three, four, five.
    """

    static func run(volume: Float, skipForeign: Bool, trials: Int) async -> [String: Any] {
        guard await MicCapture.ensurePermission() else {
            return SelfTest.error("microphone_permission", "microphone access is \(MicCapture.permissionStatus())")
        }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("luna-helper-aec-\(getpid())")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let aiff = tmp.appendingPathComponent("speech.aiff")
        let wav24 = tmp.appendingPathComponent("speech24.wav")
        let wav16 = tmp.appendingPathComponent("speech16.wav")
        do {
            try runTool("/usr/bin/say", ["-r", "170", "-o", aiff.path, text])
            try runTool("/usr/bin/afconvert", ["-f", "WAVE", "-d", "LEI16@24000", "-c", "1", aiff.path, wav24.path])
            try runTool("/usr/bin/afconvert", ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", aiff.path, wav16.path])
        } catch {
            return SelfTest.error("prepare_failed", "\(error)")
        }
        guard let clip24 = wavPCM(wav24).map(normalized), let clip16 = wavPCM(wav16).map(normalized) else {
            return SelfTest.error("prepare_failed", "could not read the converted speech clip")
        }
        // The clip twice (~6 s): long enough for the AEC to converge and for the correlation window.
        let pcm24 = clip24 + clip24
        let reference = DSP.int16Samples(clip16 + clip16)
        let foreignWav = tmp.appendingPathComponent("foreign24.wav")
        do {
            try WAV.pcm16Mono(sampleRate: 24000, pcm: pcm24).write(to: foreignWav)
        } catch {
            return SelfTest.error("write_failed", error.localizedDescription)
        }
        let clipSeconds = Double(pcm24.count) / 2 / 24000
        let seconds = clipSeconds + 0.6
        let outputUID = AudioDevices.uid(of: AudioDevices.defaultOutputID())
        let outputKind = AudioDevices.listeningKind(of: AudioDevices.defaultOutputID())
        var result: [String: Any] = [
            "defaultInput": AudioDevices.uid(of: AudioDevices.defaultInputID()) ?? NSNull(),
            "defaultOutput": outputUID ?? NSNull(),
            "defaultOutputKind": "\(outputKind)",
            "volume": volume, "clipSeconds": round2(clipSeconds), "trials": trials,
        ]
        var routes = ["player", "reference"]
        if !skipForeign { routes.insert("foreign", at: 0) }
        var perTrial: [[String: Any]] = []
        var collected: [String: [String: [Double]]] = [:]
        func collect(_ route: String, _ key: String, _ value: Double?) {
            guard let value, value.isFinite else { return }
            collected[route, default: [:]][key, default: []].append(value)
        }
        let player = TTSPlayer(sampleRate: 24000)
        defer { player.shutdown() }
        player.setVolume(volume)
        do {
            for _ in 0 ..< trials {
                var phases: [String: [String: Any]] = [:]
                // Nothing playing: noise floor, and the correlation an unrelated signal reaches (estimator floor).
                phases["silence.raw"] = analyse(try await rawCapture(seconds: seconds, during: nil), reference: reference)
                phases["silence.aec"] = try await aecCapture(seconds: seconds, reference: reference, during: nil)
                for route in routes {
                    switch route {
                    case "foreign":
                        let play: () throws -> Void = { try playForeign(foreignWav, volume: volume) }
                        phases["foreign.raw"] = analyse(try await rawCapture(seconds: seconds, during: play), reference: reference)
                        phases["foreign.aec"] = try await aecCapture(seconds: seconds, reference: reference, during: play)
                    case "player":
                        let play: () throws -> Void = { enqueueChunks(pcm24) { player.enqueue(pcm16: $0) } }
                        phases["player.raw"] = analyse(try await rawCapture(seconds: seconds, during: play), reference: reference)
                        phases["player.aec"] = try await aecCapture(seconds: seconds, reference: reference, during: play)
                    default:
                        // AEC off for this route is the player.raw phase (same level, same speaker).
                        phases["reference.aec"] = try await aecCapture(seconds: seconds, reference: reference, during: nil, viaRing: pcm24, volume: volume)
                    }
                }
                func value(_ key: String, _ field: String) -> Double? { phases[key]?[field] as? Double }
                for route in routes {
                    let raw = value("\(route).aec", "rawConcurrentDbfs")
                    let aec = value("\(route).aec", "dbfs")
                    if let raw, let aec { collect(route, "reductionDb", raw - aec) }
                    collect(route, "aecDbfs", aec)
                    collect(route, "rawConcurrentDbfs", raw)
                    collect(route, "rawPhaseDbfs", value("\(route == "reference" ? "player" : route).raw", "dbfs"))
                    let rawCorr = value("\(route).aec", "rawConcurrentCorrelation")
                    let aecCorr = value("\(route).aec", "referenceCorrelation")
                    collect(route, "rawCorrelation", rawCorr)
                    collect(route, "aecCorrelation", aecCorr)
                    // Correlated (echo) part of each signal: level + 20·log10(peak correlation with the clip).
                    if let raw, let aec, let rawCorr, let aecCorr, rawCorr > 0, aecCorr > 0 {
                        collect(route, "echoReductionDb", (raw + 20 * log10(rawCorr)) - (aec + 20 * log10(aecCorr)))
                    }
                }
                collect("silence", "rawDbfs", value("silence.raw", "dbfs"))
                collect("silence", "aecDbfs", value("silence.aec", "dbfs"))
                collect("silence", "rawCorrelationFloor", value("silence.raw", "referenceCorrelation"))
                collect("silence", "aecCorrelationFloor", value("silence.aec", "referenceCorrelation"))
                perTrial.append(phases)
            }
        } catch {
            let (code, message) = HelperSession.describe(error)
            return SelfTest.error(code, message)
        }
        var summary: [String: Any] = [:]
        for (route, metrics) in collected {
            var entry: [String: Any] = [:]
            for (key, values) in metrics {
                entry[key] = round1(median(values) * (key.contains("Correlation") ? 1000 : 1)) / (key.contains("Correlation") ? 1000 : 1)
                entry[key + "All"] = values.map { key.contains("Correlation") ? round3($0) : round1($0) }
            }
            summary[route] = entry
        }
        result["summary"] = summary
        result["trialsDetail"] = perTrial
        result["ok"] = outputKind == .speakers
        if outputKind != .speakers { result["warning"] = "default output is not a speaker; the measurement is not meaningful" }
        return result
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return .nan }
        return sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
    }

    // MARK: - phases

    private static func rawCapture(seconds: Double, during: (() throws -> Void)?) async throws -> Data {
        let collector = Collector()
        let mic = MicCapture()
        _ = try mic.start(deviceUID: nil) { collector.append($0) }
        defer { mic.stop() }
        try await Task.sleep(nanoseconds: 200_000_000)
        try during?()
        try await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
        mic.stop()
        try await Task.sleep(nanoseconds: 400_000_000) // let the room / afplay go quiet
        return collector.data
    }

    private static func aecCapture(seconds: Double, reference: [Int16]?, during: (() throws -> Void)?,
                                   viaRing: Data? = nil, volume: Float = 1) async throws -> [String: Any] {
        let aecData = Collector()
        let rawData = Collector()
        let vpio = VoiceProcessingCapture()
        let info = try vpio.start(deviceUID: nil) { aecData.append($0) }
        defer { vpio.stop() }
        let mic = MicCapture()
        _ = try mic.start(deviceUID: nil) { rawData.append($0) }
        defer { mic.stop() }
        try await Task.sleep(nanoseconds: 700_000_000) // VPIO warm-up
        let aecSkip = aecData.data.count
        let rawSkip = rawData.data.count
        if let viaRing {
            vpio.playback.setVolume(volume)
            vpio.playback.setInputRate(24000)
            enqueueChunks(viaRing) { vpio.playback.enqueue(pcm16: $0) }
        }
        try during?()
        try await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
        vpio.stop()
        mic.stop()
        try await Task.sleep(nanoseconds: 400_000_000)
        var phase = analyse(aecData.data.subdata(in: aecSkip ..< aecData.data.count), reference: reference)
        let raw = analyse(rawData.data.subdata(in: rawSkip ..< rawData.data.count), reference: reference)
        phase["rawConcurrentDbfs"] = raw["dbfs"]
        if let corr = raw["referenceCorrelation"] { phase["rawConcurrentCorrelation"] = corr }
        phase["agcDisabled"] = info.agcDisabled
        phase["ducking"] = info.ducking
        phase["inputDevice"] = info.deviceUID ?? NSNull()
        phase["outputDevice"] = info.outputDeviceUID ?? NSNull()
        phase["hardwareSampleRate"] = info.hardwareSampleRate
        return phase
    }

    // MARK: - helpers

    private static func enqueueChunks(_ pcm: Data, _ sink: (Data) -> Void) {
        for start in stride(from: 0, to: pcm.count, by: 4800) {
            sink(pcm.subdata(in: start ..< min(pcm.count, start + 4800)))
        }
    }

    private static func playForeign(_ wav: URL, volume: Float) throws {
        let afplay = Process()
        afplay.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
        afplay.arguments = ["-v", String(volume), wav.path]
        try afplay.run() // finishes on its own (the clip is shorter than the capture)
    }

    private static func runTool(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw HelperError(code: "prepare_failed", message: "\(path) exited \(process.terminationStatus)")
        }
    }

    /// Peak-normalises a PCM16 clip to 0.9 of full scale (`volume` then sets the level).
    private static func normalized(_ pcm: Data) -> Data {
        let samples = DSP.int16Samples(pcm)
        let peak = samples.map { abs(Int($0)) }.max() ?? 0
        guard peak > 0 else { return pcm }
        let gain = 0.9 * 32767 / Double(peak)
        return DSP.pcm16Data(samples.map { Int16(max(-32768, min(32767, (Double($0) * gain).rounded()))) })
    }

    /// PCM16 payload of a canonical WAV (finds the `data` chunk).
    private static func wavPCM(_ url: URL) -> Data? {
        guard let data = try? Data(contentsOf: url), data.count > 12 else { return nil }
        var offset = 12
        while offset + 8 <= data.count {
            let id = String(decoding: data[offset ..< offset + 4], as: UTF8.self)
            let size = Int(data[offset + 4]) | Int(data[offset + 5]) << 8 | Int(data[offset + 6]) << 16 | Int(data[offset + 7]) << 24
            if id == "data" { return data.subdata(in: offset + 8 ..< min(data.count, offset + 8 + size)) }
            offset += 8 + size + (size & 1)
        }
        return nil
    }

    private static func analyse(_ pcm: Data, reference: [Int16]?) -> [String: Any] {
        let samples = DSP.int16Samples(pcm)
        let rms = DSP.rms(samples)
        var out: [String: Any] = [
            "rms": round4(rms), "dbfs": round1(DSP.dbfs(rms: rms)),
            "capturedSeconds": round2(Double(samples.count) / Double(UplinkFormat.sampleRate)),
        ]
        if let reference { out["referenceCorrelation"] = round3(maxCorrelation(samples, reference)) }
        return out
    }

    /// Peak normalised cross-correlation of the captured signal with the
    /// reference clip, over capture offsets 0…0.75 s (echo path + start latency).
    /// ~0 = no trace of the clip, larger = more of the clip (filtered by the room) left.
    static func maxCorrelation(_ captured: [Int16], _ reference: [Int16]) -> Double {
        let lags = 16000 * 3 / 4
        let filterLength = min(reference.count, captured.count - lags + 1, 16000 * 4)
        guard filterLength > 8000 else { return 0 }
        let a = captured.prefix(filterLength + lags - 1).map { Float($0) / 32768 }
        let f = reference.prefix(filterLength).map { Float($0) / 32768 }
        var result = [Float](repeating: 0, count: lags)
        vDSP_conv(a, 1, f, 1, &result, 1, vDSP_Length(lags), vDSP_Length(filterLength))
        var refEnergy: Float = 0
        vDSP_svesq(f, 1, &refEnergy, vDSP_Length(filterLength))
        // Sliding energy of the captured window for each lag.
        var squares = [Float](repeating: 0, count: a.count)
        vDSP_vsq(a, 1, &squares, 1, vDSP_Length(a.count))
        var window: Float = squares.prefix(filterLength).reduce(0, +)
        var best: Double = 0
        for lag in 0 ..< lags {
            if lag > 0 { window += squares[lag + filterLength - 1] - squares[lag - 1] }
            let denom = (Double(max(window, 1e-12)) * Double(max(refEnergy, 1e-12))).squareRoot()
            best = max(best, abs(Double(result[lag])) / denom)
        }
        return best
    }

    private static func round1(_ v: Double) -> Double { (v * 10).rounded() / 10 }
    private static func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
    private static func round3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
    private static func round4(_ v: Double) -> Double { (v * 10000).rounded() / 10000 }
}
