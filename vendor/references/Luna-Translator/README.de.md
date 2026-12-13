<p align="center">
  <img src="docs/assets/luna-logo-rounded.svg" alt="Luna Translator" width="88" />
</p>

<h1 align="center">Luna Translator</h1>

<p align="center"><strong>Entwickelt als schnellstes Echtzeit-Simultandolmetsch-Produkt der Welt — am schnellsten, präzisesten und praxisnahesten</strong> von VUI Labs (<strong>Luna Translator</strong>). Live-Untertitel, übersetzte Sprachausgabe und quelloffene Komplettlösung für Web, iOS, macOS &amp; Android — transparent evaluiert mit <a href="benchmarks/README.md">FLEURS &amp; RealSI (xCOMET · MetricX-24)</a>.</p>

<!-- rankings:hero:start -->
<!-- Mit scripts/readme-badges.mjs generiert. Zum Aktualisieren docs/rankings.json bearbeiten und das Skript erneut ausführen. -->
<p align="center">
  <a href="https://trendshift.io/repositories/379533#achievements"><img src="https://trendshift.io/api/badge/trendshift/repositories/379533/daily?language=TypeScript" alt="Offizielle Trendshift-Auszeichnung · TypeScript-Tagesrangliste" width="260" /></a>
  <br />
  <sub><a href="#ranglisten">Platz 1 in 16 GitHub-Themen · Alle Ranglisten ansehen →</a></sub>
</p>
<!-- rankings:hero:end -->

<p align="center">
  <a href="https://simultrans.vuilabs.ai/welcome/en/?utm_source=github"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/cta-welcome-de-dark.svg" /><img src="docs/assets/badges/cta-welcome-de.svg" alt="Offizielle Website →" height="40" /></picture></a>&nbsp;
  <a href="https://apps.apple.com/us/app/luna-translator/id6806330215"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/cta-appstore-de-dark.svg" /><img src="docs/assets/badges/cta-appstore-de.svg" alt="Laden im App Store" height="40" /></picture></a>&nbsp;
  <a href="https://simultrans.lunalabs.cn/api/downloads/macos/latest"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/cta-macos-de-dark.svg" /><img src="docs/assets/badges/cta-macos-de.svg" alt="macOS DMG laden" height="40" /></picture></a>&nbsp;
  <a href="https://simultrans.lunalabs.cn/api/downloads/android/latest"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/cta-android-de-dark.svg" /><img src="docs/assets/badges/cta-android-de.svg" alt="Android APK laden" height="40" /></picture></a>&nbsp;
  <a href="#installation-und-schnellstart"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/cta-docker-en-dark.svg" /><img src="docs/assets/badges/cta-docker-en.svg" alt="Self-Host (Docker)" height="40" /></picture></a>
</p>

<p align="center">
  <a href="https://simultrans.vuilabs.ai/welcome/en/?utm_source=github">Global (vuilabs.ai)</a> · <a href="https://simultrans.lunalabs.cn/welcome/?lang=zh-CN&amp;utm_source=github">China (lunalabs.cn)</a> · <strong>iOS</strong> (<a href="https://apps.apple.com/us/app/luna-translator/id6806330215">USA</a> · <a href="https://apps.apple.com/hk/app/luna-%E5%90%8C%E5%82%B3/id6806330215">Hongkong</a> · <a href="https://apps.apple.com/cn/app/luna%E5%90%8C%E4%BC%A0/id6806330215">Festlandchina</a>)<br />
  <a href="https://github.com/VUILabsAI/Luna-Translator/releases/latest">Releases (v0.3.3)</a> · <a href="benchmarks/README.md">Benchmarks</a> · <a href="https://github.com/VUILabsAI/Luna-Translator/discussions/95">Discussions</a> · <a href="solutions/classroom/translation-en.wav?raw=true">Audio-Beispiel</a> · <a href="examples/quickstart/README.en.md">Go API</a><br />
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a> · Deutsch
</p>

## Sprechen, übersetzen, zuhören

*In Real-time, one voice, every language.*

Luna Translator unterstützt Vorträge, Präsentationen und persönliche Gespräche über Sprachgrenzen hinweg. Die App zeigt Untertitel in der Originalsprache und den übersetzten Text an, spielt die Übersetzung als Audio ab und speichert Sitzungen zum erneuten Anhören und Teilen.

