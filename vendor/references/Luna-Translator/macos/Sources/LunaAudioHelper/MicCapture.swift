// Microphone capture via a HAL AudioUnit (input-only), derived from SaySo
// AudioUnitRecorder.swift: same AUHAL setup and AVAudioConverter path to
// PCM16 16 kHz mono, without Opus/Ogg/EventBus/Config. Using AUHAL instead of
// AVAudioEngine.inputNode avoids the engine's aggregate-device side effects
// and lets us bind an explicit device by UID.

import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation
import LunaAudioCore

final class MicCapture: @unchecked Sendable {
    typealias Handler = (Data) -> Void

    struct StartInfo {
        let deviceUID: String?
        let deviceName: String?
        /// true when a requested UID was not found and the default device was used.
        let fellBack: Bool
        let hardwareSampleRate: Double
        let hardwareChannels: Int
    }

    private var unit: AudioUnit?
    private var inputFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var handler: Handler?
    private var running = false
    private let processingQueue = DispatchQueue(label: "luna.mic.processing", qos: .userInitiated)
    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: Double(UplinkFormat.sampleRate), channels: 1, interleaved: true
    )!

    static func permissionStatus() -> String {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return "granted"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "undetermined"
        @unknown default: return "unknown"
        }
    }

    /// Asks TCC if undetermined. The prompt is attributed to the responsible
    /// process (the Electron app when it spawns us, the terminal for CLI runs).
    static func ensurePermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    func start(deviceUID requestedUID: String?, handler: @escaping Handler) throws -> StartInfo {
        stop()
        var fellBack = false
        var deviceID = AudioDevices.defaultInputID()
        if let requestedUID {
            if let id = AudioDevices.deviceID(forUID: requestedUID) {
                deviceID = id
            } else {
                Log.warn("input device \(requestedUID) not found, falling back to default")
                fellBack = true
            }
        }
        guard deviceID != 0 else { throw HelperError(code: "no_input_device", message: "no input device available") }

        var desc = AudioComponentDescription(
            componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &desc) else {
            throw HelperError(code: "coreaudio", message: "AUHAL component not found")
        }
        var instance: AudioUnit?
        try check(AudioComponentInstanceNew(component, &instance), "AudioComponentInstanceNew")
        guard let unit = instance else { throw HelperError(code: "coreaudio", message: "AUHAL instance nil") }
        self.unit = unit

        do {
            let u32Size = UInt32(MemoryLayout<UInt32>.size)
            var enable: UInt32 = 1
            var disable: UInt32 = 0
            try check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &enable, u32Size), "enable input")
            try check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &disable, u32Size), "disable output")
            try check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                           &deviceID, UInt32(MemoryLayout<AudioDeviceID>.size)), "set input device")

            var hwFormat = AudioStreamBasicDescription()
            var asbdSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            try check(AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &hwFormat, &asbdSize), "get input format")
            // Ask AUHAL to hand us the device's own format; conversion happens in AVAudioConverter.
            var clientFormat = hwFormat
            try check(AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &clientFormat, asbdSize), "set client format")

            var callback = AURenderCallbackStruct(inputProc: micInputCallback, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
            try check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0,
                                           &callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size)), "set input callback")
            var maxFrames: UInt32 = 4096
            try check(AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames, u32Size), "set max frames")

            guard let avFormat = AVAudioFormat(streamDescription: &clientFormat),
                  let converter = AVAudioConverter(from: avFormat, to: targetFormat)
            else { throw HelperError(code: "coreaudio", message: "unsupported input format \(hwFormat.mSampleRate) Hz") }
            converter.downmix = true
            converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
            inputFormat = avFormat
            self.converter = converter
            self.handler = handler

            try check(AudioUnitInitialize(unit), "AudioUnitInitialize")
            running = true
            var status = AudioOutputUnitStart(unit)
            if status == kAudioUnitErr_CannotDoInCurrentContext { // SaySo: -10867, retry once
                AudioOutputUnitStop(unit)
                status = AudioOutputUnitStart(unit)
            }
            try check(status, "AudioOutputUnitStart")
            Log.info("mic capture started on \(AudioDevices.uid(of: deviceID) ?? "?") @ \(hwFormat.mSampleRate) Hz x\(hwFormat.mChannelsPerFrame)")
            let info = AudioDevices.all().first { $0.id == deviceID }
            return StartInfo(deviceUID: info?.uid, deviceName: info?.name, fellBack: fellBack,
                             hardwareSampleRate: hwFormat.mSampleRate, hardwareChannels: Int(hwFormat.mChannelsPerFrame))
        } catch {
            stop()
            throw error
        }
    }

    /// Stops the unit and drains already-queued conversions, so every byte
    /// captured before stop() has reached the handler when this returns.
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
        inputFormat = nil
    }

    // MARK: - render path

    fileprivate func render(flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
                            timeStamp: UnsafePointer<AudioTimeStamp>, bus: UInt32, frames: UInt32) -> OSStatus {
        guard running, let unit, let inputFormat,
              let buffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: frames)
        else { return noErr }
        buffer.frameLength = frames
        let status = AudioUnitRender(unit, flags, timeStamp, bus, frames, buffer.mutableAudioBufferList)
        guard status == noErr else { return status }
        // Keep the IO thread light: conversion + delivery on a serial queue.
        processingQueue.async { [weak self] in self?.convertAndDeliver(buffer) }
        return noErr
    }

    private func convertAndDeliver(_ input: AVAudioPCMBuffer) {
        guard let converter, let handler else { return }
        let capacity = AVAudioFrameCount(Double(input.frameLength) * targetFormat.sampleRate / input.format.sampleRate) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }
        // Feed the input exactly once per call (see SaySo note: re-feeding inflates duration).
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
            if let error { Log.error("mic convert failed: \(error.localizedDescription)") }
            return
        }
        handler(Data(bytes: channel, count: Int(out.frameLength) * 2))
    }
}

private let micInputCallback: AURenderCallback = { refCon, flags, timeStamp, bus, frames, _ in
    let capture = Unmanaged<MicCapture>.fromOpaque(refCon).takeUnretainedValue()
    return capture.render(flags: flags, timeStamp: timeStamp, bus: bus, frames: frames)
}
