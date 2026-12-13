import Foundation
import LunaAudioCore

/// Socket-mode brain: routes control/playback frames, owns capture + player.
///
/// Ordering: playback-related commands (play/clearPlayback/setVolume/setOutput)
/// and 0x03 chunks are handled inline on the socket reader thread, so a
/// `play` header always applies to the chunks that follow it. Capture commands
/// (start/stop) run on a serial control queue because SCK start is async and
/// may take hundreds of milliseconds; every SCK wait there is time-boxed
/// (第7条). listDevices is a plain CoreAudio query and runs on the device
/// queue, so a slow or hung capture can never make the devices unreadable.
final class HelperSession: @unchecked Sendable {
    static let version = "0.2.0"
    /// Emit a level event every N uplink frames per origin (2 × 80 ms = 160 ms).
    private static let levelEveryFrames = 2

    private let connection: IPCConnection
    private let player = TTSPlayer()
    private let controlQueue = DispatchQueue(label: "luna.control")
    private let mic = MicCapture()
    /// Echo-cancelled microphone (start with echoCancellation: true); MicCapture otherwise.
    private let aecMic = VoiceProcessingCapture()
    /// Microphone runs through VoiceProcessingCapture in the current capture
    /// (written on controlQueue, read by ping on the socket thread).
    private var echoCancellationActive: Bool {
        get { uplinkLock.lock(); defer { uplinkLock.unlock() }; return aecActive }
        set { uplinkLock.lock(); aecActive = newValue; uplinkLock.unlock() }
    }
    private var aecActive = false
    private let system = SystemCapture()
    private var micChunker = FrameChunker()
    private var systemChunker = FrameChunker()
    private var micFrames = 0
    private var systemFrames = 0
    private var source: CaptureSource?
    /// False while a start is in progress or after stop: frames are dropped.
    private var uplinkOpen = false
    private let uplinkLock = NSLock()
    /// Bumped on every stop (and so every start): a delayed SCK restart only
    /// applies to the capture run that scheduled it.
    private var captureGeneration = 0
    private var systemExcludePids: [Int32] = []
    private var systemRestart = RestartPolicy()
    private let island: IslandHost
    private let deviceQueue = DispatchQueue(label: "luna.devices")
    /// 第7条: SCShareableContent / startCapture may legitimately wait while macOS asks the user to reconfirm
    /// screen & system-audio recording, so the start bound is generous; a stop that hangs is abandoned sooner.
    static let systemStartTimeout: TimeInterval = 30
    static let systemStopTimeout: TimeInterval = 3
    private var deviceMonitor: DeviceMonitor?
    private var deviceFilter = DeviceChangeFilter()

    init(connection: IPCConnection, island: IslandHost) {
        self.connection = connection
        self.island = island
        system.onError = { [weak self] error in
            self?.controlQueue.async { self?.handleSystemFailureLocked(error) }
        }
        player.onOutputDeviceLost = { [weak self] uid in
            self?.emit(["event": "outputDeviceLost", "device": uid])
        }
        island.onAction = { [weak self] action in self?.emit(action.event) }
        island.onFullscreenExit = { [weak self] screen, sessionId in
            self?.emit(["event": "subtitleFullscreenExited", "screen": screen, "sessionId": sessionId])
        }
    }

    func run() {
        connection.onMessage = { [weak self] message in self?.handle(message) }
        connection.onClose = { [weak self] reason in
            Log.info("socket closed (\(reason)); exiting")
            self?.controlQueue.async {
                self?.stopCaptureLocked(emit: false)
                self?.player.shutdown()
                exit(0)
            }
        }
        connection.startReading()
        startDeviceMonitor()
        connection.sendControl([
            "event": "ready", "version": Self.version, "pid": Int(getpid()),
            "uplink": ["sampleRate": UplinkFormat.sampleRate, "frameBytes": UplinkFormat.frameBytes],
            "playbackSampleRate": player.sampleRate,
            "capabilities": Self.capabilities(qrScreen: ScreenQR.isSupported),
        ])
        // 第22条 M17: the display list for 显示在 (after `ready`, then on every screen-parameter change).
        island.startDisplayReporting { [weak self] event in self?.emit(event) }
    }

