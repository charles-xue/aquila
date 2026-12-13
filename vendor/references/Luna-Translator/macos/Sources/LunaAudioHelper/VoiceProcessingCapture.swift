// Echo-cancelled microphone capture ("system AEC") via Apple's Voice
// Processing I/O unit (kAudioUnitSubType_VoiceProcessingIO), the alternate
// capture path behind `start` with `echoCancellation: true`. MicCapture
// (plain AUHAL, raw signal) stays the default.
//
// What VPIO cancels: only audio rendered through ITS OWN output bus is used as
// the echo reference. Audio another process (or another AVAudioEngine in this
// process, e.g. TTSPlayer) plays through the same speaker is NOT cancelled; it
// is treated as near-end sound (measured with `LunaAudioHelper selftest-aec`).
// So while this capture runs, HelperSession routes translated speech (0x03
// chunks) into `enqueuePlayback` instead of TTSPlayer: VPIO plays it on the
// output device and subtracts it from the microphone.
//
// Devices: VPIO opens an input and an output device together. The requested
// microphone is bound to the input element (1) and the system default output to
// the output element (0); if the unit refuses the requested microphone it runs
// on the default input and StartInfo.fellBack says so. AGC is turned off
// (levels stay comparable to the raw path) and, on macOS 14+, other-audio
// ducking is set to its minimum (VPIO ducks every other app's audio while it
// runs; the default level is strong).

import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation
import LunaAudioCore
import os

final class VoiceProcessingCapture: @unchecked Sendable {
    typealias Handler = (Data) -> Void

    struct StartInfo {
        let deviceUID: String?
        let deviceName: String?
        /// true when the requested microphone could not be used and VPIO runs on the default input.
        let fellBack: Bool
        let outputDeviceUID: String?
        let hardwareSampleRate: Double
        /// false when the unit refused to turn its AGC off (the level is then VPIO-managed).
        let agcDisabled: Bool
        /// "min" when other-audio ducking was minimised (macOS 14+), "default" otherwise.
        let ducking: String
    }

    /// Rate of the reference (playback) ring and of the output bus client format.
    static let playbackRate = 48_000

