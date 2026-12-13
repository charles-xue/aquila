# Full-Scenario Simultaneous Interpreting Roadmap

English · [简体中文](roadmap.zh-CN.md)

**Luna Translator** (*Luna 同传*) is evolving into a **model-agnostic, full-scenario simultaneous interpreting platform**: one streaming Go relay (`/ws/translate`) and unified protocol powering real-time speech-to-speech translation, live bilingual captions, and translated voice playback across **meetings, bidirectional calls, OBS livestreams, 1-to-N lectures, face-to-face conversations, and post-session workflows**.

> **How this roadmap is prioritized**
> - **`P0` (Near-term core)**: Directly unlocks everyday simultaneous interpreting reliability, model flexibility, and cross-platform reach.
> - **`P1` (Mid-term full-scenario expansion)**: Extends Luna across high-demand multi-party, broadcast, mobile, and post-meeting workflows.
> - **`P2` (Long-term ecosystem)**: Vertical and specialized real-time interpreting workflows.
> - Want to contribute? Every planned item links to a public GitHub issue labeled `help wanted`.

---

## Shipped Foundation (`v0.3.0–v0.3.3`)

| Layer | Shipped Capabilities |
| --- | --- |
| **Streaming Relay, Benchmarks & Deployment** | Go WebSocket relay (`/ws/translate`), **OpenAI Realtime API (BYOK)**, **Google Gemini Live API (BYOK)** ([#64](https://github.com/VUILabsAI/Luna-Translator/pull/64)), Luna Public API, Alibaba Model Studio (ASR / LiveTranslate / Embedding), crash-free **OBS `/overlay` Browser Source** ([#75](https://github.com/VUILabsAI/Luna-Translator/pull/75)), hardened pre-auth session-slot security ([#81](https://github.com/VUILabsAI/Luna-Translator/pull/81)), **Open `FLEURS`/`RealSI` (`xCOMET` · `MetricX-24`) Benchmark Suite & CLI** ([#93](https://github.com/VUILabsAI/Luna-Translator/pull/93), [#94](https://github.com/VUILabsAI/Luna-Translator/pull/94), [#97](https://github.com/VUILabsAI/Luna-Translator/pull/97)), 60-second Docker Compose (`./start.sh`), and public multi-arch (`linux/amd64`, `linux/arm64`) GHCR container images (`compose.images.yaml`). |
| **Multi-Platform Community Clients** | **Web** (solo interpreting, ZH↔EN turn-taking, keyboard shortcuts, live TTS speed `0.75x–1.5x`, saved session keyword search & timestamp seek, **SRT / WebVTT export**, background-tab auto-pause, 5s mic silence warning, trailing zero-PCM stop flush, replay & revocable sharing), **iOS** (SwiftUI), **macOS** (`LunaCommunityMac` + ScreenCaptureKit zero-driver system-audio capture + customizable always-on-top bilingual floating subtitles), and **Android** (Kotlin + Jetpack Compose + foreground audio service). |

---

## 1. Model & Streaming Core

| Priority | Scenario / Module | Capabilities & Open-Source Deliverables | Demand Source | Tracking Issue | Status |
| --- | --- | --- | --- | --- | --- |
| **P0** | **Multi-model BYOK adapters** | **Google Gemini Live API** realtime adapter (`backend/providers/gemini/` — shipped via [#64](https://github.com/VUILabsAI/Luna-Translator/pull/64)); continue standardizing the `ModelProvider` interface + custom Realtime API base configuration. | Community BYOK requests; ecosystem demand for provider-agnostic custom Realtime APIs. | [#41](https://github.com/VUILabsAI/Luna-Translator/issues/41) | **Shipped** ([#64](https://github.com/VUILabsAI/Luna-Translator/pull/64)) |
| **P0** | **Fully local / offline interpreting pipeline** | Pluggable local pipeline: **Whisper / SenseVoice (ASR) → local LLM / NMT (Ollama / vLLM) → Kokoro / Piper (TTS)** for privacy-first, zero-cloud deployments. | Strong privacy & self-hosted offline demand across open-source live-translation communities. | [#46](https://github.com/VUILabsAI/Luna-Translator/issues/46) | Community active |
| **P0** | **Streaming stability, VAD & latency telemetry** | Pluggable **TEN VAD / Silero VAD** (fix missed short utterances), anti-flicker & anti-repeat subtitle stabilization, strict translation-only LLM guardrails, and E2E first-token/first-audio latency telemetry (OpenTelemetry hooks). | Recurring live-interpreting pain points: short-utterance VAD misses, flickering/duplicate captions, LLM conversational drift, and latency profiling. | [#55](https://github.com/VUILabsAI/Luna-Translator/issues/55) | Planned (`help wanted`) |
| **P1** | **Language expansion & Auto-LID** | Expand Cantonese, Southeast Asian, and European language support; add automatic source language detection (Auto-LID) for hands-free bilingual switching. | Community language requests (`#3`, `#25`) and two-way meeting usability feedback. | [#3](https://github.com/VUILabsAI/Luna-Translator/issues/3), [#25](https://github.com/VUILabsAI/Luna-Translator/issues/25), [#58](https://github.com/VUILabsAI/Luna-Translator/issues/58) | Planned |
| **P1** | **Speaker voice preservation & voice cloning** | Expose optional speaker-voice preservation for compatible APIs (including Luna API) and define a pluggable streaming adapter for open-source zero-shot voice-cloning TTS runtimes (CosyVoice / F5-TTS / Chatterbox). | Growing user expectation for natural "one voice, every language" speech-to-speech output. | [#60](https://github.com/VUILabsAI/Luna-Translator/issues/60) | Planned (`help wanted`) |

---

## 2. Meetings, Hybrid Rooms & Call Interpreting

| Priority | Scenario / Module | Capabilities & Open-Source Deliverables | Demand Source | Tracking Issue | Status |
| --- | --- | --- | --- | --- | --- |
| **P0** | **Virtual microphone & bidirectional call interpreting** | Route translated speech into **Zoom, Microsoft Teams, Google Meet, Tencent Meeting, and Feishu** via **BlackHole (macOS) / VB-CABLE (Windows) / PipeWire (Linux)**, plus built-in audio source diagnostics. | Cross-border remote call demand and frequent meeting-app audio-capture troubleshooting across desktop translators. | [#49](https://github.com/VUILabsAI/Luna-Translator/issues/49) | Planned (`help wanted`) |
| **P1** | **Real-time speaker diarization** | Streaming speaker-change detection and color-coded speaker tags in live bilingual captions and saved meeting transcripts. | Multi-participant meeting readability and accurate attribution for follow-up notes. | [#59](https://github.com/VUILabsAI/Luna-Translator/issues/59) | Planned (`help wanted`) |
| **P1** | **Hybrid-meeting echo & duplicate suppression** | Cross-channel deduplication between system audio and local microphone so in-room speakers captured by both paths are never translated twice. | Real-world hybrid conference room feedback (online + in-room participants). | [#51](https://github.com/VUILabsAI/Luna-Translator/issues/51) | Planned (`help wanted`) |
| **P2** | **In-meeting reply teleprompter** | Context-aware short response suggestions in the target language to help non-native speakers respond faster during live international calls. | Emerging real-time meeting co-pilot workflows in the live-captions ecosystem. | [Discussions / Issues](https://github.com/VUILabsAI/Luna-Translator/issues) | Exploring |

---

## 3. OBS Livestreaming & Media

| Priority | Scenario / Module | Capabilities & Open-Source Deliverables | Demand Source | Tracking Issue | Status |
| --- | --- | --- | --- | --- | --- |
| **P0** | **Crash-free OBS Browser Source caption overlay** | Ready-to-run `/overlay` transparent bilingual caption route + read-only `/ws/overlay` broadcast hub (customizable font, size, background, language filter, `?demo=1` preview) running **out-of-process** via the Go relay — never crashes OBS like native C++ plugins. | High demand for live-stream bilingual subtitles paired with widespread crash issues in native OBS C++ translation plugins. | [#45](https://github.com/VUILabsAI/Luna-Translator/issues/45) | **Shipped** ([Setup guide](../solutions/livestream/README.en.md)) |
| **P1** | **OBS independent translated audio track** | Out-of-process virtual audio track routing so streamers on Twitch, YouTube Live, and Bilibili can broadcast original audio and translated speech on separate tracks. | Cross-language livestreaming and multi-track broadcast workflows. | [#61](https://github.com/VUILabsAI/Luna-Translator/issues/61) | Planned (`help wanted`) |
| **P2** | **Game voice overlay & media file batch interpreting** | Low-overhead borderless subtitle bar for multiplayer games, plus local audio/video file import to generate bilingual captions and dubbed tracks. | Gamers, podcast/video creators, and post-production localization users. | [#51](https://github.com/VUILabsAI/Luna-Translator/issues/51) | Planned (`help wanted`) |

---

## 4. Lectures, 1-to-N Conferences & Face-to-Face

| Priority | Scenario / Module | Capabilities & Open-Source Deliverables | Demand Source | Tracking Issue | Status |
| --- | --- | --- | --- | --- | --- |
| **P1** | **1-to-N multi-language room broadcast (QR join)** | Presenter starts a single interpreting room and displays a QR code / URL; audience members join in any mobile or desktop browser with zero install and pick their own target language for captions and audio. | International classes, university lectures, town halls, and live conferences (`solutions/classroom/`). | [#57](https://github.com/VUILabsAI/Luna-Translator/issues/57) | Planned (`help wanted`) |
| **P1** | **Face-to-face split-screen turn-taking mode** | Flipped top/bottom split-screen bilingual conversation view across Web, iOS, and Android with Auto-LID and optional dual-earbud Bluetooth routing. | Proven top mobile interpreting scenario (travel, reception, healthcare, 1-on-1 onsite talks). | [#58](https://github.com/VUILabsAI/Luna-Translator/issues/58) | Planned (`help wanted`) |

---

## 5. In-Session Refinement & Post-Session Knowledge

| Priority | Scenario / Module | Capabilities & Open-Source Deliverables | Demand Source | Tracking Issue | Status |
| --- | --- | --- | --- | --- | --- |
| **P0** | **Standard subtitle export (`.srt` / `.vtt` / `.md`)** | One-click export of saved interpreting sessions into timestamped bilingual/single-language SRT and WebVTT files (**shipped** via [#92](https://github.com/VUILabsAI/Luna-Translator/pull/92), closing [#42](https://github.com/VUILabsAI/Luna-Translator/issues/42)). | Community export requests (`#2`, `#42`) for video editors and note-taking workflows. | [#42](https://github.com/VUILabsAI/Luna-Translator/issues/42) | **Shipped** ([#92](https://github.com/VUILabsAI/Luna-Translator/pull/92)) |
| **P0** | **In-session glossary & live term correction** | Custom hotwords / domain glossary loading plus one-click live correction of misrecognized names and technical terms with retroactive caption updates. | Domain-specific accuracy pain points in engineering, medical, and finance meetings. | [#51](https://github.com/VUILabsAI/Luna-Translator/issues/51) | Planned (`help wanted`) |
| **P1** | **AI meeting notes, quote linking & 2nd-pass refinement** | Reliable local audio archiving (no lost recordings), structured summaries/action items linked directly to bilingual source quotes and sentence-level audio playback, plus background 2nd-pass subtitle refinement. | End-to-end meeting workflow closure ("understand live, verify & archive accurately"). | [#50](https://github.com/VUILabsAI/Luna-Translator/issues/50), [#51](https://github.com/VUILabsAI/Luna-Translator/issues/51) | Planned (`help wanted`) |

---

## 6. Cross-Platform Clients, Offline Fallback & Distribution

| Priority | Scenario / Module | Capabilities & Open-Source Deliverables | Demand Source | Tracking Issue | Status |
| --- | --- | --- | --- | --- | --- |
| **P0** | **Chrome Extension client (`chrome.tabCapture`)** | Manifest V3 Chrome/Edge/Brave extension capturing active tab audio via `chrome.tabCapture` + Offscreen `AudioWorklet` (zero virtual drivers), rendering draggable Shadow DOM bilingual captions on YouTube, Google Meet, Zoom Web, courses & livestreams with optional translated TTS playback/ducking. | Cross-platform (Windows / macOS / Linux / ChromeOS) zero-install browser interpreting demand for web meetings, videos, and livestreams. | [#77](https://github.com/VUILabsAI/Luna-Translator/issues/77) | Planned (`help wanted`) |
| **P0** | **Windows & Linux desktop clients** | Native desktop capture via **WASAPI Loopback (Windows)** and **PipeWire / PulseAudio (Linux)** with audio source diagnostics, translucent always-on-top bilingual floating subtitles, and multi-desktop follow. | Parity with `macos/` for Windows/Linux desktop users joining meetings, streams, and courses. | [#56](https://github.com/VUILabsAI/Luna-Translator/issues/56) | Planned (`help wanted`) |
| **P1** | **Weak-network on-device fallback captions** | Automatic local ASR fallback (e.g., Apple Speech / MLX on macOS, on-device Android models) when cloud connectivity drops so live source captions never stall. | Mobile, conference Wi-Fi, and unstable network reliability feedback. | [#51](https://github.com/VUILabsAI/Luna-Translator/issues/51) | Planned (`help wanted`) |
| **P1** | **Open distribution packages** | Automated GitHub Release Android APK & macOS Universal builds with `CLIENT-SHA256SUMS.txt` (**Part 1 shipped** via [#76](https://github.com/VUILabsAI/Luna-Translator/pull/76)), **Homebrew Cask** for macOS, and **F-Droid-ready** open-dependency builds for Android. | Lowering adoption friction for users without Xcode/Android Studio toolchains; high community demand for open package managers. | [#62](https://github.com/VUILabsAI/Luna-Translator/issues/62) | In progress (Part 1 shipped via [#76](https://github.com/VUILabsAI/Luna-Translator/pull/76)) |

---

## Contributing to the Roadmap

1. Browse the open [`help wanted`](https://github.com/VUILabsAI/Luna-Translator/issues?q=is%3Aissue+is%3Aopen+label%3A%22help+wanted%22) issues above and comment to claim one or discuss design trade-offs.
2. See [CONTRIBUTING.md](../CONTRIBUTING.md), [Architecture](architecture.md), [Model Providers](providers.en.md), and [Streaming Architecture & Latency Guide](engineering-streaming.md) before opening a PR.
3. Have a new simultaneous interpreting scenario? [Open an issue](https://github.com/VUILabsAI/Luna-Translator/issues/new) with your audio topology, target platforms, and latency expectations.