Das Repository enthält ein selbst hostbares Web-Frontend, ein Go-Backend sowie native Community-Clients für iOS (SwiftUI), macOS (`LunaCommunityMac` mit ScreenCaptureKit-Systemaudio-Aufnahme und schwebenden zweisprachigen Untertiteln) und Android (Kotlin + Jetpack Compose). Die Bereitstellung benötigt keine lokale GPU, da konfigurierte externe Dienste (OpenAI Realtime API BYOK, Google Gemini Live API BYOK, Luna API oder Model Studio) die Spracherkennung und Übersetzung übernehmen. Die Web-Oberfläche ist auf vereinfachtem Chinesisch, Englisch und Deutsch verfügbar.

> [!TIP]
> **Lieber sofort ohne Docker und ohne eigene API-Schlüssel starten?** Hol dir die offiziellen Apps — **iOS App Store** ([USA](https://apps.apple.com/us/app/luna-translator/id6806330215) · [Hongkong](https://apps.apple.com/hk/app/luna-%E5%90%8C%E5%82%B3/id6806330215) · [Festlandchina](https://apps.apple.com/cn/app/luna%E5%90%8C%E4%BC%A0/id6806330215)) · [**macOS DMG**](https://simultrans.lunalabs.cn/api/downloads/macos/latest) · [**Android APK**](https://simultrans.lunalabs.cn/api/downloads/android/latest) — oder besuche die [**offizielle Website (vuilabs.ai)**](https://simultrans.vuilabs.ai/welcome/en/?utm_source=github). Für Self-Hosting einfach unten weiterlesen.

## Installation und Schnellstart

Installiere [Docker Compose](https://docs.docker.com/compose/install/) und führe die folgenden Befehle aus. Alternativ gibt es Archive unter [Releases](https://github.com/VUILabsAI/Luna-Translator/releases/latest).

```sh
git clone https://github.com/VUILabsAI/Luna-Translator.git
cd Luna-Translator
# Schnellstart mit vorgefertigten Multi-Arch-GHCR-Images:
docker compose -f compose.yaml -f compose.images.yaml up -d
# Oder lokal aus dem Quellcode bauen: sh ./start.sh
```

Unter Windows führe `./start.ps1` in PowerShell im Repository-Stammverzeichnis aus. Öffne anschließend <http://localhost:8088> und melde dich mit dem beim Start ausgegebenen Workspace-Passwort an.

Standardmäßig startet die App im Simulationsmodus. Mit vorgegebenen Beispieluntertiteln lassen sich Verlauf und Freigabe ohne API-Schlüssel ausprobieren. Für echte Übersetzungen kopiere `.env.example` nach `.env`, setze `DEMO_MODE=false` sowie bevorzugt **`LUNA_API_KEY`** ([Luna Public API](https://simultrans.lunalabs.cn/api-docs): ca. 10 Minuten kostenloses Simultandolmetsch-Kontingent bei der Registrierung, 14 Eingabe- und 19 Ausgabesprachen inkl. Kantonesisch-Audio, Fachbegriff-Hotwords und optionaler VAD) — oder `OPENAI_API_KEY` / `GEMINI_API_KEY` — und starte die App neu. Details stehen in der [Anleitung zur Bereitstellung](docs/deployment.md) und der [Anbieterkonfiguration (EN)](docs/providers.en.md). Für Multi-API-Benchmarks und offene Evaluationsdatensätze siehe [Issue #90](https://github.com/VUILabsAI/Luna-Translator/issues/90).

Der [Go-API-Schnellstart auf Englisch](examples/quickstart/README.en.md) nutzt die v3-API für das chinesische Festland mit `X-API-Key`. Die selbst gehostete Community Edition verbindet sich per Bearer-Authentifizierung mit Luna.

## Demos und Downloads

| Angebot | Links |
|---|---|
| Community Edition | [Web-Demo (MP4)](docs/assets/community-web-demo.mp4?raw=true) · [iOS (EN)](ios/README.en.md) · [macOS (EN)](macos/README.en.md) · [Android (EN)](android/README.en.md) |
| Echte Übersetzungsprobe | [Chinesisches Original](solutions/classroom/sample-zh.wav?raw=true) · [Englische Sprachausgabe](solutions/classroom/translation-en.wav?raw=true) · [Englischer Übersetzungstext](solutions/classroom/translation-en.txt) |
| Offizieller Dienst | [Globale Website (vuilabs.ai)](https://simultrans.vuilabs.ai/welcome/en/?utm_source=github) · [China-Website (lunalabs.cn)](https://simultrans.lunalabs.cn/welcome/?lang=zh-CN&utm_source=github) · iOS App Store ([USA](https://apps.apple.com/us/app/luna-translator/id6806330215) · [Hongkong](https://apps.apple.com/hk/app/luna-%E5%90%8C%E5%82%B3/id6806330215) · [Festlandchina](https://apps.apple.com/cn/app/luna%E5%90%8C%E4%BC%A0/id6806330215)) · [Demo auf einem iPhone (MP4)](docs/assets/official-ios-live-demo.mp4?raw=true) |
| Offizielle Apps für das chinesische Festland | [Android APK](https://simultrans.lunalabs.cn/api/downloads/android/latest) · [macOS DMG](https://simultrans.lunalabs.cn/api/downloads/macos/latest) |

## Roadmap

Luna Translator entwickelt sich rund um einen modellunabhängigen Go-Streaming-Kern (`/ws/translate`) zu einer **Quelloffenen Komplettlösung für Simultandolmetschen** über alle Einsatzszenarien hinweg. Prioritäten, Bedarfsquellen und alle Issues stehen in der [Full-Scenario Roadmap (EN)](docs/roadmap.md).

| Priorität | Szenario / Bereich | Verfügbar und geplant | Issues |
|---|---|---|---|
| **Veröffentlicht** | Web, iOS, macOS, Android, OBS &amp; Benchmarks | Alle vier Community-Clients (inkl. macOS ScreenCaptureKit-Systemaudio &amp; schwebende Untertitel sowie Android Compose), OBS `/overlay`, SRT/WebVTT-Export ([#92](https://github.com/VUILabsAI/Luna-Translator/pull/92)), Verlaufssuche &amp; Zeitstempel-Sprung ([#89](https://github.com/VUILabsAI/Luna-Translator/pull/89)), Multi-Arch-Docker-Images und die `FLEURS`/`RealSI` (`xCOMET`·`MetricX-24`) Benchmark-CLI in `v0.3.3`. | — |
| **P0** | Modell- &amp; Streaming-Kern | **Gemini Live (BYOK)** (**veröffentlicht** [#64](https://github.com/VUILabsAI/Luna-Translator/pull/64)), **vollständig lokale Pipeline** (Whisper/SenseVoice + lokales LLM + Kokoro/Piper TTS), TEN/Silero-VAD, flimmerfreie Untertitel &amp; Latenz-Telemetrie. | [#46](https://github.com/VUILabsAI/Luna-Translator/issues/46), [#55](https://github.com/VUILabsAI/Luna-Translator/issues/55) |
| **P0** | [Meetings, Anrufe](solutions/calls/README.en.md), [OBS-Streams](solutions/livestream/README.en.md) &amp; Clients | Virtuelles Mikrofon (BlackHole / VB-CABLE / PipeWire), absturzsicheres **OBS-Browser-Source-Overlay** (`/overlay` **veröffentlicht** [#45](https://github.com/VUILabsAI/Luna-Translator/issues/45)), SRT/VTT-Export (**veröffentlicht** [#92](https://github.com/VUILabsAI/Luna-Translator/pull/92)), **Chrome-Erweiterung** (Tab-Audio &amp; zweisprachige Untertitel) und Windows-/Linux-Desktop-Clients. | [#49](https://github.com/VUILabsAI/Luna-Translator/issues/49), [#45](https://github.com/VUILabsAI/Luna-Translator/issues/45), [#77](https://github.com/VUILabsAI/Luna-Translator/issues/77), [#56](https://github.com/VUILabsAI/Luna-Translator/issues/56), [#42](https://github.com/VUILabsAI/Luna-Translator/issues/42) |
| **P1** | [Vorträge (1-zu-N)](solutions/classroom/README.en.md), Gespräche, Notizen &amp; Voice Cloning | QR-Code-Broadcast für Zuhörende im Browser, Split-Screen-Gesprächsmodus mit Auto-LID, Sprechertrennung &amp; KI-Sitzungsnotizen, Stimmerhaltung/Voice-Cloning, separate OBS-Audiospur sowie Homebrew-/F-Droid-Pakete. | [#57](https://github.com/VUILabsAI/Luna-Translator/issues/57), [#58](https://github.com/VUILabsAI/Luna-Translator/issues/58), [#59](https://github.com/VUILabsAI/Luna-Translator/issues/59), [#50](https://github.com/VUILabsAI/Luna-Translator/issues/50), [#60](https://github.com/VUILabsAI/Luna-Translator/issues/60), [#61](https://github.com/VUILabsAI/Luna-Translator/issues/61), [#62](https://github.com/VUILabsAI/Luna-Translator/issues/62) |

## Offizielle Trendshift-Auszeichnungen

| Rangliste | Platz | Erreicht am |
|---|---:|---|
| TypeScript-Tagesrangliste | **#1** | 2026-11-29 |
| Tagesrangliste für alle Sprachen | **#12** | 2026-11-29 |
| TypeScript-Wochenrangliste | **#6** | [Kalenderwoche 49, 2026](https://trendshift.io/weekly/2026/49?language=TypeScript) |

<p>
  <a href="https://trendshift.io/repositories/379533#achievements"><img src="https://trendshift.io/api/badge/trendshift/repositories/379533/daily" alt="Offizielle Trendshift-Auszeichnung · Tagesrangliste für alle Sprachen" width="250" /></a>
  <a href="https://trendshift.io/repositories/379533#achievements"><img src="https://trendshift.io/api/badge/trendshift/repositories/379533/weekly?language=TypeScript" alt="Offizielle Trendshift-Auszeichnung · Platz 6 der TypeScript-Wochenrangliste" width="250" /></a>
</p>

## Ranglisten

Die Tabelle unten zeigt die besten beobachteten Live-Platzierungen mit Zeitstempel und die Platzierungen in GitHub-Themen.

<!-- rankings:records:start -->
<!-- Mit scripts/readme-badges.mjs generiert. Zum Aktualisieren docs/rankings.json bearbeiten und das Skript erneut ausführen. -->

Die offizielle Trendshift-Auszeichnung steht an erster Stelle. Jede Rangliste zeigt die beste bestätigte Platzierung. Bei Gleichstand haben sprachübergreifende Ranglisten Vorrang, danach folgen die neueren Ergebnisse. GitHub-Themen sind nach der Gesamtzahl der Stars sortiert.

| Platz | Erreicht (UTC) | Abzeichen | Rangliste |
|---:|---|---|---|
| **#1** | 2026-11-29 | <a href="https://trendshift.io/repositories/379533#achievements"><img src="https://trendshift.io/api/badge/trendshift/repositories/379533/daily?language=TypeScript" alt="Offizielle Trendshift-Auszeichnung · TypeScript-Tagesrangliste" width="230" /></a> | Trendshift Tagesrangliste · TypeScript · Offizielle Auszeichnung |
| **#1** | 2026-12-10 04:46:11 | <a href="https://github.com/topics/ai-translator?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-ai-translator-1-de-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-ai-translator-1-de.svg" alt="#1 Repository Of KI-Übersetzer · GitHub-Themen · Nach Stars sortiert" width="255" height="60" /></picture></a> | GitHub-Thema · ai-translator |
| **#1** | 2026-12-09 18:30:56 | <a href="https://github.com/topics/voice-translator?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-voice-translator-1-de-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-voice-translator-1-de.svg" alt="#1 Repository Of Sprachübersetzer · GitHub-Themen · Nach Stars sortiert" width="255" height="60" /></picture></a> | GitHub-Thema · voice-translator |
| **#1** | 2026-12-09 18:30:50 | <a href="https://github.com/topics/simultaneous-interpreting?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-simultaneous-interpreting-1-de-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-simultaneous-interpreting-1-de.svg" alt="#1 Repository Of Simultandolmetschen · GitHub-Themen · Nach Stars sortiert" width="255" height="60" /></picture></a> | GitHub-Thema · simultaneous-interpreting |
| **#1** | 2026-12-09 18:30:48 | <a href="https://github.com/topics/openai-realtime?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-openai-realtime-1-de-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-openai-realtime-1-de.svg" alt="#1 Repository Of OpenAI Realtime · GitHub-Themen · Nach Stars sortiert" width="255" height="60" /></picture></a> | GitHub-Thema · openai-realtime |
| **#1** | 2026-12-09 18:30:47 | <a href="https://github.com/topics/meeting-translator?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-meeting-translator-1-de-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-meeting-translator-1-de.svg" alt="#1 Repository Of Meeting-Übersetzer · GitHub-Themen · Nach Stars sortiert" width="255" height="60" /></picture></a> | GitHub-Thema · meeting-translator |
| **#1** | 2026-12-09 18:30:45 | <a href="https://github.com/topics/live-translate?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-live-translate-1-de-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-live-translate-1-de.svg" alt="#1 Repository Of Live-Übersetzen · GitHub-Themen · Nach Stars sortiert" width="255" height="60" /></picture></a> | GitHub-Thema · live-translate |
| **#1** | 2026-12-09 18:30:44 | <a href="https://github.com/topics/audio-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-audio-translation-1-de-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-audio-translation-1-de.svg" alt="#1 Repository Of Audio-Übersetzung · GitHub-Themen · Nach Stars sortiert" width="255" height="60" /></picture></a> | GitHub-Thema · audio-translation |
| **#1** | 2026-12-09 09:26:11 | <a href="https://github.com/topics/speech-to-speech?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-speech-to-speech-1-de-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-speech-to-speech-1-de.svg" alt="#1 Repository Of Sprache-zu-Sprache · GitHub-Themen · Nach Stars sortiert" width="255" height="60" /></picture></a> | GitHub-Thema · speech-to-speech |
| **#1** | 2026-12-06 14:35:57 | <a href="https://github.com/topics/translation-api?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-translation-api-1-de-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-translation-api-1-de.svg" alt="#1 Repository Of Übersetzungs-API · GitHub-Themen · Nach Stars sortiert" width="255" height="60" /></picture></a> | GitHub-Thema · translation-api |
| **#1** | 2026-12-06 14:35:56 | <a href="https://github.com/topics/voice-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-voice-translation-1-de-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-voice-translation-1-de.svg" alt="#1 Repository Of Sprachübersetzung · GitHub-Themen · Nach Stars sortiert" width="255" height="60" /></picture></a> | GitHub-Thema · voice-translation |
| **#1** | 2026-12-06 00:25:44 | <a href="https://github.com/topics/simultaneous-interpretation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-simultaneous-interpretation-1-de-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-simultaneous-interpretation-1-de.svg" alt="#1 Repository Of Simultandolmetschen · GitHub-Themen · Nach Stars sortiert" width="255" height="60" /></picture></a> | GitHub-Thema · simultaneous-interpretation |
| **#1** | 2026-12-06 00:25:42 | <a href="https://github.com/topics/live-captions?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-live-captions-1-de-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-live-captions-1-de.svg" alt="#1 Repository Of Live-Untertitel · GitHub-Themen · Nach Stars sortiert" width="255" height="60" /></picture></a> | GitHub-Thema · live-captions |
| **#1** | 2026-11-29 00:05:40 | <a href="https://github.com/topics/live-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-live-translation-1-de-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-live-translation-1-de.svg" alt="#1 Repository Of Live-Übersetzung · GitHub-Themen · Nach Stars sortiert" width="255" height="60" /></picture></a> | GitHub-Thema · live-translation |
| **#1** | 2026-11-28 05:01:00 | <a href="https://github.com/topics/simultaneous-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-simultaneous-translation-1-de-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-simultaneous-translation-1-de.svg" alt="#1 Repository Of Simultanübersetzung · GitHub-Themen · Nach Stars sortiert" width="255" height="60" /></picture></a> | GitHub-Thema · simultaneous-translation |
| **#1** | 2026-11-28 00:05:41 | <a href="https://github.com/topics/real-time-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-real-time-translation-1-de-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-real-time-translation-1-de.svg" alt="#1 Repository Of Echtzeitübersetzung · GitHub-Themen · Nach Stars sortiert" width="255" height="60" /></picture></a> | GitHub-Thema · real-time-translation |
| **#1** | 2026-11-26 08:45:54 | <a href="https://github.com/topics/speech-to-speech-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-speech-to-speech-translation-1-de-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-speech-to-speech-translation-1-de.svg" alt="#1 Repository Of Sprache-zu-Sprache-Übersetzung · GitHub-Themen · Nach Stars sortiert" width="255" height="60" /></picture></a> | GitHub-Thema · speech-to-speech-translation |
| **#2** | 2026-11-27 01:51:46 | <a href="https://trendshift.io/"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/trendshift-daily-all-2-dark.svg" /><img src="docs/assets/badges/rankings/trendshift-daily-all-2.svg" alt="Trendshift daily · all languages #2" width="255" height="44" /></picture></a> | Trendshift Tagesrangliste · Alle Sprachen |
| **#2** | 2026-12-06 14:37:45 | <a href="https://github.com/topics/realtime-translator?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-realtime-translator-2-de-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-realtime-translator-2-de.svg" alt="#2 Repository Of Echtzeit-Übersetzer · GitHub-Themen · Nach Stars sortiert" width="255" height="44" /></picture></a> | GitHub-Thema · realtime-translator |
| **#2** | 2026-12-06 14:35:55 | <a href="https://github.com/topics/bilingual-subtitles?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-bilingual-subtitles-2-de-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-bilingual-subtitles-2-de.svg" alt="#2 Repository Of Zweisprachige Untertitel · GitHub-Themen · Nach Stars sortiert" width="255" height="44" /></picture></a> | GitHub-Thema · bilingual-subtitles |
| **#2** | 2026-11-30 01:35:16 | <a href="https://trendshift.io/weekly?language=TypeScript"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/trendshift-weekly-typescript-2-dark.svg" /><img src="docs/assets/badges/rankings/trendshift-weekly-typescript-2.svg" alt="Trendshift weekly · TypeScript #2" width="255" height="44" /></picture></a> | Trendshift Wochenrangliste · TypeScript |
| **#4** | 2026-11-30 05:35:15 | <a href="https://trendshift.io/weekly"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/trendshift-weekly-all-4-dark.svg" /><img src="docs/assets/badges/rankings/trendshift-weekly-all-4.svg" alt="Trendshift weekly · all languages #4" width="255" height="44" /></picture></a> | Trendshift Wochenrangliste · Alle Sprachen |
| **#5** | 2026-11-29 00:05:44 | <a href="https://github.com/topics/speech-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-speech-translation-5-de-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-speech-translation-5-de.svg" alt="#5 Repository Of Sprachübersetzung · GitHub-Themen · Nach Stars sortiert" width="255" height="44" /></picture></a> | GitHub-Thema · speech-translation |
| **#13** | 2026-12-09 18:30:56 | <a href="https://github.com/topics/voice-cloning?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-voice-cloning-13-de-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-voice-cloning-13-de.svg" alt="#13 Repository Of Stimmklonen · GitHub-Themen · Nach Stars sortiert" width="255" height="44" /></picture></a> | GitHub-Thema · voice-cloning |

Datenquelle [docs/rankings.json](docs/rankings.json). [Ranglisten pflegen (Chinesisch)](docs/rankings.md)
<!-- rankings:records:end -->

## Community und Lizenz

Für Modell-Benchmarks und Praxisberichte nutze die [GitHub Discussions (Benchmark-Hub #95)](https://github.com/VUILabsAI/Luna-Translator/discussions/95); Fehlerberichte und Vorschläge sind in den [GitHub Issues](https://github.com/VUILabsAI/Luna-Translator/issues) willkommen. Hinweise stehen in der [Anleitung für Mitwirkende](CONTRIBUTING.md) und den [Sicherheitshinweisen](SECURITY.md).

### Star History

<a href="https://www.star-history.com/#VUILabsAI/Luna-Translator&amp;Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=VUILabsAI/Luna-Translator&amp;type=Date&amp;theme=dark" />
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=VUILabsAI/Luna-Translator&amp;type=Date" />
    <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=VUILabsAI/Luna-Translator&amp;type=Date" />
  </picture>
</a>

Der Anwendungscode steht unter der [Apache License 2.0](LICENSE). Für Abhängigkeiten gelten die Lizenzen in den [Drittanbieterhinweisen](THIRD_PARTY_NOTICES.md). Ausführlichere Anleitungen und Angaben zum Funktionsumfang enthält die [englische README](README.md).
