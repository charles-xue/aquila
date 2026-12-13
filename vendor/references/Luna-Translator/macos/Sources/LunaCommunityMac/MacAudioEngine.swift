import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import LunaAudioCore
import LunaCommunityMacCore
import ScreenCaptureKit

/// Native macOS audio capture (Microphone via AVAudioEngine OR System Audio via ScreenCaptureKit)
/// and gapless translated speech playback (AVAudioEngine + AVAudioPlayerNode).
///
/// Running playback inside the same process lets ScreenCaptureKit's `excludesCurrentProcessAudio`
/// automatically exclude Luna's translated voice from system-audio capture, preventing feedback loops.
final class MacAudioEngine: NSObject, @unchecked Sendable {
    private static let uplinkBytesPerChunk = 3200 // 100 ms @ 16 kHz mono PCM16LE
    private static let playbackSampleRate: Double = 48_000

    private let stateLock = NSLock()
    private let sampleQueue = DispatchQueue(label: "ai.vuilabs.luna.mac.audio", qos: .userInitiated)
    private let playbackEngine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let playbackFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: MacAudioEngine.playbackSampleRate,
        channels: 1,
        interleaved: false
    )!

    private let pcm16TargetFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: Double(UplinkFormat.sampleRate),
        channels: 1,
        interleaved: true
    )!

    private let float16TargetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: Double(UplinkFormat.sampleRate),
        channels: 1,
        interleaved: false
    )!

    private var captureEngine: AVAudioEngine?
    private var micConverter: AVAudioConverter?
    private var scStream: SCStream?
    private var scConverter: AVAudioConverter?
    private var scSourceFormat: AVAudioFormat?
    private var chunker = FrameChunker(frameBytes: MacAudioEngine.uplinkBytesPerChunk)
    private var continuation: AsyncThrowingStream<Data, Error>.Continuation?
    private var playbackConverters: [Int: AVAudioConverter] = [:]
    private var pendingBuffers = 0
    private var drainWaiters: [CheckedContinuation<Void, Never>] = []
    private var muted = false

    override init() {
        super.init()
        playbackEngine.attach(playerNode)
        playbackEngine.connect(playerNode, to: playbackEngine.mainMixerNode, format: playbackFormat)
    }

    static func requestMicrophonePermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        default:
            return false
        }
    }

    static func hasScreenCapturePermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    static func requestScreenCapturePermission() {
        _ = CGRequestScreenCaptureAccess()
    }

    func setMuted(_ isMuted: Bool) {
        stateLock.lock()
        muted = isMuted
        stateLock.unlock()
        playerNode.volume = isMuted ? 0 : 1
    }

    func start(
        source: MacAudioSource?,
        continuation: AsyncThrowingStream<Data, Error>.Continuation?
    ) async throws {
        stopPlaybackOnly()
        try startPlaybackEngine()

        sampleQueue.sync {
            self.chunker.reset()
            self.continuation = continuation
        }

        guard let source, continuation != nil else { return }

        switch source {
        case .microphone:
            guard await Self.requestMicrophonePermission() else {
                throw MacCommunityError.microphoneDenied
            }
            try startMicrophoneCapture()
        case .systemAudio:
            try await startSystemAudioCapture()
        }
    }

    func stopCapture() async {
        if let captureEngine {
            captureEngine.inputNode.removeTap(onBus: 0)
            captureEngine.stop()
            self.captureEngine = nil
        }
        micConverter = nil

        if let scStream {
            try? await scStream.stopCapture()
            self.scStream = nil
        }
        sampleQueue.sync {
            if let tail = chunker.flush(padWithSilence: true), let cont = continuation {
                _ = cont.yield(tail)
            }
            chunker.reset()
            scConverter = nil
            scSourceFormat = nil
            continuation = nil
        }
    }

    func play(_ pcm16Data: Data, sampleRate: Int) throws {
        let frames = pcm16Data.count / 2
        guard frames > 0, sampleRate > 0 else { return }
        guard let inFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Double(sampleRate),
            channels: 1,
            interleaved: false
        ), let inBuffer = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: AVAudioFrameCount(frames)),
              let floatChannel = inBuffer.floatChannelData?[0] else {
            throw MacCommunityError.audioUnavailable
        }

        inBuffer.frameLength = AVAudioFrameCount(frames)
        pcm16Data.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            for i in 0..<frames {
                floatChannel[i] = Float(samples[i]) / 32768.0
            }
        }

        let bufferToSchedule: AVAudioPCMBuffer
        if sampleRate == Int(Self.playbackSampleRate) {
            bufferToSchedule = inBuffer
        } else {
            let converter: AVAudioConverter
            stateLock.lock()
            if let existing = playbackConverters[sampleRate] {
                converter = existing
            } else {
                guard let created = AVAudioConverter(from: inFormat, to: playbackFormat) else {
                    stateLock.unlock()
                    throw MacCommunityError.audioUnavailable
                }
                created.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
                playbackConverters[sampleRate] = created
                converter = created
            }
            stateLock.unlock()

            let ratio = Self.playbackSampleRate / Double(sampleRate)
            let outCapacity = max(1, AVAudioFrameCount(ceil(Double(frames) * ratio)) + 32)
            guard let outBuffer = AVAudioPCMBuffer(pcmFormat: playbackFormat, frameCapacity: outCapacity) else {
                throw MacCommunityError.audioUnavailable
            }

            var provided = false
            var convError: NSError?
            let status = converter.convert(to: outBuffer, error: &convError) { _, outStatus in
                if provided {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                provided = true
                outStatus.pointee = .haveData
                return inBuffer
            }
            if status == .error || convError != nil {
                throw MacCommunityError.audioUnavailable
            }
            guard outBuffer.frameLength > 0 else { return }
            bufferToSchedule = outBuffer
        }

        if !playbackEngine.isRunning {
            try startPlaybackEngine()
        }

        stateLock.lock()
        pendingBuffers += 1
        let isMuted = muted
        stateLock.unlock()

        playerNode.volume = isMuted ? 0 : 1
        if !playerNode.isPlaying {
            playerNode.play()
        }
        playerNode.scheduleBuffer(bufferToSchedule, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            self?.bufferCompleted()
        }
    }

    func drain() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            stateLock.lock()
            if pendingBuffers <= 0 {
                stateLock.unlock()
                cont.resume()
                return
            }
            drainWaiters.append(cont)
            stateLock.unlock()
        }
    }

    func close() async {
        await stopCapture()
        stopPlaybackOnly()
    }

    // MARK: - Private helpers

    private func startPlaybackEngine() throws {
        if !playbackEngine.isRunning {
            playbackEngine.prepare()
            try playbackEngine.start()
        }
        stateLock.lock()
        let isMuted = muted
        stateLock.unlock()
        playerNode.volume = isMuted ? 0 : 1
        if !playerNode.isPlaying {
            playerNode.play()
        }
    }

    private func stopPlaybackOnly() {
        playerNode.stop()
        if playbackEngine.isRunning {
            playbackEngine.stop()
        }
        stateLock.lock()
        pendingBuffers = 0
        playbackConverters.removeAll()
        let waiters = drainWaiters
        drainWaiters.removeAll()
        stateLock.unlock()
        for waiter in waiters {
            waiter.resume()
        }
    }

    private func bufferCompleted() {
        stateLock.lock()
        pendingBuffers = max(0, pendingBuffers - 1)
        let waiters = pendingBuffers == 0 ? drainWaiters : []
        if pendingBuffers == 0 {
            drainWaiters.removeAll()
        }
        stateLock.unlock()
        for waiter in waiters {
            waiter.resume()
        }
    }

    private func startMicrophoneCapture() throws {
        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let hwFormat = inputNode.outputFormat(forBus: 0)
        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0,
              let converter = AVAudioConverter(from: hwFormat, to: pcm16TargetFormat) else {
            throw MacCommunityError.audioUnavailable
        }
        converter.downmix = true
        converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
        micConverter = converter

        let tapSize = AVAudioFrameCount(max(1024, Int(hwFormat.sampleRate * 0.05)))
        inputNode.installTap(onBus: 0, bufferSize: tapSize, format: hwFormat) { [weak self] buffer, _ in
            guard let self else { return }
            self.sampleQueue.async {
                self.convertAndEmitMicBuffer(buffer, hwRate: hwFormat.sampleRate)
            }
        }
        engine.prepare()
        try engine.start()
        captureEngine = engine
    }

    private func convertAndEmitMicBuffer(_ buffer: AVAudioPCMBuffer, hwRate: Double) {
        guard let converter = micConverter, buffer.frameLength > 0 else { return }
        let ratio = Double(UplinkFormat.sampleRate) / hwRate
        let capacity = max(256, AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 32)
        guard let out = AVAudioPCMBuffer(pcmFormat: pcm16TargetFormat, frameCapacity: capacity) else { return }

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
        guard status != .error, error == nil, out.frameLength > 0,
              let int16Ptr = out.int16ChannelData?[0] else { return }

        let raw = Data(bytes: int16Ptr, count: Int(out.frameLength) * 2)
        emitPCM16(raw)
    }

    private func startSystemAudioCapture() async throws {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        } catch {
            throw classifyScreenCaptureError(error)
        }
        guard let display = content.displays.first else {
            throw MacCommunityError.audioUnavailable
        }

        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = UplinkFormat.sampleRate
        config.channelCount = 2
        // ScreenCaptureKit requires a video configuration alongside audio; keep it minimal and unused.
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        config.queueDepth = 4

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        do {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
            try await stream.startCapture()
        } catch {
            throw classifyScreenCaptureError(error)
        }
        scStream = stream
    }

    private func classifyScreenCaptureError(_ error: Error) -> Error {
        let ns = error as NSError
        if ns.domain == SCStreamErrorDomain && ns.code == SCStreamError.userDeclined.rawValue {
            return MacCommunityError.screenCaptureDenied
        }
        return MacCommunityError.server("System audio capture failed: \(error.localizedDescription)")
    }

    private func emitPCM16(_ pcm16: Data) {
        guard let cont = continuation else { return }
        for frame in chunker.append(pcm16) {
            if case .dropped = cont.yield(frame) {
                cont.finish(throwing: MacCommunityError.audioBacklog)
                continuation = nil
                return
            }
        }
    }

    private func handleSystemSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        guard CMSampleBufferDataIsReady(sampleBuffer),
              let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else { return }
        var asbd = asbdPtr.pointee
        guard let srcFormat = AVAudioFormat(streamDescription: &asbd) else { return }

        let numFrames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard numFrames > 0,
              let srcBuffer = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: AVAudioFrameCount(numFrames)) else {
            return
        }
        srcBuffer.frameLength = AVAudioFrameCount(numFrames)
        let copyStatus = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(numFrames),
            into: srcBuffer.mutableAudioBufferList
        )
        guard copyStatus == noErr else { return }

        if scConverter == nil || scSourceFormat != srcFormat {
            guard let conv = AVAudioConverter(from: srcFormat, to: float16TargetFormat) else { return }
            conv.downmix = true
            conv.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
            scConverter = conv
            scSourceFormat = srcFormat
        }
        guard let converter = scConverter else { return }

        let ratio = Double(UplinkFormat.sampleRate) / srcFormat.sampleRate
        let outCap = max(256, AVAudioFrameCount(ceil(Double(numFrames) * ratio)) + 32)
        guard let floatOut = AVAudioPCMBuffer(pcmFormat: float16TargetFormat, frameCapacity: outCap) else { return }

        var provided = false
        var convErr: NSError?
        let status = converter.convert(to: floatOut, error: &convErr) { _, outStatus in
            if provided {
                outStatus.pointee = .noDataNow
                return nil
            }
            provided = true
            outStatus.pointee = .haveData
            return srcBuffer
        }
        guard status != .error, convErr == nil, floatOut.frameLength > 0,
              let floatPtr = floatOut.floatChannelData?[0] else { return }

        let count = Int(floatOut.frameLength)
        var pcm16 = Data(count: count * 2)
        pcm16.withUnsafeMutableBytes { raw in
            let dst = raw.bindMemory(to: Int16.self)
            for i in 0..<count {
                let clamped = max(-1.0, min(1.0, floatPtr[i]))
                dst[i] = Int16((clamped * 32767.0).rounded())
            }
        }
        emitPCM16(pcm16)
    }
}

extension MacAudioEngine: SCStreamOutput, SCStreamDelegate {
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio else { return }
        handleSystemSampleBuffer(sampleBuffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        sampleQueue.async {
            self.continuation?.finish(throwing: self.classifyScreenCaptureError(error))
            self.continuation = nil
        }
    }
}