    /// `ready.capabilities` (PROTOCOL.md § Events): every name here has its behaviour shipped.
    static func capabilities(qrScreen: Bool) -> [String] {
        var names = [HelperCapability.island, HelperCapability.subtitles, HelperCapability.subtitleStyle,
                     HelperCapability.echoCancellation]
        if qrScreen { names.append(HelperCapability.qrScreen) }
        // Desktop issue pool 2026-11 (#9 #10, D7 D8).
        names += [HelperCapability.captionPreviewHold, HelperCapability.subtitleOpacity,
                  HelperCapability.islandPin, HelperCapability.islandWidth, HelperCapability.subtitleMoveHint]
        // Desktop new issues 2026-11-17 (第10条 第11条).
        names += [HelperCapability.captionsOff, HelperCapability.subtitleHoverUnlock]
        names.append(HelperCapability.subtitleAutoSize)
        // N5: the bilingual hold is a user setting (subtitles.bilingualHold).
        names.append(HelperCapability.bilingualHold)
        // N10: click the bottom subtitles / tap the island to return to a meeting minimized into the Dock.
        names.append(HelperCapability.captionTapReturn)
        // 第21条: the meeting mini window while the main window is away.
        names.append(HelperCapability.meetingMini)
        // 第19条: 自动隐藏（悬停显示） and the narrower 窄.
        names.append(HelperCapability.islandAutoHide)
        // 第22条: the island's position (顶部居中 / 左上 / 右上).
        names.append(HelperCapability.islandPlacement)
        // 第22条 M17: the island's display (跟随主屏 / a chosen display) and the `displays` event.
        names.append(HelperCapability.islandScreen)
        // 多语言字幕: rows may carry `translations` (several translation languages stacked).
        names.append(HelperCapability.captionLanguages)
        // 会后确认: terms.analyze (NLTagger on this Mac).
        names.append(HelperCapability.sessionTerms)
        // Mac 多屏字幕: subtitles.screens shows a copy of the bottom subtitles on each chosen display.
        names.append(HelperCapability.subtitleScreens)
        names.append(HelperCapability.captionEqualTranslationSize)
        names.append(HelperCapability.captionLineScales)
        names.append(HelperCapability.captionExtraMaxLines)
        names.append(HelperCapability.captionTextColor)
        names.append(HelperCapability.subtitleBackdropSizing)
        names.append(HelperCapability.subtitleScreenLanguages)
        names.append(HelperCapability.subtitleScreenFullscreen)
        // 第29条: ⚙ on the opened island pops Electron's app menu.
        names.append(HelperCapability.islandAppMenu)
        return names
    }

    /// #2: macOS is terminating the helper (HelperAppDelegate). Electron quits the whole app on it
    /// instead of restarting the helper; wait up to 0.5 s for the event to reach the socket.
    func notifySystemQuit(reason: String? = nil) {
        connection.sendControl(HelperEventMessage.systemQuit(reason: reason))
        if !connection.flush(timeout: 0.5) { Log.warn("systemQuit not flushed within 0.5 s") }
    }

    /// #4: the watchdog is about to abort(); tell Electron first (bounded) so the exit is classified as a
    /// watchdog restart, never an unrelated SIGABRT. Safe off the main thread (writes are queue-serialised).
    func notifyWatchdogAbort(stalled: TimeInterval) {
        connection.sendControl(HelperEventMessage.watchdogAbort(stalledSeconds: Int(stalled)))
        if !connection.flush(timeout: 0.5) { Log.warn("watchdogAbort not flushed within 0.5 s") }
    }

    // MARK: - dispatch

