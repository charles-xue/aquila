import Foundation
import LunaCommunityMacCore
import SwiftUI

@MainActor
final class MacWorkspace: ObservableObject {
    enum Phase: Equatable {
        case disconnected, connecting, ready, starting, streaming, finishing
    }

    @Published var address = "http://localhost:8088"
    @Published var password = ""
    @Published var source = "zh"
    @Published var target = "en"
    @Published var provider = ""
    @Published var audioSource: MacAudioSource = .microphone
    @Published var subtitleDisplay: MacSubtitleDisplay = .bilingual {
        didSet { syncFloatingOverlay() }
    }
    @Published var floatingSubtitlesEnabled = false {
        didSet {
            if floatingSubtitlesEnabled {
                overlay.show()
                syncFloatingOverlay()
            } else {
                overlay.hide()
            }
        }
    }
    @Published var muted = false {
        didSet { audio?.setMuted(muted) }
    }

    @Published private(set) var config: MacWorkspaceConfig?
    @Published private(set) var phase: Phase = .disconnected
    @Published private(set) var original = ""
    @Published private(set) var translation = ""
    @Published private(set) var receivedAudioChunks = 0
    @Published private(set) var runningSample = false
    @Published private(set) var finished = false
    @Published private(set) var error: String?

    private var api: MacCommunityAPI?
    private var token: String?
    private var task: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?
    private var capture: AsyncThrowingStream<Data, Error>.Continuation?
    private var audio: MacAudioEngine?
    private let overlay = FloatingSubtitlePanelController()

    var busy: Bool {
        phase == .starting || phase == .streaming || phase == .finishing
    }

    var canStart: Bool {
        phase == .ready && !provider.isEmpty && source != target
    }

    func connect() {
        guard phase == .disconnected else { return }
        error = nil
        phase = .connecting
        task = Task {
            do {
                let api = try MacCommunityAPI(address: address)
                do {
                    let (config, token) = try await api.connect(password: password)
                    try Task.checkCancellation()
                    self.api = api
                    self.token = token
                    self.config = config
                    self.provider = config.preferredProviderID()
                    let pair = config.initialLanguagePair()
                    self.source = pair.source
                    self.target = pair.target
                    self.password = ""
                    self.phase = .ready
                } catch {
                    api.close()
                    throw error
                }
            } catch {
                if !Task.isCancelled {
                    self.error = error.localizedDescription
                }
                self.phase = .disconnected
            }
            self.task = nil
        }
    }

    func disconnect() {
        guard phase == .ready else { return }
        api?.close()
        api = nil
        token = nil
        config = nil
        original = ""
        translation = ""
        receivedAudioChunks = 0
        finished = false
        error = nil
        phase = .disconnected
        syncFloatingOverlay()
    }

    func setSource(_ value: String) {
        source = value
        if target == value {
            target = config?.consumerTargetLanguages.first { $0 != value } ?? ""
        }
    }

    func toggleMute() {
        muted.toggle()
    }

    func toggleFloatingSubtitles() {
        floatingSubtitlesEnabled.toggle()
    }

    func openScreenRecordingSettings() {
        MacAudioEngine.requestScreenCapturePermission()
    }

