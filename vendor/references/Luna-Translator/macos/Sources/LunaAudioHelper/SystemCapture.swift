// System-audio capture via ScreenCaptureKit, derived from SaySo
// SystemAudioCapture.swift. Additions: optional per-PID application
// exclusion and permission-error classification.
//
//  · capturesAudio + excludesCurrentProcessAudio = true, so the translated TTS
//    this helper plays itself never comes back as "system" uplink.
//  · SCK insists on a video stream; it is shrunk to 2x2 @ 1 fps and ignored.
//  · CMSampleBuffer → AVAudioPCMBuffer → AVAudioConverter (Float32 mono 16 kHz,
//    downmixed) → Int16 clamp → Data, identical to the mic path's output.
//  · 第7条: every start / stop / abandon bumps a generation; a start that finishes after it was abandoned
//    (HelperSession time-boxes SCK) stops its own stream and never installs it, a stop that returns after it was
//    abandoned never clears a newer stream, and only the current stream delivers audio (CaptureSlot).

import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import LunaAudioCore
import ScreenCaptureKit

final class SystemCapture: NSObject, @unchecked Sendable {
    typealias Handler = (Data) -> Void

    struct StartInfo {
        let excludedPids: [Int32]
        /// Requested PIDs that SCShareableContent does not list as applications
        /// (e.g. windowless CLI processes) — they can NOT be excluded via SCK.
        let unlistedPids: [Int32]
    }

    /// Stream, handler and generation (第7条 ownership rules, see CaptureSlot); read on the SCK queues too.
    private let slot = CaptureSlot<SCStream, Handler>()
    private var stream: SCStream? { slot.stream }
    private var handler: Handler? { slot.handler }
    /// Bumped by every start and abandon().
    var generation: Int { slot.generation }