    private var unit: AudioUnit?
    private var handler: Handler?
    private var running = false
    private let processingQueue = DispatchQueue(label: "luna.vpio.processing", qos: .userInitiated)
    /// Mic samples as VPIO hands them over. VPIO refuses to initialize (-10875)
    /// unless the mic and speaker client formats share one sample rate, so both
    /// run at 48 kHz and AVAudioConverter makes the 16 kHz uplink.
    private let captureFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: Double(VoiceProcessingCapture.playbackRate), channels: 1, interleaved: false
    )!
    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: Double(UplinkFormat.sampleRate), channels: 1, interleaved: true
    )!
    private var converter: AVAudioConverter?
    let playback = PlaybackRing(sampleRate: VoiceProcessingCapture.playbackRate, seconds: 120)

    var isRunning: Bool { running }

    func start(deviceUID requestedUID: String?, handler: @escaping Handler) throws -> StartInfo {
        stop()
        var desc = AudioComponentDescription(
            componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_VoiceProcessingIO,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &desc) else {
            throw HelperError(code: "aec_unavailable", message: "VoiceProcessingIO component not found")
        }
        var instance: AudioUnit?
        try aecCheck(AudioComponentInstanceNew(component, &instance), "AudioComponentInstanceNew(VPIO)")
        guard let unit = instance else { throw HelperError(code: "aec_unavailable", message: "VPIO instance nil") }
        self.unit = unit

        do {
            let u32Size = UInt32(MemoryLayout<UInt32>.size)
            var enable: UInt32 = 1
            try aecCheck(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &enable, u32Size), "enable input")
            try aecCheck(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &enable, u32Size), "enable output")

            // Devices: requested (or default) mic on element 1, default output on element 0.
            var fellBack = false
            var inputID = AudioDevices.defaultInputID()
            if let requestedUID {
                if let id = AudioDevices.deviceID(forUID: requestedUID) {
                    inputID = id
                } else {
                    Log.warn("aec: input device \(requestedUID) not found, using default")
                    fellBack = true
                }
            }
            guard inputID != 0 else { throw HelperError(code: "no_input_device", message: "no input device available") }
            let idSize = UInt32(MemoryLayout<AudioDeviceID>.size)
            if AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 1, &inputID, idSize) != noErr {
                Log.warn("aec: VPIO refused input device \(AudioDevices.uid(of: inputID) ?? "?"); running on the default input")
                fellBack = fellBack || inputID != AudioDevices.defaultInputID()
                inputID = AudioDevices.defaultInputID()
            }
            var outputID = AudioDevices.defaultOutputID()
            if outputID != 0, AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &outputID, idSize) != noErr {
                Log.warn("aec: VPIO refused output device; using its own default")
            }

            // Client formats: mono Float32 at 48 kHz on both elements (the rates must match).
            var micClient = captureFormat.streamDescription.pointee
            let asbdSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            try aecCheck(AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &micClient, asbdSize), "set mic client format")
            var speakerClient = playback.format.streamDescription.pointee
            try aecCheck(AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &speakerClient, asbdSize), "set speaker client format")

            var inputCallback = AURenderCallbackStruct(inputProc: vpioInputCallback, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
            try aecCheck(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 1,
                                              &inputCallback, UInt32(MemoryLayout<AURenderCallbackStruct>.size)), "set input callback")
            var renderCallback = AURenderCallbackStruct(inputProc: vpioRenderCallback, inputProcRefCon: Unmanaged.passUnretained(playback).toOpaque())
            try aecCheck(AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0,
                                              &renderCallback, UInt32(MemoryLayout<AURenderCallbackStruct>.size)), "set render callback")
            var maxFrames: UInt32 = 4096
            AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames, u32Size)

            // Processing on, AGC off (keep the raw path's level), ducking of other apps minimal.
            var zero: UInt32 = 0
            AudioUnitSetProperty(unit, kAUVoiceIOProperty_BypassVoiceProcessing, kAudioUnitScope_Global, 0, &zero, u32Size)
            let agcDisabled = AudioUnitSetProperty(unit, kAUVoiceIOProperty_VoiceProcessingEnableAGC, kAudioUnitScope_Global, 0, &zero, u32Size) == noErr
            var ducking = "default"
            if #available(macOS 14.0, *) {
                var config = AUVoiceIOOtherAudioDuckingConfiguration(mEnableAdvancedDucking: false, mDuckingLevel: .min)
                if AudioUnitSetProperty(unit, kAUVoiceIOProperty_OtherAudioDuckingConfiguration, kAudioUnitScope_Global, 0,
                                        &config, UInt32(MemoryLayout<AUVoiceIOOtherAudioDuckingConfiguration>.size)) == noErr {
                    ducking = "min"
                }
            }

            guard let converter = AVAudioConverter(from: captureFormat, to: targetFormat) else {
                throw HelperError(code: "aec_failed", message: "no converter for the VPIO capture format")
            }
            converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
            self.converter = converter
            self.handler = handler

            try aecCheck(AudioUnitInitialize(unit), "AudioUnitInitialize(VPIO)")
            running = true
            var status = AudioOutputUnitStart(unit)
            if status == kAudioUnitErr_CannotDoInCurrentContext {
                AudioOutputUnitStop(unit)
                status = AudioOutputUnitStart(unit)
            }
            try aecCheck(status, "AudioOutputUnitStart(VPIO)")

            var hwFormat = AudioStreamBasicDescription()
            var size = asbdSize
            AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &hwFormat, &size)
            let boundInput = currentDevice(unit, element: 1) ?? inputID
            let boundOutput = currentDevice(unit, element: 0) ?? outputID
            Log.info("aec capture started on \(AudioDevices.uid(of: boundInput) ?? "?") -> \(AudioDevices.uid(of: boundOutput) ?? "?") @ \(hwFormat.mSampleRate) Hz agcOff=\(agcDisabled) ducking=\(ducking)")
            let info = AudioDevices.all().first { $0.id == boundInput }
            return StartInfo(deviceUID: info?.uid, deviceName: info?.name,
                             fellBack: fellBack || (requestedUID != nil && info?.uid != requestedUID),
                             outputDeviceUID: AudioDevices.uid(of: boundOutput), hardwareSampleRate: hwFormat.mSampleRate,
                             agcDisabled: agcDisabled, ducking: ducking)
        } catch {
            stop()
            throw error
        }
    }

    /// Stops the unit and drains queued conversions (like MicCapture.stop).
    /// Reference audio still queued stays in `playback` for the caller to hand on.
    func stop() {
        running = false
        if let unit {
            AudioOutputUnitStop(unit)
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
        }
        unit = nil
        processingQueue.sync {}
        handler = nil
        converter = nil
    }

    private func currentDevice(_ unit: AudioUnit, element: AudioUnitElement) -> AudioDeviceID? {
        var id: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, element, &id, &size) == noErr,
              id != 0 else { return nil }
        return id
    }

    // MARK: - render path

    fileprivate func render(flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
                            timeStamp: UnsafePointer<AudioTimeStamp>, bus: UInt32, frames: UInt32) -> OSStatus {
        guard running, let unit, let buffer = AVAudioPCMBuffer(pcmFormat: captureFormat, frameCapacity: frames) else { return noErr }
        buffer.frameLength = frames
        let status = AudioUnitRender(unit, flags, timeStamp, bus, frames, buffer.mutableAudioBufferList)
        guard status == noErr else { return status }
        processingQueue.async { [weak self] in self?.convertAndDeliver(buffer) }
        return noErr
    }

    private func convertAndDeliver(_ input: AVAudioPCMBuffer) {
        let capacity = AVAudioFrameCount(Double(input.frameLength) * targetFormat.sampleRate / input.format.sampleRate) + 16
        guard let converter, let handler, let out = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }
        var provided = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, outStatus in
            if provided {
                outStatus.pointee = .noDataNow
                return nil
            }
            provided = true
            outStatus.pointee = .haveData
            return input
        }
        guard status != .error, out.frameLength > 0, let channel = out.int16ChannelData?[0] else {
            if let error { Log.error("aec convert failed: \(error.localizedDescription)") }
            return
        }
        handler(Data(bytes: channel, count: Int(out.frameLength) * 2))
    }
}