    private func handle(_ message: IPCMessage) {
        switch IPCMessageType(rawValue: message.type) {
        case .playback:
            player.enqueue(pcm16: message.payload)
        case .control:
            handleControl(message.payload)
        case .audio, .none:
            emit(["event": "error", "code": "bad_frame", "message": "unexpected frame type \(message.type)"])
        }
    }

    private func handleControl(_ payload: Data) {
        let request: ControlRequest
        do {
            request = try ControlParser.parse(payload)
        } catch let error as ControlParseError {
            emit(["event": "error", "code": error.code, "message": error.message])
            return
        } catch {
            return
        }
        let id = request.id
        switch request.command {
        case let .play(sampleRate, volume):
            player.setSampleRate(sampleRate)
            if let volume { player.setVolume(volume) }
            reply(id, ["sampleRate": sampleRate])
        case .clearPlayback:
            player.clear()
            reply(id, [:])
        case let .setVolume(volume):
            player.setVolume(volume)
            reply(id, ["volume": volume])
        case let .setOutput(device):
            do {
                let bound = try player.setOutputDevice(uid: device)
                reply(id, ["device": bound ?? NSNull()])
            } catch {
                fail(id, error)
            }
        case .ping:
            reply(id, ["pong": true, "queuedMs": player.queuedMs, "outputLost": player.lostOutputDevice ?? NSNull(),
                       "echoCancellation": echoCancellationActive])
        case let .islandUpdate(snapshot):
            island.update(snapshot)
            reply(id, [:])
        case let .islandConfig(config):
            island.configure(config)
            reply(id, ["visible": config.visible])
        case let .islandExitFullscreen(displayId, sessionId):
            island.exitFullscreen(displayId: displayId, sessionId: sessionId)
            reply(id, [:])
        case .listDevices:
            // 第7条: off the control queue (a capture start / stop stuck in ScreenCaptureKit used to block it).
            deviceQueue.async { [self] in
                let devices = AudioDevices.listJSON()
                if id != nil {
                    reply(id, devices)
                } else {
                    emit(devices.merging(["event": "devices"]) { _, new in new })
                }
            }
        case .stop:
            controlQueue.async { [self] in
                stopCaptureLocked(emit: true)
                reply(id, [:])
            }
        case let .scanScreenQr(excludePids):
            // Off the control queue: a scan never delays a capture start / stop (and vice versa).
            if #available(macOS 14.0, *) {
                Task.detached { [self] in
                    do {
                        reply(id, ["payloads": try await ScreenQR.scanScreens(excludePids: excludePids)])
                    } catch {
                        fail(id, error)
                    }
                }
            } else {
                fail(id, HelperError(code: "unsupported", message: "screen QR scanning needs macOS 14"))
            }
        case let .analyzeSessionTerms(rows):
            // 会后确认: off the control queue (tagging a long session never delays a capture start / stop).
            DispatchQueue.global(qos: .utility).async { [self] in
                reply(id, ["results": SessionTermRecognition.analyze(rows).map(\.json)])
            }
        case let .start(source, inputDevice, excludePids, echoCancellation):
            controlQueue.async { [self] in
                startCaptureLocked(source: source, inputDevice: inputDevice, excludePids: excludePids,
                                   echoCancellation: echoCancellation, id: id)
            }
        }
    }

    // MARK: - capture (on controlQueue)

    private func startCaptureLocked(source: CaptureSource, inputDevice: String?, excludePids: [Int32],
                                    echoCancellation: Bool, id: Any?) {
        stopCaptureLocked(emit: false)
        systemRestart.reset()
        systemExcludePids = excludePids
        let wantsSystem = source == .system || source == .dual
        let wantsMic = source == .mic || source == .dual
        var started: [String: Any] = [
            "event": "started", "source": source.rawValue,
            "sampleRate": UplinkFormat.sampleRate, "frameBytes": UplinkFormat.frameBytes,
        ]
        do {
            // Every permission is settled before any source starts, so a denied
            // (or still-prompting) source never leaves the other one uplinking.
            if wantsMic { try ensureMicrophonePermissionLocked() }
            if wantsSystem { try ensureScreenRecordingPermission() }
            // Frames reach the socket only once every requested source runs
            // (uplinkOpen), so a later start failure uplinks nothing.
            if wantsSystem {
                let info = try startSystemLocked(excludePids: excludePids)
                started["excludedPids"] = info.excludedPids
                started["unlistedPids"] = info.unlistedPids
            }
            if wantsMic {
                // System AEC (VPIO) when asked; if it cannot start, the raw path
                // runs instead and `echoCancellationError` says why.
                var aecInfo: VoiceProcessingCapture.StartInfo?
                if echoCancellation {
                    do {
                        aecInfo = try aecMic.start(deviceUID: inputDevice) { [weak self] pcm in
                            self?.deliver(pcm, origin: .microphone)
                        }
                    } catch {
                        let (code, message) = Self.describe(error)
                        Log.warn("aec start failed (\(code): \(message)); using the raw microphone")
                        started["echoCancellationError"] = code == "microphone_permission" || code == "no_input_device" ? code : "aec_failed"
                    }
                }
                if let aecInfo {
                    echoCancellationActive = true
                    started["inputDevice"] = aecInfo.deviceUID ?? NSNull()
                    started["inputDeviceName"] = aecInfo.deviceName ?? NSNull()
                    started["inputDeviceFallback"] = aecInfo.fellBack
                    started["aecOutputDevice"] = aecInfo.outputDeviceUID ?? NSNull()
                } else {
                    let info = try mic.start(deviceUID: inputDevice) { [weak self] pcm in
                        self?.deliver(pcm, origin: .microphone)
                    }
                    started["inputDevice"] = info.deviceUID ?? NSNull()
                    started["inputDeviceName"] = info.deviceName ?? NSNull()
                    started["inputDeviceFallback"] = info.fellBack
                }
                started["echoCancellation"] = echoCancellationActive
            }
            self.source = source
            setUplinkOpen(true)
            emit(started)
            reply(id, started)
        } catch {
            stopCaptureLocked(emit: false)
            emitError(error, context: "start")
            fail(id, error)
        }
    }

    /// Blocks controlQueue while TCC shows its prompt; `permissionPending`
    /// tells Electron the start is waiting on the user, not hung.
    private func ensureMicrophonePermissionLocked() throws {
        if MicCapture.permissionStatus() == "undetermined" {
            emit(["event": "permissionPending", "source": "microphone"])
        }
        if !blockingAwait({ await MicCapture.ensurePermission() }) {
            throw HelperError(code: "microphone_permission", message: "microphone access is \(MicCapture.permissionStatus())")
        }
    }

    /// Screen Recording cannot be awaited: the request opens the system prompt
    /// / Settings and the grant only applies after a relaunch. Fail fast.
    private func ensureScreenRecordingPermission() throws {
        guard !SystemCapture.preflightPermission() else { return }
        SystemCapture.requestPermission()
        throw HelperError(code: "screen_recording_permission", message: "Screen Recording access is not granted")
    }

    private func stopCaptureLocked(emit shouldEmit: Bool) {
        captureGeneration += 1
        let wasRunning = source != nil
        mic.stop()
        aecMic.stop()
        echoCancellationActive = false
        stopSystemLocked()
        // Producers are stopped and drained: flush the padded tails with their
        // real origins (the consumer never has to guess what they were).
        if source != nil {
            if let tail = micChunker.flush() { send(tail, origin: .microphone) }
            if let tail = systemChunker.flush() { send(tail, origin: .system) }
        }
        setUplinkOpen(false)
        micChunker.reset()
        systemChunker.reset()
        micFrames = 0
        systemFrames = 0
        source = nil
        if shouldEmit, wasRunning { emit(["event": "stopped"]) }
    }

    // MARK: - system capture with time limits (on controlQueue)

    /// SCK start, bounded by systemStartTimeout. On timeout the late start is abandoned (it can never install
    /// a stream or deliver audio) and `system_capture_timeout` is thrown, so the control queue keeps going.
    private func startSystemLocked(excludePids: [Int32]) throws -> SystemCapture.StartInfo {
        do {
            return try blockingAwait(timeout: Self.systemStartTimeout, what: "system capture start") { [self] in
                try await system.start(excludePids: excludePids) { [weak self] pcm in
                    self?.deliver(pcm, origin: .system)
                }
            }
        } catch let error as HelperError where error.code == BlockingAwaitTimeout.code {
            Log.error("system capture start timed out after \(Int(Self.systemStartTimeout)) s; abandoning it")
            system.abandon()
            throw HelperError(code: "system_capture_timeout", message: "system audio capture did not start within \(Int(Self.systemStartTimeout)) s")
        }
    }

    /// SCK stop, bounded by systemStopTimeout; a stop that hangs is logged and abandoned (carry on).
    private func stopSystemLocked() {
        do {
            try blockingAwait(timeout: Self.systemStopTimeout, what: "system capture stop") { [self] in await system.stop() }
        } catch {
            Log.error("system capture stop timed out after \(Int(Self.systemStopTimeout)) s; abandoning the stream")
            system.abandon()
        }
    }

    // MARK: - system capture recovery (on controlQueue)

    /// SCK stopped on its own. Restart it with backoff (RestartPolicy); when it
    /// keeps failing, or the grant was revoked, give up: emit an `error` with
    /// `captureLost: true` and stop the whole capture (dual included), which
    /// Electron reports as capture-stopped.
    private func handleSystemFailureLocked(_ error: Error) {
        guard let source, source != .mic else { return } // not capturing system audio
        let (code, message) = Self.describe(error)
        let delay = code == "screen_recording_permission" ? nil : systemRestart.recordFailure(at: Date())
        guard let delay else {
            Log.error("system capture lost for good: \(code): \(message)")
            emit(["event": "error", "code": code, "message": message, "context": "system", "captureLost": true])
            stopCaptureLocked(emit: true)
            return
        }
        let generation = captureGeneration
        Log.warn("system capture failed (\(code)); restarting in \(delay)s")
        emit(["event": "captureRecovering", "source": "system", "code": code, "message": message,
              "delayMs": Int(delay * 1000)])
        controlQueue.asyncAfter(deadline: .now() + delay) { [self] in
            guard generation == captureGeneration, self.source != nil else { return } // stopped / restarted meanwhile
            do {
                _ = try startSystemLocked(excludePids: systemExcludePids)
                Log.info("system capture recovered")
                emit(["event": "captureRecovered", "source": "system"])
            } catch {
                handleSystemFailureLocked(error)
            }
        }
    }

    // MARK: - devices

    private func deviceSignature(_ list: [String: Any]) -> String {
        func uids(_ key: String) -> [String] { (list[key] as? [[String: Any]] ?? []).compactMap { $0["uid"] as? String } }
        return DeviceChangeFilter.signature(inputs: uids("inputs"), outputs: uids("outputs"),
                                            defaultInput: list["defaultInput"] as? String,
                                            defaultOutput: list["defaultOutput"] as? String)
    }

    /// `devicesChanged` (with the new list) whenever inputs/outputs/defaults change.
    private func startDeviceMonitor() {
        deviceQueue.async { [self] in
            deviceFilter.prime(signature: deviceSignature(AudioDevices.listJSON()))
            let monitor = DeviceMonitor(queue: deviceQueue) { [weak self] in
                guard let self else { return }
                let list = AudioDevices.listJSON()
                guard deviceFilter.shouldEmit(signature: deviceSignature(list)) else { return }
                emit(list.merging(["event": "devicesChanged"]) { _, new in new })
            }
            monitor.start()
            deviceMonitor = monitor
        }
    }

    private func setUplinkOpen(_ open: Bool) {
        uplinkLock.lock()
        uplinkOpen = open
        uplinkLock.unlock()
    }

    private var isUplinkOpen: Bool {
        uplinkLock.lock()
        defer { uplinkLock.unlock() }
        return uplinkOpen
    }

    // MARK: - uplink

    /// Called on the mic processing queue or the SCK sample queue; each origin
    /// has its own chunker, touched only from its own producer queue.
    private func deliver(_ pcm: Data, origin: AudioOrigin) {
        let isMic = origin == .microphone
        let frames = isMic ? micChunker.append(pcm) : systemChunker.append(pcm)
        guard !frames.isEmpty, isUplinkOpen else { return }
        for frame in frames {
            send(frame, origin: origin)
            let count: Int
            if isMic { micFrames += 1; count = micFrames } else { systemFrames += 1; count = systemFrames }
            if count % Self.levelEveryFrames == 0 {
                let rms = DSP.rms(DSP.int16Samples(frame))
                emit(["event": "level", "origin": origin.name,
                      "rms": (rms * 10000).rounded() / 10000, "dbfs": (DSP.dbfs(rms: rms) * 10).rounded() / 10])
            }
        }
    }

    private func send(_ frame: Data, origin: AudioOrigin) {
        connection.send(IPCCodec.encodeAudio(origin: origin, pcm: frame))
    }

    // MARK: - replies / events

    private func emit(_ object: [String: Any]) { connection.sendControl(object) }

    private func reply(_ id: Any?, _ result: [String: Any]) {
        guard let id else { return }
        emit(["id": id, "ok": true, "result": result])
    }

    private func fail(_ id: Any?, _ error: Error) {
        guard let id else { return }
        let (code, message) = Self.describe(error)
        emit(["id": id, "ok": false, "error": message, "code": code])
    }

    private func emitError(_ error: Error, context: String) {
        let (code, message) = Self.describe(error)
        emit(["event": "error", "code": code, "message": message, "context": context])
    }

    static func describe(_ error: Error) -> (String, String) {
        if let error = error as? HelperError { return (error.code, error.message) }
        return ("internal", (error as NSError).localizedDescription)
    }
}

