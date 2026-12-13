import Foundation

public struct MacLanguage: Identifiable, Hashable, Sendable {
    public let id: String

    public init(id: String) {
        self.id = id
    }

    public var label: String {
        Locale.current.localizedString(forLanguageCode: id) ?? id
    }
}

public enum MacAudioSource: String, CaseIterable, Identifiable, Sendable {
    case microphone
    case systemAudio

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .microphone: "Microphone"
        case .systemAudio: "System Audio (ScreenCaptureKit)"
        }
    }

    public var shortTitle: String {
        switch self {
        case .microphone: "Mic"
        case .systemAudio: "System Audio"
        }
    }
}

public enum MacSubtitleDisplay: String, CaseIterable, Identifiable, Sendable {
    case bilingual
    case translationOnly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .bilingual: "Bilingual"
        case .translationOnly: "Translation Only"
        }
    }
}

public enum MacCommunityError: LocalizedError, Equatable, Sendable {
    case invalidAddress
    case incompatibleServer
    case invalidResponse
    case server(String)
    case microphoneDenied
    case screenCaptureDenied
    case audioUnavailable
    case audioBacklog

    public var errorDescription: String? {
        switch self {
        case .invalidAddress:
            "Enter an HTTPS workspace address, or http://localhost:<port> for local self-hosting."
        case .incompatibleServer:
            "This server does not support the Luna community protocol (schema v1)."
        case .invalidResponse:
            "The workspace returned an unexpected response."
        case .server(let value):
            value
        case .microphoneDenied:
            "Microphone access was denied. Enable it in System Settings → Privacy & Security → Microphone."
        case .screenCaptureDenied:
            "System audio capture requires Screen & System Audio Recording permission in System Settings → Privacy & Security."
        case .audioUnavailable:
            "Audio is unavailable. Check your macOS input and output devices."
        case .audioBacklog:
            "The connection cannot keep up with audio capture."
        }
    }
}

public struct MacWorkspaceConfig: Decodable, Equatable, Sendable {
    public struct Provider: Decodable, Identifiable, Equatable, Sendable {
        public let id: String
        public let ready: Bool

        public init(id: String, ready: Bool) {
            self.id = id
            self.ready = ready
        }

        public var label: String {
            switch id {
            case "demo": "Simulation"
            case "luna": "Luna"
            case "openai": "OpenAI Realtime"
            case "gemini": "Gemini Live"
            case "aliyun": "Qwen LiveTranslate"
            default: id
            }
        }
    }

    public let community: Bool?
    public let eventSchemaVersion: Int?
    public let defaultProvider: String
    public let providers: [Provider]
    public let consumerSourceLanguages: [String]
    public let consumerTargetLanguages: [String]

    public init(
        community: Bool?,
        eventSchemaVersion: Int?,
        defaultProvider: String,
        providers: [Provider],
        consumerSourceLanguages: [String],
        consumerTargetLanguages: [String]
    ) {
        self.community = community
        self.eventSchemaVersion = eventSchemaVersion
        self.defaultProvider = defaultProvider
        self.providers = providers
        self.consumerSourceLanguages = consumerSourceLanguages
        self.consumerTargetLanguages = consumerTargetLanguages
    }

    public var readyProviders: [Provider] {
        providers.filter(\.ready)
    }

    public func preferredProviderID() -> String {
        let ready = readyProviders
        return ready.first { $0.id == defaultProvider }?.id ?? ready.first?.id ?? ""
    }

    public func initialLanguagePair() -> (source: String, target: String) {
        let source = consumerSourceLanguages.first ?? ""
        let target = consumerTargetLanguages.first { $0 != source } ?? ""
        return (source, target)
    }
}

public struct MacStreamTicket: Decodable, Equatable, Sendable {
    public let sessionId: String
    public let provider: String
    public let ticket: String
    public let eventSchemaVersion: Int
}

public struct MacStreamEvent: Decodable, Equatable, Sendable {
    public let type: String
    public let state: String?
    public let text: String?
    public let audio: Data?
    public let sampleRate: Int?
    public let error: String?

    public init(
        type: String,
        state: String? = nil,
        text: String? = nil,
        audio: Data? = nil,
        sampleRate: Int? = nil,
        error: String? = nil
    ) {
        self.type = type
        self.state = state
        self.text = text
        self.audio = audio
        self.sampleRate = sampleRate
        self.error = error
    }
}

public struct MacCaptionState: Equatable, Sendable {
    public var original: String
    public var translation: String
    public var audioSampleRate: Int?
    public var receivedAudioChunks: Int

    public init(
        original: String = "",
        translation: String = "",
        audioSampleRate: Int? = nil,
        receivedAudioChunks: Int = 0
    ) {
        self.original = original
        self.translation = translation
        self.audioSampleRate = audioSampleRate
        self.receivedAudioChunks = receivedAudioChunks
    }

    public enum Effect: Equatable, Sendable {
        case none
        case playAudio(Data, sampleRate: Int)
        case finished
        case error(String)
    }

    public mutating func apply(_ event: MacStreamEvent) throws -> Effect {
        switch event.type {
        case "source_done", "source_update":
            if let text = event.text { original = text }
            return .none
        case "translation_done", "translation_update":
            if let text = event.text { translation = text }
            return .none
        case "translation_delta":
            if let text = event.text { translation += text }
            return .none
        case "audio_config":
            audioSampleRate = event.sampleRate
            return .none
        case "audio":
            guard let pcm = event.audio, let rate = audioSampleRate else {
                throw MacCommunityError.invalidResponse
            }
            receivedAudioChunks += 1
            return .playAudio(pcm, sampleRate: rate)
        case "state" where event.state == "finished":
            return .finished
        case "error":
            return .error(event.error ?? MacCommunityError.invalidResponse.localizedDescription)
        default:
            return .none
        }
    }
}
