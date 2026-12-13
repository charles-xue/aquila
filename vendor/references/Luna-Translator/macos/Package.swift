// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LunaTranslatorMac",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "LunaAudioCore", targets: ["LunaAudioCore"]),
        .library(name: "LunaCommunityMacCore", targets: ["LunaCommunityMacCore"]),
        .executable(name: "LunaAudioHelper", targets: ["LunaAudioHelper"]),
        .executable(name: "LunaCommunityMac", targets: ["LunaCommunityMac"]),
    ],
    targets: [
        // Pure, platform-free logic (framing, chunking, DSP, WAV, command parsing) — unit tested.
        .target(name: "LunaAudioCore"),
        // CoreAudio / ScreenCaptureKit / AVAudioEngine glue, the SwiftUI captions
        // island (accessory NSApplication in socket mode) + CLI entry point.
        .executableTarget(
            name: "LunaAudioHelper",
            dependencies: ["LunaAudioCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("NaturalLanguage"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Vision"),
            ]
        ),
        // Pure self-hosted workspace protocol and session models for the native macOS client.
        .target(
            name: "LunaCommunityMacCore",
            dependencies: ["LunaAudioCore"]
        ),
        // Self-hosted SwiftUI macOS client connecting to the community Go backend,
        // supporting Microphone + ScreenCaptureKit system audio and floating bilingual subtitles.
        .executableTarget(
            name: "LunaCommunityMac",
            dependencies: ["LunaAudioCore", "LunaCommunityMacCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("SwiftUI"),
            ]
        ),
        // Fixtures/ holds the cross-language contract JSON; tests read it through #filePath.
        .testTarget(name: "LunaAudioCoreTests", dependencies: ["LunaAudioCore"], exclude: ["Fixtures"]),
        // Needs an audio output device; skips itself when the engine cannot start.
        .testTarget(name: "LunaAudioHelperTests", dependencies: ["LunaAudioHelper"]),
        // Unit tests for the self-hosted macOS client protocol and state models.
        .testTarget(name: "LunaCommunityMacTests", dependencies: ["LunaCommunityMacCore"]),
    ]
)
