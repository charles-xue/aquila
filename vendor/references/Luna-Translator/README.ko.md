<p align="center">
  <img src="docs/assets/luna-logo-rounded.svg" alt="Luna Translator" width="88" />
</p>

<h1 align="center">Luna Translator</h1>

<p align="center"><strong>세계에서 가장 빠른 실시간 동시통역 제품을 목표로 — 가장 빠르고, 가장 정확하며, 실전 시나리오에 최적화된 동시통역 제품 및 오픈소스 솔루션</strong>(VUI Labs / Luna Translator). Web·iOS·macOS·Android 실시간 이중 언어 자막과 번역 음성을 제공하며 <a href="benchmarks/README.md">FLEURS / RealSI(xCOMET·MetricX-24) 공개 벤치마크</a>를 지원합니다.</p>

<!-- rankings:hero:start -->
<!-- scripts/readme-badges.mjs로 생성했습니다. docs/rankings.json을 수정한 뒤 다시 실행하세요. -->
<p align="center">
  <a href="https://trendshift.io/repositories/379533#achievements"><img src="https://trendshift.io/api/badge/trendshift/repositories/379533/daily?language=TypeScript" alt="Trendshift 공식 기록 · TypeScript 일간 순위" width="260" /></a>
  <br />
  <sub><a href="#순위-기록">16개 GitHub 토픽 순위 1위 · 전체 순위 기록 보기 →</a></sub>
</p>
<!-- rankings:hero:end -->

<p align="center">
  <a href="https://simultrans.vuilabs.ai/welcome/en/?utm_source=github"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/cta-welcome-ko-dark.svg" /><img src="docs/assets/badges/cta-welcome-ko.svg" alt="공식 웹사이트 →" height="40" /></picture></a>&nbsp;
  <a href="https://apps.apple.com/us/app/luna-translator/id6806330215"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/cta-appstore-ko-dark.svg" /><img src="docs/assets/badges/cta-appstore-ko.svg" alt="App Store에서 iOS 앱 다운로드" height="40" /></picture></a>&nbsp;
  <a href="https://simultrans.lunalabs.cn/api/downloads/macos/latest"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/cta-macos-ko-dark.svg" /><img src="docs/assets/badges/cta-macos-ko.svg" alt="macOS DMG 다운로드" height="40" /></picture></a>&nbsp;
  <a href="https://simultrans.lunalabs.cn/api/downloads/android/latest"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/cta-android-ko-dark.svg" /><img src="docs/assets/badges/cta-android-ko.svg" alt="Android APK 다운로드" height="40" /></picture></a>&nbsp;
  <a href="#설치-및-빠른-시작"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/cta-docker-ko-dark.svg" /><img src="docs/assets/badges/cta-docker-ko.svg" alt="Docker 셀프 호스팅" height="40" /></picture></a>
</p>

<p align="center">
  <a href="https://simultrans.vuilabs.ai/welcome/en/?utm_source=github">글로벌 공식 사이트 (vuilabs.ai)</a> · <a href="https://simultrans.lunalabs.cn/welcome/?lang=zh-CN&amp;utm_source=github">중국 공식 사이트 (lunalabs.cn)</a> · <strong>iOS</strong> (<a href="https://apps.apple.com/us/app/luna-translator/id6806330215">미국</a> · <a href="https://apps.apple.com/hk/app/luna-%E5%90%8C%E5%82%B3/id6806330215">홍콩</a> · <a href="https://apps.apple.com/cn/app/luna%E5%90%8C%E4%BC%A0/id6806330215">중국 본토</a>)<br />
  <a href="https://github.com/VUILabsAI/Luna-Translator/releases/latest">Releases (v0.3.3)</a> · <a href="benchmarks/README.md">Benchmarks</a> · <a href="https://github.com/VUILabsAI/Luna-Translator/discussions/95">Discussions</a> · <a href="solutions/classroom/translation-en.wav?raw=true">번역 음성</a> · <a href="examples/quickstart/README.en.md">Go API</a><br />
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · <a href="README.ja.md">日本語</a> · 한국어 · <a href="README.de.md">Deutsch</a>
</p>

## 말하고, 번역하고, 듣기

*In Real-time, one voice, every language.*

