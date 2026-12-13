# Luna Translator macOS Community Edition

[简体中文](README.md) · [Repository Home](../README.md) · [IPC Protocol](PROTOCOL.md)

Native macOS 13+ self-hosted simultaneous interpreting client and audio/subtitle engine built with Swift 5.9, SwiftUI, CoreAudio, and ScreenCaptureKit — with zero third-party Swift package dependencies.

## Targets Included

| Target | Path | Purpose |
| :--- | :--- | :--- |
| **`LunaCommunityMac`** | `Sources/LunaCommunityMac/` + `Sources/LunaCommunityMacCore/` | Standalone native SwiftUI macOS client connecting directly to your self-hosted Go workspace (`http://localhost:8088` or a custom `https://` URL). Supports **Simulation / OpenAI Realtime BYOK / Luna / Qwen LiveTranslate**, **Microphone or ScreenCaptureKit System Audio capture**, an **always-on-top floating bilingual subtitle bar**, and translated speech playback. |
| **`LunaAudioHelper`** | `Sources/LunaAudioHelper/` + `Sources/LunaAudioCore/` | Standalone native macOS audio & overlay engine (AUHAL microphone capture, VoiceProcessingIO system AEC, ScreenCaptureKit system audio capture, floating bilingual subtitles, Dynamic Island pill, gapless TTS player, and binary Unix-socket IPC documented in [PROTOCOL.md](PROTOCOL.md)) reusable by custom desktop shells. |

## Prebuilt Binaries

Releases published after the client-build workflow was added include `Luna-Translator-Community-macOS-<tag>-universal.tar.gz` (arm64 + x86_64; contains `LunaCommunityMac`, `LunaAudioHelper`, `LICENSE`, `NOTICE`) and `CLIENT-SHA256SUMS.txt` (maintainers can backfill earlier releases from v0.3.0 on, the first with the macOS client, via the workflow's manual run).

```sh
TAG=v0.3.1  # the release you downloaded
# Linux: sha256sum --ignore-missing -c CLIENT-SHA256SUMS.txt
# macOS 13-15's shasum lacks --ignore-missing:
grep macOS CLIENT-SHA256SUMS.txt | shasum -a 256 -c -
tar -xzf "Luna-Translator-Community-macOS-${TAG}-universal.tar.gz"
```

The binaries are **unsigned and not notarized**, so Gatekeeper blocks them by default. Run `xattr -dr com.apple.quarantine <extracted folder>`, or open System Settings > Privacy & Security and click Open Anyway (right-click > Open no longer bypasses Gatekeeper on macOS 15+). Run the binaries from Terminal. Microphone and screen-recording permission prompts are attributed to the terminal app you launched them from.

## Quick Start (macOS 13+)

1. Start the self-hosted Go backend from the repository root (Simulation mode requires no API keys; see [Provider Configuration](../docs/providers.en.md) for `OPENAI_API_KEY` or `LUNA_API_KEY`):
   ```sh
   ./start.sh
   ```
   Note the workspace password printed by `./start.sh` (or `ADMIN_PASSWORD` in `.env`).

2. Launch the native macOS client:
   ```sh
   swift run --package-path macos LunaCommunityMac
   ```
   You can also open `macos/Package.swift` in Xcode and run the `LunaCommunityMac` scheme.

3. Connect to `http://localhost:8088` (remote hosts require `https://`) using your workspace password:
   - **Zero-permission dry run**: Choose `Simulation` and click **Run Simulation Sample** to verify end-to-end subtitles and audio playback without microphone or screen permissions.
   - **Live interpreting**:
     - Select **Mic** for live microphone interpreting;
     - Select **System Audio** to capture Zoom, Teams, YouTube, lectures, or livestreams directly via **ScreenCaptureKit** (no virtual audio driver required; `excludesCurrentProcessAudio` automatically prevents translated speech from feeding back into capture);
     - Toggle **Floating Subtitles** (`⌘⇧S`) for a draggable always-on-top bilingual or translation-only caption bar; press `⌘M` to mute/unmute translated playback.

## Permissions & Security

- **Microphone**: Prompted on first live microphone capture.
- **Screen & System Audio Recording**: Only requested when using **System Audio (ScreenCaptureKit)**. No video frames are transmitted.
- **Credentials**: Loopback `http://` is permitted only for `localhost` / `127.0.0.1` / `[::1]`; remote workspaces must use `https://`. Workspace passwords are cleared from memory right after login, and model API keys stay strictly on your Go backend.

## Using `LunaAudioHelper` Directly

```sh
# List macOS audio input/output devices and headphone detection status
swift run --package-path macos LunaAudioHelper list-devices

# Preview the native floating island / subtitle components
swift run --package-path macos LunaAudioHelper island-demo
```

## Build, Unit Tests & End-to-End Smoke Verification

```sh
# 1. Build both executables (LunaCommunityMac + LunaAudioHelper)
swift build --package-path macos

# 2. Run deterministic core and community client tests (local & headless CI)
swift test --package-path macos --filter 'LunaAudioCoreTests|LunaCommunityMacTests'

# 3. Run headless end-to-end smoke test against a live self-hosted Go backend
swift run --package-path macos LunaCommunityMac --smoke \
  --url http://localhost:8088 --password "<ADMIN_PASSWORD>"
```

> Note: `LunaAudioHelperTests` includes interactive AppKit host tests that require an unlocked desktop WindowServer session. Official commercial DMG signing, auto-updater feeds, and multi-region hosted account flows are intentionally excluded from this open-source package.