    func start(sample: Bool = false) {
        guard canStart, let api, let token, !sample || provider == "demo" else { return }
        phase = .starting
        runningSample = sample
        error = nil
        original = ""
        translation = ""
        receivedAudioChunks = 0
        finished = false
        syncFloatingOverlay()

        let selectedProvider = provider
        let selectedSource = source
        let selectedTarget = target
        let selectedAudioSource = audioSource

        task = Task {
            defer {
                let activeAudio = self.audio
                self.audio = nil
                self.socket?.cancel(with: .normalClosure, reason: nil)
                self.socket = nil
                self.capture?.finish()
                self.capture = nil
                self.runningSample = false
                self.phase = .ready
                self.task = nil
                self.syncFloatingOverlay()
                if let activeAudio {
                    Task { await activeAudio.close() }
                }
            }

            do {
                let ticket = try await api.prepare(provider: selectedProvider, token: token)
                try Task.checkCancellation()
                let socket = try api.stream()
                self.socket = socket

                let startFrame = MacStartFrame(
                    sessionId: ticket.sessionId,
                    ticket: ticket.ticket,
                    provider: selectedProvider,
                    sourceLanguage: selectedSource,
                    targetLanguages: [selectedTarget]
                )
                try await MacCommunityAPI.sendJSON(startFrame, through: socket)
                let firstEvent = try await MacCommunityAPI.nextEvent(from: socket)
                if firstEvent.type == "error" {
                    throw MacCommunityError.server(firstEvent.error ?? "Session start failed")
                }
                guard firstEvent.type == "session_started" else {
                    throw MacCommunityError.invalidResponse
                }

                let audio = MacAudioEngine()
                audio.setMuted(muted)
                self.audio = audio

                let (chunks, continuation) = AsyncThrowingStream<Data, Error>.makeStream(
                    bufferingPolicy: .bufferingOldest(32)
                )
                if !sample {
                    self.capture = continuation
                }
                try await audio.start(
                    source: sample ? nil : selectedAudioSource,
                    continuation: sample ? nil : continuation
                )
                phase = .streaming
                syncFloatingOverlay()

                try await withThrowingTaskGroup(of: Bool.self) { group in
                    group.addTask { [self] in
                        if sample {
                            let silence = Data(repeating: 0, count: 3200)
                            for _ in 0..<12 {
                                try Task.checkCancellation()
                                try await socket.send(.data(silence))
                                try await Task.sleep(for: .milliseconds(100))
                            }
                            await MainActor.run {
                                if self.phase == .streaming {
                                    self.phase = .finishing
                                }
                            }
                        } else {
                            for try await chunk in chunks {
                                try await socket.send(.data(chunk))
                            }
                        }
                        try await MacCommunityAPI.sendJSON(["type": "stop"], through: socket)
                        return false
                    }
                    group.addTask { [self] in
                        try await self.receiveLoop(from: socket, audio: audio)
                        return true
                    }
                    do {
                        while let receiverFinished = try await group.next(), !receiverFinished {}
                    } catch {
                        socket.cancel(with: .goingAway, reason: nil)
                        throw error
                    }
                    group.cancelAll()
                }
                await audio.drain()
                finished = true
            } catch {
                if !Task.isCancelled {
                    self.error = error.localizedDescription
                }
            }
        }
    }

    func stop() {
        guard phase == .streaming, let capture else { return }
        phase = .finishing
        let activeAudio = audio
        Task {
            await activeAudio?.stopCapture()
            capture.finish()
        }
    }

    func cancel() {
        guard busy || phase == .connecting else { return }
        let activeAudio = audio
        let activeCapture = capture
        socket?.cancel(with: .goingAway, reason: nil)
        task?.cancel()
        Task {
            await activeAudio?.stopCapture()
            activeCapture?.finish()
        }
    }

    private func receiveLoop(from socket: URLSessionWebSocketTask, audio: MacAudioEngine) async throws {
        var captions = MacCaptionState()
        while !Task.isCancelled {
            let event = try await MacCommunityAPI.nextEvent(from: socket)
            let effect = try captions.apply(event)
            original = captions.original
            translation = captions.translation
            receivedAudioChunks = captions.receivedAudioChunks
            syncFloatingOverlay()

            switch effect {
            case .none:
                break
            case .playAudio(let pcm, let sampleRate):
                try audio.play(pcm, sampleRate: sampleRate)
            case .finished:
                return
            case .error(let msg):
                throw MacCommunityError.server(msg)
            }
        }
        throw CancellationError()
    }

    private func syncFloatingOverlay() {
        overlay.update(
            original: original,
            translation: translation,
            displayMode: subtitleDisplay,
            isStreaming: phase == .streaming || phase == .finishing
        )
    }
}
