<p align="center">
  <img src="docs/assets/luna-logo-rounded.svg" alt="Luna Translator" width="88" />
</p>

<h1 align="center">Luna Translator</h1>

<p align="center"><strong>世界最速のリアルタイム同時通訳プロダクトを目指して — 最速・最高精度・現場最適の同時通訳プロダクト＆オープンソースソリューション</strong>（VUI Labs / Luna Translator）。Web・iOS・macOS・Android 対応のライブ二言語字幕と翻訳音声を提供し、<a href="benchmarks/README.md">FLEURS / RealSI（xCOMET・MetricX-24）公開ベンチマーク</a>で透明に評価できます。</p>

<!-- rankings:hero:start -->
<!-- scripts/readme-badges.mjs で生成。更新する場合は docs/rankings.json を編集して再実行してください。 -->
<p align="center">
  <a href="https://trendshift.io/repositories/379533#achievements"><img src="https://trendshift.io/api/badge/trendshift/repositories/379533/daily?language=TypeScript" alt="Trendshift 公式実績 · TypeScript 日間ランキング" width="260" /></a>
  <br />
  <sub><a href="#ランキング">16 件の GitHub トピックランキングで第1位 · ランキング一覧を見る →</a></sub>
</p>
<!-- rankings:hero:end -->

<p align="center">
  <a href="https://simultrans.vuilabs.ai/welcome/en/?utm_source=github"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/cta-welcome-ja-dark.svg" /><img src="docs/assets/badges/cta-welcome-ja.svg" alt="公式サイトを見る →" height="40" /></picture></a>&nbsp;
  <a href="https://apps.apple.com/us/app/luna-translator/id6806330215"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/cta-appstore-ja-dark.svg" /><img src="docs/assets/badges/cta-appstore-ja.svg" alt="App Store で iOS アプリを入手" height="40" /></picture></a>&nbsp;
  <a href="https://simultrans.lunalabs.cn/api/downloads/macos/latest"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/cta-macos-ja-dark.svg" /><img src="docs/assets/badges/cta-macos-ja.svg" alt="macOS DMG を入手" height="40" /></picture></a>&nbsp;
  <a href="https://simultrans.lunalabs.cn/api/downloads/android/latest"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/cta-android-ja-dark.svg" /><img src="docs/assets/badges/cta-android-ja.svg" alt="Android APK を入手" height="40" /></picture></a>&nbsp;
  <a href="#インストールとクイックスタート"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/cta-docker-ja-dark.svg" /><img src="docs/assets/badges/cta-docker-ja.svg" alt="Docker セルフホスト" height="40" /></picture></a>
</p>

<p align="center">
  <a href="https://simultrans.vuilabs.ai/welcome/en/?utm_source=github">国際公式サイト（vuilabs.ai）</a> · <a href="https://simultrans.lunalabs.cn/welcome/?lang=zh-CN&amp;utm_source=github">中国本土サイト（lunalabs.cn）</a> · <strong>iOS</strong>（<a href="https://apps.apple.com/us/app/luna-translator/id6806330215">米国</a> · <a href="https://apps.apple.com/hk/app/luna-%E5%90%8C%E5%82%B3/id6806330215">香港</a> · <a href="https://apps.apple.com/cn/app/luna%E5%90%8C%E4%BC%A0/id6806330215">中国本土</a>）<br />
  <a href="https://github.com/VUILabsAI/Luna-Translator/releases/latest">Releases (v0.3.3)</a> · <a href="benchmarks/README.md">Benchmarks</a> · <a href="https://github.com/VUILabsAI/Luna-Translator/discussions/95">Discussions</a> · <a href="solutions/classroom/translation-en.wav?raw=true">翻訳音声</a> · <a href="examples/quickstart/README.en.md">Go API</a><br />
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · 日本語 · <a href="README.ko.md">한국어</a> · <a href="README.de.md">Deutsch</a>
</p>

## 話す、訳す、聴く

*In Real-time, one voice, every language.*

