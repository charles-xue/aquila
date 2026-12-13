# Luna Translator Android Community Edition

[简体中文](README.md) · [Repository Home](../README.md)

Native Android (8.0+ / API 26+) self-hosted simultaneous interpreting client built with Kotlin 2.2, Jetpack Compose (Material 3), and native `AudioRecord` / `AudioTrack`. Reuses Luna's tested pure-Kotlin audio core (`Pcm16`, `FrameAssembler`, `LinearResampler`, `BoundedChunkQueue`, `RecoveringPcmWriter`, `AudioFocusPolicy`, `AudioStateMachine`, `PlaybackClock`, `PlaybackRate`, `MicrophoneServiceLifecycle`) with zero proprietary RTC, commercial login, or auto-updater dependencies.

## Features

- **Self-Hosted Workspace Protocol**: Connects directly to the community Go backend (`/api/config`, `/api/community/login`, `/api/consumer/ws/session`, `/ws/translate`). Defaults to `http://10.0.2.2:8088` for Android Emulator host loopback; remote workspaces require `https://` (enforced by both `network_security_config.xml` and `CommunityEndpointValidator`).
- **Multi-Provider Support**: Works with `Simulation` (zero permissions / zero API keys), **OpenAI Realtime (BYOK)**, **Luna**, and **Qwen LiveTranslate**.
- **Native Low-Latency Audio Bridge**: `AudioRecord` captures 16 kHz mono PCM16LE natively with stateful `LinearResampler` fallback from 48/44.1 kHz; `AudioTrack` streams translated speech via `BoundedChunkQueue` + `RecoveringPcmWriter`, backed by an Android 14+ `FOREGROUND_SERVICE_MICROPHONE` foreground service.

## Prebuilt APK

Releases published after the client-build workflow was added include the following (maintainers can backfill earlier releases from v0.3.0 on, the first with the Android client, via the workflow's manual run):

- `Luna-Translator-Community-Android-<tag>-debug.apk`
- `CLIENT-SHA256SUMS.txt` (checksums for the Android and macOS client assets)

Verify the download before installing (Linux: `sha256sum --ignore-missing -c CLIENT-SHA256SUMS.txt`; macOS: `grep Android CLIENT-SHA256SUMS.txt | shasum -a 256 -c -`, since the bundled `shasum` on macOS 13–15 lacks `--ignore-missing`).

The APK is **debug-signed** and meant for testing: it installs via `adb install` or by enabling "install unknown apps", but it is not a Play Store build. Each CI build is signed with the runner's throwaway debug key, so builds from different releases are **not** update-compatible: uninstall the previous version first (local settings are lost).

## Build & Run

Requirements: JDK 17+ (JDK 21 recommended) and Android SDK (`compileSdk = 36`).

```sh
# 1. Start the self-hosted Go backend from the repository root
./start.sh

# 2. Run JVM unit tests (audio core + community protocol)
cd android
./gradlew testDebugUnitTest

# 3. Build an installable Debug APK
./gradlew assembleDebug
# Output: android/app/build/outputs/apk/debug/app-debug.apk
```

Or open the `android/` directory directly in Android Studio and press **Run**:
- **Android Emulator**: Keep `http://10.0.2.2:8088`, enter your workspace password, select `Simulation`, and tap **Run Simulation Sample** to verify captions and playback without microphone permissions.
- **Physical Device**: Enter your self-hosted `https://` workspace URL, tap **Start Microphone**, and grant audio permission for live interpreting.

> Commercial release signing keystores, third-party sign-in SDKs, auto-updater feeds, and proprietary RTC modules are intentionally excluded.