private func aecCheck(_ status: OSStatus, _ what: String) throws {
    guard status == noErr else { throw HelperError(code: "aec_failed", message: "\(what) failed (\(status))") }
}

private let vpioInputCallback: AURenderCallback = { refCon, flags, timeStamp, bus, frames, _ in
    let capture = Unmanaged<VoiceProcessingCapture>.fromOpaque(refCon).takeUnretainedValue()
    return capture.render(flags: flags, timeStamp: timeStamp, bus: bus, frames: frames)
}

private let vpioRenderCallback: AURenderCallback = { refCon, _, _, _, frames, ioData in
    guard let ioData else { return noErr }
    let ring = Unmanaged<PlaybackRing>.fromOpaque(refCon).takeUnretainedValue()
    for buffer in UnsafeMutableAudioBufferListPointer(ioData) {
        guard let data = buffer.mData else { continue }
        ring.read(into: data.assumingMemoryBound(to: Float.self), count: Int(frames))
    }
    return noErr
}

/// Mono Float32 FIFO feeding the VPIO speaker element (the echo reference).
/// PCM16 chunks at any rate are resampled to `sampleRate` on the caller's
/// thread; the render thread only copies under an unfair lock.
final class PlaybackRing: @unchecked Sendable {
    let format: AVAudioFormat
    private var storage: [Float]
    private var readIndex = 0
    private var count = 0
    private var lock = os_unfair_lock()
    private var volume: Float = 1
    // Producer side (enqueue / setInputRate / clear are called from one thread at a time).
    private let producer = NSLock()
    private var inputRate: Int
    private var inputFormat: AVAudioFormat
    private var converter: AVAudioConverter?
    private var oddByte: UInt8?