다른 언어로 진행되는 강의를 듣거나, 여러 언어를 쓰는 청중에게 발표하거나, 대면 대화에서 번갈아 말할 때 쓸 수 있습니다. 원문 자막, 번역문, 번역 음성을 제공하며 세션을 저장해 다시 듣거나 공유할 수 있습니다.

이 저장소에는 자체 호스팅할 수 있는 웹 프런트엔드와 Go 백엔드, SwiftUI 기반 iOS·macOS 커뮤니티 앱(macOS는 ScreenCaptureKit 시스템 오디오 캡처 및 플로팅 이중 언어 자막 지원), Jetpack Compose 기반 Android 커뮤니티 앱이 포함됩니다. 음성 인식과 번역은 설정한 외부 서비스(OpenAI Realtime API BYOK / Google Gemini Live API BYOK / Luna API / Model Studio)를 사용하므로 로컬 GPU가 필요하지 않습니다. 웹 커뮤니티 에디션의 인터페이스는 중국어 간체, 영어, 독일어를 지원합니다.

> [!TIP]
> **Docker나 API 키 설정 없이 바로 사용해 보고 싶다면** 공식 앱 — **iOS App Store** ([미국](https://apps.apple.com/us/app/luna-translator/id6806330215) · [홍콩](https://apps.apple.com/hk/app/luna-%E5%90%8C%E5%82%B3/id6806330215) · [중국 본토](https://apps.apple.com/cn/app/luna%E5%90%8C%E4%BC%A0/id6806330215)) · [**macOS DMG**](https://simultrans.lunalabs.cn/api/downloads/macos/latest) · [**Android APK**](https://simultrans.lunalabs.cn/api/downloads/android/latest) — 또는 [**공식 웹사이트(vuilabs.ai)**](https://simultrans.vuilabs.ai/welcome/en/?utm_source=github)에서 바로 시작해 보세요. 자체 호스팅은 아래 가이드를 참고하세요.

## 설치 및 빠른 시작

[Docker Compose](https://docs.docker.com/compose/install/)를 설치한 뒤 다음 명령으로 시작합니다. [릴리스](https://github.com/VUILabsAI/Luna-Translator/releases/latest)에서 배포 파일을 받아도 됩니다.

```sh
git clone https://github.com/VUILabsAI/Luna-Translator.git
cd Luna-Translator
# 사전 빌드된 다중 아키텍처 GHCR 이미지로 빠르게 시작:
docker compose -f compose.yaml -f compose.images.yaml up -d
# 또는 소스에서 직접 빌드: sh ./start.sh
```

Windows PowerShell에서는 저장소 루트에서 `./start.ps1`을 실행하세요. 시작이 끝나면 <http://localhost:8088>을 열고 시작 시 출력된 워크스페이스 비밀번호로 로그인합니다.

기본 시뮬레이션 모드에서는 API 키 없이 정해진 예제 자막, 기록, 공유 기능을 체험할 수 있습니다. 실제 번역을 사용하려면 `.env.example`을 `.env`로 복사하고 `DEMO_MODE=false`와 최우선 추천 **`LUNA_API_KEY`**([Luna 공개 API](https://simultrans.lunalabs.cn/api-docs): 가입 시 약 10분 무료 동시통역 크레딧 제공, 14개 입력 언어 / 19개 출력 언어, 광둥어 음성·용어 핫워드·VAD 지원) 또는 `OPENAI_API_KEY` / `GEMINI_API_KEY`를 설정한 뒤 다시 시작하세요. 자세한 내용은 [배포 안내](docs/deployment.md)와 [공급자 설정(영어)](docs/providers.en.md)을 참고하세요. 다중 API 비교 벤치마크 및 평가 데이터셋 기여는 [Issue #90](https://github.com/VUILabsAI/Luna-Translator/issues/90)에서 참여할 수 있습니다.

API만 테스트하려면 [Go API 빠른 시작(영어)](examples/quickstart/README.en.md)을 참고하세요. 이 예제는 중국 본토 v3 API에 `X-API-Key`로 연결합니다. 자체 호스팅 에디션의 Luna 연결에는 Bearer 인증을 사용합니다.

## 데모 및 다운로드

| 항목 | 링크 |
|---|---|
| 커뮤니티 에디션 | [웹 데모(MP4)](docs/assets/community-web-demo.mp4?raw=true) · [iOS 소스(영어)](ios/README.en.md) · [macOS 소스(영어)](macos/README.en.md) · [Android 소스(영어)](android/README.en.md) |
| 실제 번역 예제 | [중국어 원본 음성](solutions/classroom/sample-zh.wav?raw=true) · [영어 번역 음성](solutions/classroom/translation-en.wav?raw=true) · [영어 번역문](solutions/classroom/translation-en.txt) |
| 공식 서비스 | [글로벌 공식 사이트 (vuilabs.ai)](https://simultrans.vuilabs.ai/welcome/en/?utm_source=github) · [중국 공식 사이트 (lunalabs.cn)](https://simultrans.lunalabs.cn/welcome/?lang=zh-CN&utm_source=github) · iOS App Store ([미국](https://apps.apple.com/us/app/luna-translator/id6806330215) · [홍콩](https://apps.apple.com/hk/app/luna-%E5%90%8C%E5%82%B3/id6806330215) · [중국 본토](https://apps.apple.com/cn/app/luna%E5%90%8C%E4%BC%A0/id6806330215)) · [iPhone 실기기 데모(MP4)](docs/assets/official-ios-live-demo.mp4?raw=true) |
| 중국 본토용 공식 앱 | [Android APK](https://simultrans.lunalabs.cn/api/downloads/android/latest) · [macOS DMG](https://simultrans.lunalabs.cn/api/downloads/macos/latest) |

## 로드맵

동시통역 모델과 Go 스트리밍 릴레이(`/ws/translate`)를 중심으로 전 시나리오 오픈소스 동시통역 플랫폼으로 확장하고 있습니다. 우선순위·수요 근거·전체 추적 이슈는 [Full-Scenario Roadmap(영어)](docs/roadmap.md)을 참고하세요.

| 우선순위 | 시나리오 / 영역 | 현황 및 계획 | 추적 이슈 |
|---|---|---|---|
| **출시됨** | Web·iOS·macOS·Android·OBS &amp; Benchmarks | 전 플랫폼 커뮤니티 에디션(macOS 시스템 오디오 캡처·플로팅 자막, Android Compose 앱), OBS `/overlay`, SRT/WebVTT 내보내기([#92](https://github.com/VUILabsAI/Luna-Translator/pull/92)), 기록 키워드 검색·타임스탬프 이동([#89](https://github.com/VUILabsAI/Luna-Translator/pull/89)), 공개 멀티아키텍처 Docker 이미지 및 `FLEURS` / `RealSI`(`xCOMET`·`MetricX-24`) 자동 벤치마크 CLI를 `v0.3.3`에서 제공합니다. | — |
| **P0** | 모델 및 스트리밍 코어 | **Gemini Live(BYOK)**(**출시됨** [#64](https://github.com/VUILabsAI/Luna-Translator/pull/64)), **완전 로컬 파이프라인**(Whisper/SenseVoice + 로컬 LLM + Kokoro/Piper TTS), TEN/Silero VAD, 자막 깜빡임 방지 및 지연 시간 측정. | [#46](https://github.com/VUILabsAI/Luna-Translator/issues/46), [#55](https://github.com/VUILabsAI/Luna-Translator/issues/55) |
| **P0** | [회의·양방향 통화](solutions/calls/README.en.md)·[OBS 방송](solutions/livestream/README.en.md)·클라이언트 확장 | 가상 마이크 라우팅(BlackHole / VB-CABLE / PipeWire), OBS 외부 프로세스 자막 오버레이(`/overlay` **출시됨** [#45](https://github.com/VUILabsAI/Luna-Translator/issues/45)), SRT/VTT 내보내기(**출시됨** [#92](https://github.com/VUILabsAI/Luna-Translator/pull/92)), **Chrome 확장 프로그램**(브라우저 탭 오디오 캡처 및 페이지 내 이중 언어 자막), Windows/Linux 데스크톱 클라이언트. | [#49](https://github.com/VUILabsAI/Luna-Translator/issues/49), [#45](https://github.com/VUILabsAI/Luna-Translator/issues/45), [#77](https://github.com/VUILabsAI/Luna-Translator/issues/77), [#56](https://github.com/VUILabsAI/Luna-Translator/issues/56), [#42](https://github.com/VUILabsAI/Luna-Translator/issues/42) |
| **P1** | [강의 1:N](solutions/classroom/README.en.md)·대면 대화·회의록·음성 복제 | QR 코드 다국어 룸 브로드캐스트, 자동 언어 감지(Auto-LID) 분할 대면 모드, 화자 분리 및 AI 회의록, 화자 음색 보존/음성 복제, OBS 독립 번역 오디오 트랙, Homebrew / F-Droid 배포. | [#57](https://github.com/VUILabsAI/Luna-Translator/issues/57), [#58](https://github.com/VUILabsAI/Luna-Translator/issues/58), [#59](https://github.com/VUILabsAI/Luna-Translator/issues/59), [#50](https://github.com/VUILabsAI/Luna-Translator/issues/50), [#60](https://github.com/VUILabsAI/Luna-Translator/issues/60), [#61](https://github.com/VUILabsAI/Luna-Translator/issues/61), [#62](https://github.com/VUILabsAI/Luna-Translator/issues/62) |

## Trendshift 공식 기록

| 순위표 | 순위 | 달성 날짜 또는 주차 |
|---|---:|---|
| TypeScript 일간 | **#1** | 2026-11-29 |
| 전체 언어 일간 | **#12** | 2026-11-29 |
| TypeScript 주간 | **#6** | [2026년 49주차](https://trendshift.io/weekly/2026/49?language=TypeScript) |

<p>
  <a href="https://trendshift.io/repositories/379533#achievements"><img src="https://trendshift.io/api/badge/trendshift/repositories/379533/daily" alt="Trendshift 공식 기록 · 전체 언어 일간 순위" width="250" /></a>
  <a href="https://trendshift.io/repositories/379533#achievements"><img src="https://trendshift.io/api/badge/trendshift/repositories/379533/weekly?language=TypeScript" alt="Trendshift 공식 기록 · TypeScript 주간 6위" width="250" /></a>
</p>

## 순위 기록

아래 표에는 관측 시각과 함께 기록한 실시간 최고 순위와 GitHub 토픽 순위를 표시합니다.

<!-- rankings:records:start -->
<!-- scripts/readme-badges.mjs로 생성했습니다. docs/rankings.json을 수정한 뒤 다시 실행하세요. -->

Trendshift 공식 기록을 맨 위에 표시합니다. 각 순위표에서 확인된 최고 순위를 표시합니다. 순위가 같으면 전체 언어 순위표를 먼저 표시하고, 그다음에는 최근 기록부터 표시합니다. GitHub 토픽 순위는 누적 스타 수를 기준으로 합니다.

| 순위 | 기록 시각(UTC) | 배지 | 순위표 |
|---:|---|---|---|
| **#1** | 2026-11-29 | <a href="https://trendshift.io/repositories/379533#achievements"><img src="https://trendshift.io/api/badge/trendshift/repositories/379533/daily?language=TypeScript" alt="Trendshift 공식 기록 · TypeScript 일간 순위" width="230" /></a> | Trendshift 일간 · TypeScript · 공식 기록 |
| **#1** | 2026-12-10 04:46:11 | <a href="https://github.com/topics/ai-translator?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-ai-translator-1-ko-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-ai-translator-1-ko.svg" alt="#1 Repository Of AI 번역기 · GitHub 토픽 순위 · 스타 수 기준" width="255" height="60" /></picture></a> | GitHub 토픽 · ai-translator |
| **#1** | 2026-12-09 18:30:56 | <a href="https://github.com/topics/voice-translator?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-voice-translator-1-ko-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-voice-translator-1-ko.svg" alt="#1 Repository Of 음성 번역기 · GitHub 토픽 순위 · 스타 수 기준" width="255" height="60" /></picture></a> | GitHub 토픽 · voice-translator |
| **#1** | 2026-12-09 18:30:50 | <a href="https://github.com/topics/simultaneous-interpreting?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-simultaneous-interpreting-1-ko-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-simultaneous-interpreting-1-ko.svg" alt="#1 Repository Of 동시 통역 · GitHub 토픽 순위 · 스타 수 기준" width="255" height="60" /></picture></a> | GitHub 토픽 · simultaneous-interpreting |
| **#1** | 2026-12-09 18:30:48 | <a href="https://github.com/topics/openai-realtime?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-openai-realtime-1-ko-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-openai-realtime-1-ko.svg" alt="#1 Repository Of OpenAI Realtime · GitHub 토픽 순위 · 스타 수 기준" width="255" height="60" /></picture></a> | GitHub 토픽 · openai-realtime |
| **#1** | 2026-12-09 18:30:47 | <a href="https://github.com/topics/meeting-translator?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-meeting-translator-1-ko-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-meeting-translator-1-ko.svg" alt="#1 Repository Of 회의 번역기 · GitHub 토픽 순위 · 스타 수 기준" width="255" height="60" /></picture></a> | GitHub 토픽 · meeting-translator |
| **#1** | 2026-12-09 18:30:45 | <a href="https://github.com/topics/live-translate?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-live-translate-1-ko-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-live-translate-1-ko.svg" alt="#1 Repository Of 실시간 통역 · GitHub 토픽 순위 · 스타 수 기준" width="255" height="60" /></picture></a> | GitHub 토픽 · live-translate |
| **#1** | 2026-12-09 18:30:44 | <a href="https://github.com/topics/audio-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-audio-translation-1-ko-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-audio-translation-1-ko.svg" alt="#1 Repository Of 오디오 번역 · GitHub 토픽 순위 · 스타 수 기준" width="255" height="60" /></picture></a> | GitHub 토픽 · audio-translation |
| **#1** | 2026-12-09 09:26:11 | <a href="https://github.com/topics/speech-to-speech?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-speech-to-speech-1-ko-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-speech-to-speech-1-ko.svg" alt="#1 Repository Of 음성 간 변환 · GitHub 토픽 순위 · 스타 수 기준" width="255" height="60" /></picture></a> | GitHub 토픽 · speech-to-speech |
| **#1** | 2026-12-06 14:35:57 | <a href="https://github.com/topics/translation-api?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-translation-api-1-ko-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-translation-api-1-ko.svg" alt="#1 Repository Of 번역 API · GitHub 토픽 순위 · 스타 수 기준" width="255" height="60" /></picture></a> | GitHub 토픽 · translation-api |
| **#1** | 2026-12-06 14:35:56 | <a href="https://github.com/topics/voice-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-voice-translation-1-ko-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-voice-translation-1-ko.svg" alt="#1 Repository Of 음성 번역 · GitHub 토픽 순위 · 스타 수 기준" width="255" height="60" /></picture></a> | GitHub 토픽 · voice-translation |
| **#1** | 2026-12-06 00:25:44 | <a href="https://github.com/topics/simultaneous-interpretation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-simultaneous-interpretation-1-ko-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-simultaneous-interpretation-1-ko.svg" alt="#1 Repository Of 동시 통역 · GitHub 토픽 순위 · 스타 수 기준" width="255" height="60" /></picture></a> | GitHub 토픽 · simultaneous-interpretation |
| **#1** | 2026-12-06 00:25:42 | <a href="https://github.com/topics/live-captions?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-live-captions-1-ko-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-live-captions-1-ko.svg" alt="#1 Repository Of 실시간 자막 · GitHub 토픽 순위 · 스타 수 기준" width="255" height="60" /></picture></a> | GitHub 토픽 · live-captions |
| **#1** | 2026-11-29 00:05:40 | <a href="https://github.com/topics/live-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-live-translation-1-ko-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-live-translation-1-ko.svg" alt="#1 Repository Of 라이브 번역 · GitHub 토픽 순위 · 스타 수 기준" width="255" height="60" /></picture></a> | GitHub 토픽 · live-translation |
| **#1** | 2026-11-28 05:01:00 | <a href="https://github.com/topics/simultaneous-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-simultaneous-translation-1-ko-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-simultaneous-translation-1-ko.svg" alt="#1 Repository Of 동시 번역 · GitHub 토픽 순위 · 스타 수 기준" width="255" height="60" /></picture></a> | GitHub 토픽 · simultaneous-translation |
| **#1** | 2026-11-28 00:05:41 | <a href="https://github.com/topics/real-time-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-real-time-translation-1-ko-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-real-time-translation-1-ko.svg" alt="#1 Repository Of 실시간 번역 · GitHub 토픽 순위 · 스타 수 기준" width="255" height="60" /></picture></a> | GitHub 토픽 · real-time-translation |
| **#1** | 2026-11-26 08:45:54 | <a href="https://github.com/topics/speech-to-speech-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-speech-to-speech-translation-1-ko-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-speech-to-speech-translation-1-ko.svg" alt="#1 Repository Of 음성 간 번역 · GitHub 토픽 순위 · 스타 수 기준" width="255" height="60" /></picture></a> | GitHub 토픽 · speech-to-speech-translation |
| **#2** | 2026-11-27 01:51:46 | <a href="https://trendshift.io/"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/trendshift-daily-all-2-dark.svg" /><img src="docs/assets/badges/rankings/trendshift-daily-all-2.svg" alt="Trendshift daily · all languages #2" width="255" height="44" /></picture></a> | Trendshift 일간 · 전체 언어 |
| **#2** | 2026-12-06 14:37:45 | <a href="https://github.com/topics/realtime-translator?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-realtime-translator-2-ko-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-realtime-translator-2-ko.svg" alt="#2 Repository Of 실시간 번역 도구 · GitHub 토픽 순위 · 스타 수 기준" width="255" height="44" /></picture></a> | GitHub 토픽 · realtime-translator |
| **#2** | 2026-12-06 14:35:55 | <a href="https://github.com/topics/bilingual-subtitles?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-bilingual-subtitles-2-ko-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-bilingual-subtitles-2-ko.svg" alt="#2 Repository Of 이중 언어 자막 · GitHub 토픽 순위 · 스타 수 기준" width="255" height="44" /></picture></a> | GitHub 토픽 · bilingual-subtitles |
| **#2** | 2026-11-30 01:35:16 | <a href="https://trendshift.io/weekly?language=TypeScript"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/trendshift-weekly-typescript-2-dark.svg" /><img src="docs/assets/badges/rankings/trendshift-weekly-typescript-2.svg" alt="Trendshift weekly · TypeScript #2" width="255" height="44" /></picture></a> | Trendshift 주간 · TypeScript |
| **#4** | 2026-11-30 05:35:15 | <a href="https://trendshift.io/weekly"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/trendshift-weekly-all-4-dark.svg" /><img src="docs/assets/badges/rankings/trendshift-weekly-all-4.svg" alt="Trendshift weekly · all languages #4" width="255" height="44" /></picture></a> | Trendshift 주간 · 전체 언어 |
| **#5** | 2026-11-29 00:05:44 | <a href="https://github.com/topics/speech-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-speech-translation-5-ko-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-speech-translation-5-ko.svg" alt="#5 Repository Of 음성 번역 · GitHub 토픽 순위 · 스타 수 기준" width="255" height="44" /></picture></a> | GitHub 토픽 · speech-translation |
| **#13** | 2026-12-09 18:30:56 | <a href="https://github.com/topics/voice-cloning?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-voice-cloning-13-ko-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-voice-cloning-13-ko.svg" alt="#13 Repository Of 음성 복제 · GitHub 토픽 순위 · 스타 수 기준" width="255" height="44" /></picture></a> | GitHub 토픽 · voice-cloning |

데이터는 [docs/rankings.json](docs/rankings.json)을 참고하세요. [순위 갱신 방법(중국어)](docs/rankings.md)
<!-- rankings:records:end -->

## 커뮤니티 및 라이선스

모델 벤치마크 비교 및 실전 활용 공유는 [GitHub Discussions(벤치마크 허브 #95)](https://github.com/VUILabsAI/Luna-Translator/discussions/95), 문제나 기능 제안은 [GitHub Issues](https://github.com/VUILabsAI/Luna-Translator/issues)에 남겨 주세요. [기여 안내](CONTRIBUTING.md)와 [보안 문제 신고 안내](SECURITY.md)도 참고할 수 있습니다.

### Star History

<a href="https://www.star-history.com/#VUILabsAI/Luna-Translator&amp;Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=VUILabsAI/Luna-Translator&amp;type=Date&amp;theme=dark" />
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=VUILabsAI/Luna-Translator&amp;type=Date" />
    <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=VUILabsAI/Luna-Translator&amp;type=Date" />
  </picture>
</a>

애플리케이션 코드는 [Apache License 2.0](LICENSE)에 따라 공개합니다. 종속 구성 요소의 라이선스는 [서드파티 고지](THIRD_PARTY_NOTICES.md)를 참고하세요. 자세한 절차와 제약은 [영문 README](README.md)에 정리되어 있습니다.
