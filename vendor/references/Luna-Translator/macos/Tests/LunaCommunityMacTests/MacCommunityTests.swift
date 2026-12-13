import Foundation
import XCTest
@testable import LunaCommunityMacCore

final class MacCommunityTests: XCTestCase {
    func testEndpointValidatorAllowsLoopbackHTTPAndRemoteHTTPS() throws {
        XCTAssertEqual(try MacEndpointValidator.validate("http://localhost:8088").absoluteString, "http://localhost:8088")
        XCTAssertEqual(try MacEndpointValidator.validate("http://127.0.0.1:8088").absoluteString, "http://127.0.0.1:8088")
        XCTAssertEqual(try MacEndpointValidator.validate("http://[::1]:8088").absoluteString, "http://[::1]:8088")
        XCTAssertEqual(try MacEndpointValidator.validate("https://translate.example.com").absoluteString, "https://translate.example.com")
    }

    func testEndpointValidatorRejectsRemoteHTTPAndEmbeddedCredentials() {
        let withUserInfo = "https://" + "demoUser" + ":" + "demoPass" + "@translate.example.com"
        XCTAssertThrowsError(try MacEndpointValidator.validate("http://translate.example.com"))
        XCTAssertThrowsError(try MacEndpointValidator.validate(withUserInfo))
        XCTAssertThrowsError(try MacEndpointValidator.validate("https://translate.example.com?token=abc"))
        XCTAssertThrowsError(try MacEndpointValidator.validate("ftp://localhost:8088"))
        XCTAssertThrowsError(try MacEndpointValidator.validate("   "))
    }

    func testWebSocketURLUsesMatchingScheme() throws {
        let local = try MacEndpointValidator.validate("http://localhost:8088")
        XCTAssertEqual(try MacEndpointValidator.webSocketURL(for: local).absoluteString, "ws://localhost:8088/ws/translate")

        let remote = try MacEndpointValidator.validate("https://translate.example.com")
        XCTAssertEqual(try MacEndpointValidator.webSocketURL(for: remote).absoluteString, "wss://translate.example.com/ws/translate")
    }

    func testWorkspaceConfigSelectsReadyDefaultProviderAndDistinctLanguagePair() {
        let config = MacWorkspaceConfig(
            community: true,
            eventSchemaVersion: 1,
            defaultProvider: "openai",
            providers: [
                .init(id: "demo", ready: true),
                .init(id: "openai", ready: true),
                .init(id: "luna", ready: false),
            ],
            consumerSourceLanguages: ["zh", "en"],
            consumerTargetLanguages: ["zh", "en", "ja"]
        )
        XCTAssertEqual(config.preferredProviderID(), "openai")
        XCTAssertEqual(config.providers[1].label, "OpenAI Realtime")
        let pair = config.initialLanguagePair()
        XCTAssertEqual(pair.source, "zh")
        XCTAssertEqual(pair.target, "en")
    }

    func testCaptionStateAppliesTranscriptAudioAndFinishEvents() throws {
        var state = MacCaptionState()
        XCTAssertEqual(try state.apply(.init(type: "source_update", state: nil, text: "你好", audio: nil, sampleRate: nil, error: nil)), .none)
        XCTAssertEqual(try state.apply(.init(type: "translation_delta", state: nil, text: "Hello", audio: nil, sampleRate: nil, error: nil)), .none)
        XCTAssertEqual(try state.apply(.init(type: "translation_delta", state: nil, text: " world", audio: nil, sampleRate: nil, error: nil)), .none)
        XCTAssertEqual(state.original, "你好")
        XCTAssertEqual(state.translation, "Hello world")

        let samplePCM = Data([0x01, 0x02, 0x03, 0x04])
        // Audio before audio_config must be rejected.
        XCTAssertThrowsError(try state.apply(.init(type: "audio", state: nil, text: nil, audio: samplePCM, sampleRate: nil, error: nil)))

        XCTAssertEqual(try state.apply(.init(type: "audio_config", state: nil, text: nil, audio: nil, sampleRate: 24000, error: nil)), .none)
        XCTAssertEqual(
            try state.apply(.init(type: "audio", state: nil, text: nil, audio: samplePCM, sampleRate: nil, error: nil)),
            .playAudio(samplePCM, sampleRate: 24000)
        )
        XCTAssertEqual(state.receivedAudioChunks, 1)
        XCTAssertEqual(try state.apply(.init(type: "state", state: "finished", text: nil, audio: nil, sampleRate: nil, error: nil)), .finished)
    }
}