    init(sampleRate: Int, seconds: Int, inputRate: Int = 24_000) {
        format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate), channels: 1, interleaved: false)!
        storage = [Float](repeating: 0, count: sampleRate * seconds)
        self.inputRate = inputRate
        inputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(inputRate), channels: 1, interleaved: false)!
    }

    var queuedMs: Int {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return count * 1000 / Int(format.sampleRate)
    }

    func setVolume(_ value: Float) {
        os_unfair_lock_lock(&lock)
        volume = max(0, min(1, value))
        os_unfair_lock_unlock(&lock)
    }

    func setInputRate(_ rate: Int) {
        producer.lock()
        defer { producer.unlock() }
        guard rate != inputRate else { return }
        inputRate = rate
        inputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(rate), channels: 1, interleaved: false)!
        converter = nil
        oddByte = nil
    }

    func clear() {
        producer.lock()
        converter = nil
        oddByte = nil
        producer.unlock()
        os_unfair_lock_lock(&lock)
        readIndex = 0
        count = 0
        os_unfair_lock_unlock(&lock)
    }

    /// Removes and returns everything still queued (at `format`'s rate).
    func drain() -> [Float] {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        var out = [Float](repeating: 0, count: count)
        for i in 0 ..< count { out[i] = storage[(readIndex + i) % storage.count] }
        readIndex = 0
        count = 0
        return out
    }

    /// PCM16LE mono at the current input rate.
    func enqueue(pcm16 chunk: Data) {
        producer.lock()
        defer { producer.unlock() }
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
        guard frames > 0 else { return }
        var samples = [Float](repeating: 0, count: frames)
        bytes.withUnsafeBytes { raw in
            for i in 0 ..< frames {
                samples[i] = Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32768
            }
        }
        append(resampleLocked(samples))
    }

    /// Float samples already at `format`'s rate.
    func append(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        let capacity = storage.count
        var dropped = 0
        for sample in samples {
            if count == capacity { // overflow: drop the oldest
                readIndex = (readIndex + 1) % capacity
                count -= 1
                dropped += 1
            }
            storage[(readIndex + count) % capacity] = sample
            count += 1
        }
        if dropped > 0 { Log.warn("aec playback ring overflow: dropped \(dropped) samples") }
    }

    /// Render thread: fills `count` samples, zero-padding when the queue runs dry.
    func read(into out: UnsafeMutablePointer<Float>, count wanted: Int) {
        os_unfair_lock_lock(&lock)
        let available = min(wanted, count)
        let gain = volume
        let capacity = storage.count
        for i in 0 ..< available { out[i] = storage[(readIndex + i) % capacity] * gain }
        readIndex = (readIndex + available) % capacity
        count -= available
        os_unfair_lock_unlock(&lock)
        if available < wanted { (out + available).update(repeating: 0, count: wanted - available) }
    }

    private func resampleLocked(_ samples: [Float]) -> [Float] {
        if inputRate == Int(format.sampleRate) { return samples }
        if converter == nil {
            converter = AVAudioConverter(from: inputFormat, to: format)
            converter?.primeMethod = .none
        }
        guard let converter, let input = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(samples.count)),
              let src = input.floatChannelData?[0]
        else { return [] }
        input.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src.update(from: $0.baseAddress!, count: samples.count) }
        let total = samples.count
        var offset = 0
        let capacity = AVAudioFrameCount((Double(total) * format.sampleRate / inputFormat.sampleRate).rounded(.up)) + 64
        var result: [Float] = []
        let inputFormat = self.inputFormat
        while true {
            guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { break }
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { packetCount, inputStatus in
                let take = min(Int(packetCount), total - offset)
                guard take > 0, let slice = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(take)),
                      let dst = slice.floatChannelData?[0]
                else {
                    inputStatus.pointee = .noDataNow
                    return nil
                }
                dst.update(from: src + offset, count: take)
                slice.frameLength = AVAudioFrameCount(take)
                offset += take
                inputStatus.pointee = .haveData
                return slice
            }
            if output.frameLength > 0, let data = output.floatChannelData?[0] {
                result.append(contentsOf: UnsafeBufferPointer(start: data, count: Int(output.frameLength)))
            }
            if status == .error {
                Log.error("aec playback resample failed: \(error.map { String(describing: $0) } ?? "unknown")")
                self.converter = nil
                break
            }
            if status != .haveData { break }
        }
        return result
    }
}