講義を聴くとき、異なる言語を話す相手に説明するとき、対面で交互に会話するときに使えます。原文字幕、翻訳文、翻訳音声を表示・再生し、セッションを保存して聞き直したり共有したりできます。

このリポジトリには、セルフホスト可能な Web フロントエンドと Go バックエンドに加え、SwiftUI 製の iOS / macOS コミュニティ版（macOS 版は ScreenCaptureKit システム音声キャプチャとフローティング二言語字幕に対応）および Jetpack Compose 製 Android コミュニティ版が含まれます。音声認識と翻訳は設定した外部サービス（OpenAI Realtime API BYOK / Google Gemini Live API BYOK / Luna API / Model Studio）を利用するため、ローカル GPU は不要です。Web コミュニティ版の表示言語は簡体字中国語・英語・ドイツ語です。

> [!TIP]
> **Docker や API キー設定なしですぐ使いたい場合**：公式クライアント — **iOS App Store**（[米国](https://apps.apple.com/us/app/luna-translator/id6806330215) · [香港](https://apps.apple.com/hk/app/luna-%E5%90%8C%E5%82%B3/id6806330215) · [中国本土](https://apps.apple.com/cn/app/luna%E5%90%8C%E4%BC%A0/id6806330215)）· [**macOS DMG**](https://simultrans.lunalabs.cn/api/downloads/macos/latest) · [**Android APK**](https://simultrans.lunalabs.cn/api/downloads/android/latest) — または [**公式サイト（vuilabs.ai）**](https://simultrans.vuilabs.ai/welcome/en/?utm_source=github) からすぐにライブ通訳を始められます。セルフホストしたい場合は以下の手順へ進んでください。

## インストールとクイックスタート

[Docker Compose](https://docs.docker.com/compose/install/) を用意し、次のコマンドを実行します。[リリース](https://github.com/VUILabsAI/Luna-Translator/releases/latest) からアーカイブを取得することもできます。

```sh
git clone https://github.com/VUILabsAI/Luna-Translator.git
cd Luna-Translator
# 事前ビルド済み GHCR マルチアーキテクチャイメージで高速起動：
docker compose -f compose.yaml -f compose.images.yaml up -d
# またはソースからビルド起動：sh ./start.sh
```

Windows の PowerShell では、リポジトリのルートで `./start.ps1` を実行します。起動後、<http://localhost:8088> を開き、起動時に表示されたワークスペースのパスワードでログインします。

初期状態はシミュレーションモードです。API キーなしで固定のサンプル字幕、履歴、共有の操作を確認できます。実際に翻訳するには `.env.example` を `.env` にコピーし、`DEMO_MODE=false` と第 1 推奨の **`LUNA_API_KEY`**（[Luna 公共 API](https://simultrans.lunalabs.cn/api-docs)：新規登録で約 10 分間の無料同時通訳枠を付与、14 入力言語・19 出力言語、広東語音声・用語ホットワード・VAD 対応）、または `OPENAI_API_KEY` / `GEMINI_API_KEY` を設定して再起動してください。詳細は [デプロイ手順](docs/deployment.md) と [プロバイダー設定（英語）](docs/providers.en.md) を参照してください。複数 API の比較ベンチマークと評価データセットの投稿は [Issue #90](https://github.com/VUILabsAI/Luna-Translator/issues/90) へご参加ください。

API を直接試す場合は [Go API クイックスタート（英語）](examples/quickstart/README.en.md) を参照してください。中国本土向け v3 API のサンプルは `X-API-Key` を使います。セルフホスト版の Luna 接続は Bearer 認証です。

## デモとダウンロード

| 項目 | リンク |
|---|---|
| コミュニティ版 | [Web 操作デモ（MP4）](docs/assets/community-web-demo.mp4?raw=true) · [iOS ソース（英語）](ios/README.en.md) · [macOS ソース（英語）](macos/README.en.md) · [Android ソース（英語）](android/README.en.md) |
| 実際の翻訳サンプル | [中国語の原音](solutions/classroom/sample-zh.wav?raw=true) · [英語の翻訳音声](solutions/classroom/translation-en.wav?raw=true) · [英語の翻訳文](solutions/classroom/translation-en.txt) |
| 公式サービス | [国際公式サイト（vuilabs.ai）](https://simultrans.vuilabs.ai/welcome/en/?utm_source=github) · [中国本土サイト（lunalabs.cn）](https://simultrans.lunalabs.cn/welcome/?lang=zh-CN&utm_source=github) · iOS App Store（[米国](https://apps.apple.com/us/app/luna-translator/id6806330215) · [香港](https://apps.apple.com/hk/app/luna-%E5%90%8C%E5%82%B3/id6806330215) · [中国本土](https://apps.apple.com/cn/app/luna%E5%90%8C%E4%BC%A0/id6806330215)） · [iPhone 実機デモ（MP4）](docs/assets/official-ios-live-demo.mp4?raw=true) |
| 中国本土向け公式アプリ | [Android APK](https://simultrans.lunalabs.cn/api/downloads/android/latest) · [macOS DMG](https://simultrans.lunalabs.cn/api/downloads/macos/latest) |

## ロードマップ

同時通訳モデルと Go ストリーミング中継（`/ws/translate`）を核に、全シーン対応のオープンソース同時通訳ソリューションへ拡張しています。優先度・要望ソース・追跡 Issue の詳細は [Full-Scenario Roadmap（英語）](docs/roadmap.md) を参照してください。

| 優先度 | シーン・領域 | 公開状況と今後の予定 | 関連 Issue |
|---|---|---|---|
| **公開済み** | Web・iOS・macOS・Android・OBS &amp; Benchmarks | 全プラットフォームのコミュニティ版（macOS システム音声キャプチャ＆フローティング字幕、Android Compose 版）、OBS `/overlay`、SRT/WebVTT 出力（[#92](https://github.com/VUILabsAI/Luna-Translator/pull/92)）、履歴キーワード検索＆時刻シーク（[#89](https://github.com/VUILabsAI/Luna-Translator/pull/89)）、公開マルチアーキテクチャ Docker イメージおよび `FLEURS` / `RealSI`（`xCOMET`・`MetricX-24`）自動ベンチマーク CLI を `v0.3.3` で提供済み。 | — |
| **P0** | モデル＆ストリーミング基盤 | **Gemini Live（BYOK）**（**公開済み** [#64](https://github.com/VUILabsAI/Luna-Translator/pull/64)）、**完全ローカル構成**（Whisper/SenseVoice + ローカル LLM + Kokoro/Piper TTS）、TEN/Silero VAD、字幕ちらつき防止・遅延計測。 | [#46](https://github.com/VUILabsAI/Luna-Translator/issues/46), [#55](https://github.com/VUILabsAI/Luna-Translator/issues/55) |
| **P0** | [会議・双方向通話](solutions/calls/README.en.md)＆[OBS 配信](solutions/livestream/README.en.md)・クライアント拡張 | 仮想マイク連携（BlackHole / VB-CABLE / PipeWire）、OBS 外部プロセス字幕オーバーレイ（`/overlay` **公開済み** [#45](https://github.com/VUILabsAI/Luna-Translator/issues/45)）、SRT/VTT 出力（**公開済み** [#92](https://github.com/VUILabsAI/Luna-Translator/pull/92)）、**Chrome 拡張機能**（タブ音声キャプチャ＆ページ内二言語字幕）、Windows/Linux デスクトップ版。 | [#49](https://github.com/VUILabsAI/Luna-Translator/issues/49), [#45](https://github.com/VUILabsAI/Luna-Translator/issues/45), [#77](https://github.com/VUILabsAI/Luna-Translator/issues/77), [#56](https://github.com/VUILabsAI/Luna-Translator/issues/56), [#42](https://github.com/VUILabsAI/Luna-Translator/issues/42) |
| **P1** | [講義 1対N](solutions/classroom/README.en.md)・対面会話・議事録・声質保持 | QR コード参加の多言語ルーム配信、自動言語判定（Auto-LID）付き対面分割画面、話者分離＆AI 議事録、声質保持/ゼロショット音声クローン、OBS 独立翻訳音声トラック、Homebrew / F-Droid 配布。 | [#57](https://github.com/VUILabsAI/Luna-Translator/issues/57), [#58](https://github.com/VUILabsAI/Luna-Translator/issues/58), [#59](https://github.com/VUILabsAI/Luna-Translator/issues/59), [#50](https://github.com/VUILabsAI/Luna-Translator/issues/50), [#60](https://github.com/VUILabsAI/Luna-Translator/issues/60), [#61](https://github.com/VUILabsAI/Luna-Translator/issues/61), [#62](https://github.com/VUILabsAI/Luna-Translator/issues/62) |

## Trendshift 公式実績

| ランキング | 順位 | 達成日・週 |
|---|---:|---|
| TypeScript 日間 | **#1** | 2026-11-29 |
| 全言語 日間 | **#12** | 2026-11-29 |
| TypeScript 週間 | **#6** | [2026 年第 49 週](https://trendshift.io/weekly/2026/49?language=TypeScript) |

<p>
  <a href="https://trendshift.io/repositories/379533#achievements"><img src="https://trendshift.io/api/badge/trendshift/repositories/379533/daily" alt="Trendshift 公式実績 · 全言語の日間ランキング" width="250" /></a>
  <a href="https://trendshift.io/repositories/379533#achievements"><img src="https://trendshift.io/api/badge/trendshift/repositories/379533/weekly?language=TypeScript" alt="Trendshift 公式実績 · TypeScript 週間ランキング第6位" width="250" /></a>
</p>

## ランキング

以下には、記録日時付きのライブランキング最高順位と GitHub トピックの順位を掲載しています。

<!-- rankings:records:start -->
<!-- scripts/readme-badges.mjs で生成。更新する場合は docs/rankings.json を編集して再実行してください。 -->

Trendshift の公式実績を先頭に掲載しています。 各ランキングで確認できた最高順位を掲載しています。同順位の場合は全言語ランキングを優先し、その後は記録日時の新しい順に並べています。GitHub トピックは累計スター数順です。

| 順位 | 記録日時（UTC） | バッジ | ランキング |
|---:|---|---|---|
| **#1** | 2026-11-29 | <a href="https://trendshift.io/repositories/379533#achievements"><img src="https://trendshift.io/api/badge/trendshift/repositories/379533/daily?language=TypeScript" alt="Trendshift 公式実績 · TypeScript 日間ランキング" width="230" /></a> | Trendshift 日間 · TypeScript · 公式実績 |
| **#1** | 2026-12-10 04:46:11 | <a href="https://github.com/topics/ai-translator?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-ai-translator-1-ja-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-ai-translator-1-ja.svg" alt="#1 Repository Of AI 翻訳 · GitHub トピックランキング · スター数順" width="255" height="60" /></picture></a> | GitHub トピック · ai-translator |
| **#1** | 2026-12-09 18:30:56 | <a href="https://github.com/topics/voice-translator?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-voice-translator-1-ja-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-voice-translator-1-ja.svg" alt="#1 Repository Of 音声翻訳ツール · GitHub トピックランキング · スター数順" width="255" height="60" /></picture></a> | GitHub トピック · voice-translator |
| **#1** | 2026-12-09 18:30:50 | <a href="https://github.com/topics/simultaneous-interpreting?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-simultaneous-interpreting-1-ja-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-simultaneous-interpreting-1-ja.svg" alt="#1 Repository Of 同時通訳 · GitHub トピックランキング · スター数順" width="255" height="60" /></picture></a> | GitHub トピック · simultaneous-interpreting |
| **#1** | 2026-12-09 18:30:48 | <a href="https://github.com/topics/openai-realtime?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-openai-realtime-1-ja-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-openai-realtime-1-ja.svg" alt="#1 Repository Of OpenAI Realtime · GitHub トピックランキング · スター数順" width="255" height="60" /></picture></a> | GitHub トピック · openai-realtime |
| **#1** | 2026-12-09 18:30:47 | <a href="https://github.com/topics/meeting-translator?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-meeting-translator-1-ja-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-meeting-translator-1-ja.svg" alt="#1 Repository Of 会議翻訳 · GitHub トピックランキング · スター数順" width="255" height="60" /></picture></a> | GitHub トピック · meeting-translator |
| **#1** | 2026-12-09 18:30:45 | <a href="https://github.com/topics/live-translate?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-live-translate-1-ja-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-live-translate-1-ja.svg" alt="#1 Repository Of ライブ翻訳 · GitHub トピックランキング · スター数順" width="255" height="60" /></picture></a> | GitHub トピック · live-translate |
| **#1** | 2026-12-09 18:30:44 | <a href="https://github.com/topics/audio-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-audio-translation-1-ja-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-audio-translation-1-ja.svg" alt="#1 Repository Of オーディオ翻訳 · GitHub トピックランキング · スター数順" width="255" height="60" /></picture></a> | GitHub トピック · audio-translation |
| **#1** | 2026-12-09 09:26:11 | <a href="https://github.com/topics/speech-to-speech?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-speech-to-speech-1-ja-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-speech-to-speech-1-ja.svg" alt="#1 Repository Of 音声から音声へ · GitHub トピックランキング · スター数順" width="255" height="60" /></picture></a> | GitHub トピック · speech-to-speech |
| **#1** | 2026-12-06 14:35:57 | <a href="https://github.com/topics/translation-api?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-translation-api-1-ja-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-translation-api-1-ja.svg" alt="#1 Repository Of 翻訳 API · GitHub トピックランキング · スター数順" width="255" height="60" /></picture></a> | GitHub トピック · translation-api |
| **#1** | 2026-12-06 14:35:56 | <a href="https://github.com/topics/voice-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-voice-translation-1-ja-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-voice-translation-1-ja.svg" alt="#1 Repository Of 音声翻訳 · GitHub トピックランキング · スター数順" width="255" height="60" /></picture></a> | GitHub トピック · voice-translation |
| **#1** | 2026-12-06 00:25:44 | <a href="https://github.com/topics/simultaneous-interpretation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-simultaneous-interpretation-1-ja-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-simultaneous-interpretation-1-ja.svg" alt="#1 Repository Of 同時通訳 · GitHub トピックランキング · スター数順" width="255" height="60" /></picture></a> | GitHub トピック · simultaneous-interpretation |
| **#1** | 2026-12-06 00:25:42 | <a href="https://github.com/topics/live-captions?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-live-captions-1-ja-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-live-captions-1-ja.svg" alt="#1 Repository Of リアルタイム字幕 · GitHub トピックランキング · スター数順" width="255" height="60" /></picture></a> | GitHub トピック · live-captions |
| **#1** | 2026-11-29 00:05:40 | <a href="https://github.com/topics/live-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-live-translation-1-ja-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-live-translation-1-ja.svg" alt="#1 Repository Of ライブ翻訳 · GitHub トピックランキング · スター数順" width="255" height="60" /></picture></a> | GitHub トピック · live-translation |
| **#1** | 2026-11-28 05:01:00 | <a href="https://github.com/topics/simultaneous-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-simultaneous-translation-1-ja-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-simultaneous-translation-1-ja.svg" alt="#1 Repository Of 同時翻訳 · GitHub トピックランキング · スター数順" width="255" height="60" /></picture></a> | GitHub トピック · simultaneous-translation |
| **#1** | 2026-11-28 00:05:41 | <a href="https://github.com/topics/real-time-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-real-time-translation-1-ja-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-real-time-translation-1-ja.svg" alt="#1 Repository Of リアルタイム翻訳 · GitHub トピックランキング · スター数順" width="255" height="60" /></picture></a> | GitHub トピック · real-time-translation |
| **#1** | 2026-11-26 08:45:54 | <a href="https://github.com/topics/speech-to-speech-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-speech-to-speech-translation-1-ja-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-speech-to-speech-translation-1-ja.svg" alt="#1 Repository Of 音声から音声への翻訳 · GitHub トピックランキング · スター数順" width="255" height="60" /></picture></a> | GitHub トピック · speech-to-speech-translation |
| **#2** | 2026-11-27 01:51:46 | <a href="https://trendshift.io/"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/trendshift-daily-all-2-dark.svg" /><img src="docs/assets/badges/rankings/trendshift-daily-all-2.svg" alt="Trendshift daily · all languages #2" width="255" height="44" /></picture></a> | Trendshift 日間 · 全言語 |
| **#2** | 2026-12-06 14:37:45 | <a href="https://github.com/topics/realtime-translator?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-realtime-translator-2-ja-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-realtime-translator-2-ja.svg" alt="#2 Repository Of リアルタイム翻訳ツール · GitHub トピックランキング · スター数順" width="255" height="44" /></picture></a> | GitHub トピック · realtime-translator |
| **#2** | 2026-12-06 14:35:55 | <a href="https://github.com/topics/bilingual-subtitles?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-bilingual-subtitles-2-ja-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-bilingual-subtitles-2-ja.svg" alt="#2 Repository Of 二言語字幕 · GitHub トピックランキング · スター数順" width="255" height="44" /></picture></a> | GitHub トピック · bilingual-subtitles |
| **#2** | 2026-11-30 01:35:16 | <a href="https://trendshift.io/weekly?language=TypeScript"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/trendshift-weekly-typescript-2-dark.svg" /><img src="docs/assets/badges/rankings/trendshift-weekly-typescript-2.svg" alt="Trendshift weekly · TypeScript #2" width="255" height="44" /></picture></a> | Trendshift 週間 · TypeScript |
| **#4** | 2026-11-30 05:35:15 | <a href="https://trendshift.io/weekly"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/trendshift-weekly-all-4-dark.svg" /><img src="docs/assets/badges/rankings/trendshift-weekly-all-4.svg" alt="Trendshift weekly · all languages #4" width="255" height="44" /></picture></a> | Trendshift 週間 · 全言語 |
| **#5** | 2026-11-29 00:05:44 | <a href="https://github.com/topics/speech-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-speech-translation-5-ja-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-speech-translation-5-ja.svg" alt="#5 Repository Of 音声翻訳 · GitHub トピックランキング · スター数順" width="255" height="44" /></picture></a> | GitHub トピック · speech-translation |
| **#13** | 2026-12-09 18:30:56 | <a href="https://github.com/topics/voice-cloning?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-voice-cloning-13-ja-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-voice-cloning-13-ja.svg" alt="#13 Repository Of 音声クローン · GitHub トピックランキング · スター数順" width="255" height="44" /></picture></a> | GitHub トピック · voice-cloning |

データは [docs/rankings.json](docs/rankings.json) を参照してください。[ランキングの更新方法（中国語）](docs/rankings.md)
<!-- rankings:records:end -->

## コミュニティとライセンス

モデル比較ベンチマークや活用事例の共有は [GitHub Discussions（ベンチマーク広場 #95）](https://github.com/VUILabsAI/Luna-Translator/discussions/95)、不具合の報告や機能の提案は [GitHub Issues](https://github.com/VUILabsAI/Luna-Translator/issues) にお寄せください。[コントリビューションガイド](CONTRIBUTING.md) と [セキュリティ報告手順](SECURITY.md) も用意しています。

### Star History

<a href="https://www.star-history.com/#VUILabsAI/Luna-Translator&amp;Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=VUILabsAI/Luna-Translator&amp;type=Date&amp;theme=dark" />
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=VUILabsAI/Luna-Translator&amp;type=Date" />
    <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=VUILabsAI/Luna-Translator&amp;type=Date" />
  </picture>
</a>

アプリケーションコードは [Apache License 2.0](LICENSE) で公開しています。依存関係のライセンスは [サードパーティー通知](THIRD_PARTY_NOTICES.md) を参照してください。詳しい手順と制約は [英語版 README](README.md) に記載しています。