enum BlockingAwaitTimeout {
    static let code = "timeout"
}

/// Thread-safe slot for a result produced by a detached task (read only after the semaphore, or never).
private final class ResultBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Result<T, Error>?
    func set(_ value: Result<T, Error>) { lock.lock(); stored = value; lock.unlock() }
    func get() -> Result<T, Error>? { lock.lock(); defer { lock.unlock() }; return stored }
}

/// 第7条: blockingAwait with a time limit. Throws HelperError(code: "timeout") when the operation has not
/// finished after `timeout` seconds; the operation keeps running in the background (the caller must make a
/// late result harmless, see SystemCapture.abandon()).
@discardableResult
func blockingAwait<T>(timeout: TimeInterval, what: String, _ operation: @escaping () async throws -> T) throws -> T {
    let semaphore = DispatchSemaphore(value: 0)
    let box = ResultBox<T>()
    Task.detached {
        do { box.set(.success(try await operation())) } catch { box.set(.failure(error)) }
        semaphore.signal()
    }
    guard semaphore.wait(timeout: .now() + timeout) == .success, let result = box.get() else {
        throw HelperError(code: BlockingAwaitTimeout.code, message: "\(what) timed out after \(timeout) s")
    }
    return try result.get()
}

/// Runs an async operation to completion from synchronous (non-cooperative) code.
@discardableResult
func blockingAwait<T>(_ operation: @escaping () async throws -> T) throws -> T {
    let semaphore = DispatchSemaphore(value: 0)
    var result: Result<T, Error>!
    Task.detached {
        do { result = .success(try await operation()) } catch { result = .failure(error) }
        semaphore.signal()
    }
    semaphore.wait()
    return try result.get()
}

@discardableResult
func blockingAwait<T>(_ operation: @escaping () async -> T) -> T {
    // Non-throwing overload.
    try! blockingAwait { () async throws -> T in await operation() }
}