    private var converter: AVAudioConverter?
    private var converterSource: AVAudioFormat?
    /// The running stream stopped on its own (SCK error, display change, …).
    /// Not called for streams this object already replaced or stopped. The
    /// owner decides whether to restart (HelperSession: RestartPolicy).
    var onError: ((Error) -> Void)?
    private let sampleQueue = DispatchQueue(label: "luna.system-audio.sample", qos: .userInitiated)
    private static let floatTarget = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: Double(UplinkFormat.sampleRate), channels: 1, interleaved: false
    )!

    static func preflightPermission() -> Bool { CGPreflightScreenCaptureAccess() }

    /// Shows the system Screen Recording prompt once (later calls are no-ops);
    /// returns immediately, and a new grant needs a relaunch to take effect.
    static func requestPermission() { _ = CGRequestScreenCaptureAccess() }

    /// SCStreamError.userDeclined (-3801) is what a missing Screen Recording grant looks like.
    static func isPermissionError(_ error: Error) -> Bool {
        let ns = error as NSError
        return ns.domain == SCStreamErrorDomain && ns.code == SCStreamError.userDeclined.rawValue
    }

    /// `excludeCurrentProcess` is only ever false in the self-test control phase.
    func start(excludePids: [Int32], excludeCurrentProcess: Bool = true, handler: @escaping Handler) async throws -> StartInfo {
        // The generation first: a start abandoned while the stop below hangs must never install later.
        let generation = slot.beginStart()
        await stop()
        guard slot.isCurrent(generation) else { throw Self.abandoned }
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        } catch {
            throw Self.classify(error)
        }
        guard slot.isCurrent(generation) else { throw Self.abandoned }
        guard let display = content.displays.first else {
            throw HelperError(code: "no_display", message: "no display available for ScreenCaptureKit")
        }
        let excludedApps = content.applications.filter { excludePids.contains($0.processID) }
        let listed = Set(excludedApps.map(\.processID))
        let unlisted = excludePids.filter { !listed.contains($0) }
        if !unlisted.isEmpty { Log.warn("SCK does not list pids \(unlisted); they cannot be excluded") }

        let filter = SCContentFilter(display: display, excludingApplications: excludedApps, exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = excludeCurrentProcess
        config.sampleRate = UplinkFormat.sampleRate
        config.channelCount = 2
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        config.queueDepth = 5
        config.pixelFormat = kCVPixelFormatType_32BGRA

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        do {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
            try await stream.startCapture()
        } catch {
            throw Self.classify(error)
        }
        // Abandoned meanwhile (timed out): this stream is nobody's; stop it and never install it.
        guard slot.install(stream, handler: handler, generation: generation) else {
            Log.warn("system capture start finished after it was abandoned; stopping that stream")
            try? await stream.stopCapture()
            throw Self.abandoned
        }
        Log.info("system capture started (excluded pids \(Array(listed)))")
        return StartInfo(excludedPids: Array(listed).sorted(), unlistedPids: unlisted)
    }

    /// Stops the stream installed now. A stop that returns after it was abandoned (and maybe a newer stream
    /// installed) touches nothing: only its own stream of its own generation is cleared.
    func stop() async {
        let (stopping, generation) = slot.beginStop()
        if let stopping {
            try? await stopping.stopCapture()
        }
        guard slot.finishStop(stopping, generation: generation) else { return }
        // Drain callbacks already queued; the converter is per-stream state used on the sample queue.
        sampleQueue.sync {
            converter = nil
            converterSource = nil
        }
    }

    static let abandoned = HelperError(code: "system_capture_abandoned", message: "system capture start was abandoned")

    /// 第7条: a start or stop that did not finish in time. Drops the stream and the handler at once (no audio
    /// reaches the session any more), makes a pending start harmless (it stops its own stream when it finally
    /// returns), and asks SCK to stop the dropped stream in the background.
    func abandon() {
        guard let dropped = slot.abandon() else { return }
        try? dropped.removeStreamOutput(self, type: .audio)
        try? dropped.removeStreamOutput(self, type: .screen)
        Task.detached { try? await dropped.stopCapture() }
    }

    private static func classify(_ error: Error) -> Error {
        if error is HelperError { return error }
        if isPermissionError(error) || !preflightPermission() {
            return HelperError(code: "screen_recording_permission", message: (error as NSError).localizedDescription)
        }
        return HelperError(code: "system_capture_failed", message: (error as NSError).localizedDescription)
    }

    // MARK: - conversion

    private func pcmBuffer(from sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let description = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description),
              let format = AVAudioFormat(streamDescription: asbd)
        else { return nil }
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frames > 0, let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return nil }
        pcm.frameLength = AVAudioFrameCount(frames)
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer, at: 0, frameCount: Int32(frames), into: pcm.mutableAudioBufferList
        )
        return status == noErr ? pcm : nil
    }

    private func pcm16Mono(_ buffer: AVAudioPCMBuffer) -> Data? {
        if converter == nil || converterSource != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: Self.floatTarget)
            converter?.downmix = true
            converterSource = buffer.format
        }
        guard let converter else { return nil }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * Self.floatTarget.sampleRate / buffer.format.sampleRate) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.floatTarget, frameCapacity: capacity) else { return nil }
        var provided = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, outStatus in
            if provided {
                outStatus.pointee = .noDataNow
                return nil
            }
            provided = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, error == nil, out.frameLength > 0, let channel = out.floatChannelData?[0] else { return nil }
        let count = Int(out.frameLength)
        var data = Data(count: count * 2)
        data.withUnsafeMutableBytes { raw in
            let dst = raw.bindMemory(to: Int16.self)
            for i in 0 ..< count {
                dst[i] = Int16(max(-1, min(1, channel[i])) * Float(Int16.max)).littleEndian
            }
        }
        return data
    }
}

extension SystemCapture: SCStreamOutput, SCStreamDelegate {
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        // Only the installed stream delivers (an abandoned or replaced one is silent).
        guard type == .audio, stream === self.stream, let handler,
              let pcm = pcmBuffer(from: sampleBuffer),
              let data = pcm16Mono(pcm), !data.isEmpty
        else { return }
        handler(data)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Log.error("SCStream stopped with error: \(error.localizedDescription)")
        guard slot.clearIfCurrent(stream) else { return } // a stale stream we already replaced
        onError?(Self.classify(error))
    }
}
