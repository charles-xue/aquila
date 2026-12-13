<p align="center">
  <img src="docs/assets/luna-logo-rounded.svg" alt="Luna Translator" width="88" />
</p>

<h1 align="center">Luna Translator</h1>

<p align="center">
  <strong>致力于打造世界上最快的实时同声传译产品（Luna 同传）——最快、最准、最贴合真实场景的同传产品与全场景开源解决方案。</strong><br />
  同时输出<strong>双语字幕 + 实时译音播报</strong>，覆盖系统声音翻译、Web / iOS / macOS / Android 全平台及 Docker 自托管（支持 Luna 公共 API、OpenAI Realtime、Google Gemini Live），并开放 <a href="benchmarks/README.zh-CN.md">FLEURS / RealSI（xCOMET · MetricX-24）公开评测基准</a>。
</p>

<!-- rankings:hero:start -->
<!-- 由 scripts/readme-badges.mjs 生成，请修改 docs/rankings.json 后重新运行 -->
<p align="center">
  <a href="https://trendshift.io/repositories/379533#achievements"><img src="https://trendshift.io/api/badge/trendshift/repositories/379533/daily?language=TypeScript" alt="Trendshift 官方成就 · TypeScript 日榜" width="260" /></a>
  <br />
  <sub><a href="#榜单记录">16 个同声传译相关 GitHub 主题榜第一 · 查看全部榜单记录 →</a></sub>
</p>
<!-- rankings:hero:end -->

<p align="center">
  <a href="https://simultrans.lunalabs.cn/welcome/?lang=zh-CN&amp;utm_source=github"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/cta-welcome-zh-dark.svg" /><img src="docs/assets/badges/cta-welcome-zh.svg" alt="访问官网 · 立即体验 →" height="40" /></picture></a>&nbsp;
  <a href="https://apps.apple.com/cn/app/luna%E5%90%8C%E4%BC%A0/id6806330215"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/cta-appstore-zh-dark.svg" /><img src="docs/assets/badges/cta-appstore-zh.svg" alt="App Store 下载 iOS 官方版" height="40" /></picture></a>&nbsp;
  <a href="https://simultrans.lunalabs.cn/api/downloads/macos/latest"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/cta-macos-zh-dark.svg" /><img src="docs/assets/badges/cta-macos-zh.svg" alt="下载 macOS DMG" height="40" /></picture></a>&nbsp;
  <a href="https://simultrans.lunalabs.cn/api/downloads/android/latest"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/cta-android-zh-dark.svg" /><img src="docs/assets/badges/cta-android-zh.svg" alt="下载 Android APK" height="40" /></picture></a>&nbsp;
  <a href="#安装与快速开始"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/cta-docker-zh-dark.svg" /><img src="docs/assets/badges/cta-docker-zh.svg" alt="Docker 自托管" height="40" /></picture></a>
</p>

<p align="center">
  <a href="https://simultrans.lunalabs.cn/welcome/?lang=zh-CN&amp;utm_source=github">国内官网（lunalabs.cn）</a> · <a href="https://simultrans.vuilabs.ai/welcome/en/?utm_source=github">国际官网（vuilabs.ai）</a> · <strong>iOS</strong>（<a href="https://apps.apple.com/cn/app/luna%E5%90%8C%E4%BC%A0/id6806330215">大陆</a> · <a href="https://apps.apple.com/hk/app/luna-%E5%90%8C%E5%82%B3/id6806330215">香港</a> · <a href="https://apps.apple.com/us/app/luna-translator/id6806330215">美区</a>）<br />
  <a href="https://github.com/VUILabsAI/Luna-Translator/releases/latest">发行包（v0.3.3）</a> · <a href="#公开评测基准">公开评测</a> · <a href="https://github.com/VUILabsAI/Luna-Translator/discussions/95">Discussions 社区</a> · <a href="solutions/classroom/translation-en.wav?raw=true">听真实译音</a> · <a href="examples/quickstart/README.md">Go&nbsp;API</a> · <a href="https://x.com/VUILabsAI">X（@VUILabsAI）</a><br />
  <a href="README.md">English</a> · 简体中文 · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a> · <a href="README.de.md">Deutsch</a>
</p>

## 真实同传演示

https://github.com/user-attachments/assets/fdcd458a-f866-495a-bbe6-160ed69436f7

**29 秒非模拟实机中译英实时同传演示**（[下载 MP4](docs/assets/official-ios-live-demo.mp4?raw=true)）。  
**Luna v3 真实译音样例：** [英文译音（WAV）](solutions/classroom/translation-en.wav?raw=true) · [中文原音（WAV）](solutions/classroom/sample-zh.wav?raw=true) · [英文译文](solutions/classroom/translation-en.txt) · [实测验收（13.81 s → 15.03 s）](solutions/classroom/validation.md)

> [!TIP]
> **想 10 秒直接用上视频同款实时同传（免 Docker、免配 API Key）？**  
> 直接下载官方全端客户端：**iOS App Store**（[**中国大陆**](https://apps.apple.com/cn/app/luna%E5%90%8C%E4%BC%A0/id6806330215) · [**中国香港**](https://apps.apple.com/hk/app/luna-%E5%90%8C%E5%82%B3/id6806330215) · [**美区**](https://apps.apple.com/us/app/luna-translator/id6806330215)）· [**macOS DMG**](https://simultrans.lunalabs.cn/api/downloads/macos/latest) · [**Android APK**](https://simultrans.lunalabs.cn/api/downloads/android/latest)，或访问 [**国内官网（`lunalabs.cn`）**](https://simultrans.lunalabs.cn/welcome/?lang=zh-CN&utm_source=github) / [**国际官网（`vuilabs.ai`）**](https://simultrans.vuilabs.ai/welcome/en/?utm_source=github)；如需私有自托管或二次开发，请继续看下方 60 秒 Docker 启动。

### 60 秒本地启动（BYOK，无需 GPU）

```sh
cp .env.example .env
# 将 DEMO_MODE=false，优先填入 LUNA_API_KEY（注册即送约 10 分钟同传额度，或填 OPENAI_API_KEY / GEMINI_API_KEY）
# 最快启动（直接拉取公开多架构 GHCR 镜像，支持 linux/amd64 + linux/arm64，无需本地编译）：
docker compose -f compose.yaml -f compose.images.yaml up -d
# 或本地源码构建启动：./start.sh
```

Go 后端（`/ws/translate`）统一支持 **[Luna 公共 API](https://simultrans.lunalabs.cn/api-docs)（专用同传，14 种输入 / 19 种输出语言，注册即送约 10 分钟同传额度）**、**OpenAI Realtime API（全球通用 BYOK）**、**Google Gemini Live API（全球通用 BYOK）** 与 **阿里云百炼**，Web、iOS、macOS 与 Android 社区版共用同一工作区。详见 [模型配置与协议](docs/providers.md)（[English](docs/providers.en.md)）和 [流式架构与延迟指南](docs/engineering-streaming.md)。

### 核心能力与使用场景速查

| 能力维度 | 实际支持情况 |
| --- | --- |
| **双语字幕 + 译音语音播报** | 说话同时实时输出原文字幕、目标语译文与低延迟 TTS 译音（官方 Luna API 另支持原声克隆与热词纠错）。 |
| **手机与桌面全平台客户端** | **Web 网页端**、**iOS（SwiftUI）**、**macOS（原生客户端 + 悬浮双语字幕条）**、**Android（Kotlin + Compose）** 全源码开放，均支持接入同一工作区；**Chrome 浏览器插件端**（[#77](https://github.com/VUILabsAI/Luna-Translator/issues/77)）与 **Windows / Linux 桌面端**（[#56](https://github.com/VUILabsAI/Luna-Translator/issues/56)）已纳入规划。 |
| **系统声音实时同传（会议/直播/网课）** | macOS 社区版支持 **ScreenCaptureKit** 直接捕获桌面视频/会议系统音频（免虚拟声卡、自动隔离自身译音），适用于 **Zoom、Microsoft Teams、Google Meet、腾讯会议**、YouTube / B 站直播与网课。 |
| **零 GPU 开源自托管（BYOK）** | 安装 Docker 后 `./start.sh` 60 秒启动，自带 OpenAI Realtime / Google Gemini Live / 阿里云百炼 / Luna API 密钥即可运行，也可免密钥体验 `DEMO_MODE=true` 模拟模式。 |

### 怎么选：官方即用版 vs 开源自托管社区版

| 对比项 | **官方即用版（iOS / macOS / Android / 网页版）** | **开源自托管社区版（Apache-2.0）** |
| --- | --- | --- |
| **最适合谁** | 想在手机或电脑上立刻开箱使用同声传译的个人与会议用户 | 希望自带密钥（BYOK）、内网私有部署或二次开发的开发者与团队 |
| **上手耗时** | **10 秒** — App Store 下载或打开官网即用，无需配置 API Key | **60 秒** — Docker Compose 启动，自行接入 OpenAI / Gemini / Luna / 百炼密钥 |
| **客户端形态** | 成品 iOS App Store（[**大陆**](https://apps.apple.com/cn/app/luna%E5%90%8C%E4%BC%A0/id6806330215) · [**香港**](https://apps.apple.com/hk/app/luna-%E5%90%8C%E5%82%B3/id6806330215) · [**美区**](https://apps.apple.com/us/app/luna-translator/id6806330215)）、[**macOS DMG**](https://simultrans.lunalabs.cn/api/downloads/macos/latest)、[**Android APK**](https://simultrans.lunalabs.cn/api/downloads/android/latest) 与网页版（见[**官网**](https://simultrans.lunalabs.cn/welcome/?lang=zh-CN&utm_source=github)） | 全开源 Web、iOS（Xcode）、macOS（SwiftPM）、Android（Gradle）与 Go 后端 |
| **核心能力** | 官方托管同传模型、源文纠错不断流零积压实时字幕、可定制 macOS 悬浮字幕、原声克隆、多端同步与持续版本更新 | BYOK OpenAI Realtime / Gemini Live / Luna API、进程外零崩溃 OBS `/overlay`、SRT/WebVTT 导出、历史搜索跳播与一键评测 CLI |
| **快速入口** | [**国内官网（`lunalabs.cn`）→**](https://simultrans.lunalabs.cn/welcome/?lang=zh-CN&utm_source=github) · [**国际官网（`vuilabs.ai`）→**](https://simultrans.vuilabs.ai/welcome/en/?utm_source=github) · **iOS：**[大陆](https://apps.apple.com/cn/app/luna%E5%90%8C%E4%BC%A0/id6806330215) / [香港](https://apps.apple.com/hk/app/luna-%E5%90%8C%E5%82%B3/id6806330215) / [美区](https://apps.apple.com/us/app/luna-translator/id6806330215) · [**macOS DMG**](https://simultrans.lunalabs.cn/api/downloads/macos/latest) · [**Android APK**](https://simultrans.lunalabs.cn/api/downloads/android/latest) | [**60 秒 Docker 自托管指南 →**](#安装与快速开始) |

### 为什么选择 Luna Translator？（同类方案横向对比）

| 能力维度 | **Luna Translator（Luna 同传）** | 本地 Whisper / 转写字幕工具 | 会议软件自带字幕（Zoom / Teams / 腾讯会议） | 单一模型 Realtime Demo |
| --- | :---: | :---: | :---: | :---: |
| **实时语音译音播报（S2ST）** | ✅ 双语字幕 + 低延迟译音 | ❌ 通常仅文字字幕 | ❌ 通常仅字幕无同传译音 | ⚠️ 绑定单一厂商 |
| **零本地 GPU 门槛** | ✅ 60 秒 Docker 或 10 秒官方版 | ❌ 吃显存 / CPU 发热高 | ✅ 云端托管 | ✅ 云端 API |
| **多模型自由切换（BYOK）** | ✅ Luna · OpenAI Realtime · Gemini Live · 百炼 | ❌ 仅本地 ASR 管线 | ❌ 锁定单一会议平台 | ❌ 写死单一接口 |
| **全平台原生客户端** | ✅ Web · iOS · macOS（系统音直采 + 悬浮字幕）· Android | ⚠️ 多为命令行或单平台 | ❌ 仅限会议软件内 | ❌ 仅网页原型 |
| **OBS 直播双语字幕** | ✅ 进程外 `/overlay` 永不崩 OBS | ⚠️ 原生插件易致 OBS 崩溃 | ❌ 不支持 | ❌ 不支持 |
| **公开 `FLEURS` / `RealSI` 评测** | ✅ 一键 CLI（`xCOMET` · `MetricX-24`） | ❌ 无统一同传评测 | ❌ 封闭不可复现 | ❌ 无标准评测 |

> **说明**：**Luna 同传（Luna Translator）**由 [VUI Labs](https://simultrans.lunalabs.cn/welcome/?lang=zh-CN&utm_source=github) 团队开源维护，专注于**实时语音到语音同声传译**；与社区中用于日文视觉小说 / Galgame 的文本翻译工具 *LunaTranslator* 为不同项目。

## 边说，边译，边听

*In Real-time, one voice, every language.*

听一场外语分享，向不同语言的听众介绍想法，或与面前的人轮流交谈——Luna Translator 将输入语音转换为原文字幕、目标语言译文与译音，并保留会话，方便之后回听和分享。

这个仓库提供自托管 **Web 前端、Go 后端以及 iOS、macOS、Android 全平台社区客户端**，均可连接同一个自托管工作区。应用通过外部 API 完成实际识别与翻译，本机部署无需 GPU。

## 仓库规划

Luna Translator 正在围绕**模型无关的同传流式内核**（统一 Go 中继 `/ws/translate` + 开放协议），向**全场景开源同声传译解决方案**演进，覆盖跨国会议与双向通话、OBS 直播、1 对 N 听课与峰会、面对面对话及会后知识沉淀。

### 客户端开源与端位规划

| 客户端 | 状态 | 社区版范围 |
|---|---|---|
| Web | **已开源** | 单人同传、中英双向对话、实时译音倍速（`0.75x–1.5x`）、历史关键词搜索与时间戳跳播、**SRT / WebVTT 导出**、切后台自动暂停、静音提醒、OBS `/overlay` 与可撤销分享。查看 [Web 源码](web/) 或 [自托管指南](#安装与快速开始)。 |
| iOS | **已开源** | 原生 SwiftUI 客户端，支持单人快速同传、麦克风收音、实时字幕和译音播放。查看 [iOS 源码](ios/) 或 [Xcode 构建指南](ios/README.md)。 |
| Android | **已开源** | Kotlin + Jetpack Compose 原生客户端，复用核心音频引擎（`AudioRecord` 重采样、`AudioTrack` 断流恢复与前台麦克风服务），直连自托管工作区。查看 [Android 源码](android/) 或 [构建指南](android/README.md)。 |
| macOS | **已开源** | 独立 Swift 5.9 工程（`LunaCommunityMac` 原生客户端 + `LunaAudioHelper` 音频与字幕引擎），支持麦克风、ScreenCaptureKit 系统音频直采与桌面置顶双语悬浮字幕。查看 [macOS 源码](macos/) 或 [构建指南](macos/README.md)。 |
| Chrome 插件端 | **规划中**（[#77](https://github.com/VUILabsAI/Luna-Translator/issues/77)） | Manifest V3 浏览器扩展，基于 `chrome.tabCapture` + Offscreen AudioWorklet 免虚拟声卡直采标签页音频，在 YouTube、Google Meet、Zoom 网页版、网课与直播页提供可拖拽悬浮双语字幕与译音播放/原声压低，跨 Windows / macOS / Linux / ChromeOS 零驱动开箱即用。 |
| Windows / Linux | **规划中**（[#56](https://github.com/VUILabsAI/Luna-Translator/issues/56)） | 原生桌面端，基于 WASAPI Loopback（Windows）/ PipeWire & PulseAudio（Linux）捕获系统音频，提供置顶透明双语悬浮字幕。 |

全平台社区客户端都可以在模拟模式下运行。真实识别与翻译需要在社区后端配置模型服务。

### 全场景同声传译路线图

| 优先级 | 场景板块 | 计划开源能力与交付物 | 关联 Issue |
|---|---|---|---|
| **P0** | **同传模型与流式引擎底座** | **Gemini Live（BYOK）** 适配（**已交付** [#64](https://github.com/VUILabsAI/Luna-Translator/pull/64)）、**全本地开源管线**（Whisper/SenseVoice + 本地 LLM + Kokoro/Piper TTS）、可插拔 **TEN/Silero VAD**、防闪烁/防重复字幕、翻译护栏与端到端延迟观测。 | [#46](https://github.com/VUILabsAI/Luna-Translator/issues/46), [#55](https://github.com/VUILabsAI/Luna-Translator/issues/55) |
| **P0** | **[跨国会议与双向通话同传](solutions/calls/README.md)** | **虚拟麦克风路由**（`BlackHole` / `VB-CABLE` / `PipeWire`），将译音直接注入 Zoom、Teams、Google Meet、腾讯会议与飞书，并提供音频源诊断。 | [#49](https://github.com/VUILabsAI/Luna-Translator/issues/49) |
| **P0** | **[多语直播同传（OBS）](solutions/livestream/README.md)** | **已交付**：进程外 **OBS Browser Source** 透明双语字幕源（`/overlay` + `/ws/overlay`），通过 Go Relay 独立运行，彻底规避原生 C++ OBS 插件崩溃问题。 | [#45](https://github.com/VUILabsAI/Luna-Translator/issues/45) |
| **P0** | **端位扩展（Chrome 插件/桌面）与字幕导出** | **已交付**：一键 **SRT / WebVTT** 标准字幕导出（[#92](https://github.com/VUILabsAI/Luna-Translator/pull/92)，关闭 [#42](https://github.com/VUILabsAI/Luna-Translator/issues/42)）。**规划中**：**Chrome 浏览器插件端**（`chrome.tabCapture` 标签页音轨 + 页内双语悬浮字幕）、**Windows / Linux** 桌面端（WASAPI / PipeWire 系统音频 + 悬浮双语字幕）与会中术语表即时纠错。 | [#77](https://github.com/VUILabsAI/Luna-Translator/issues/77), [#56](https://github.com/VUILabsAI/Luna-Translator/issues/56), [#42](https://github.com/VUILabsAI/Luna-Translator/issues/42), [#51](https://github.com/VUILabsAI/Luna-Translator/issues/51) |
| **P1** | **[听课/峰会 1 对 N](solutions/classroom/README.md) 与面对面对话** | **扫码免安装 1 对 N 多语广播房间**（观众浏览器自选语种），以及支持**自动语种检测（Auto-LID）**的移动端/Web 分屏双向对话模式。 | [#57](https://github.com/VUILabsAI/Luna-Translator/issues/57), [#58](https://github.com/VUILabsAI/Luna-Translator/issues/58) |
| **P1** | **[多人会议](solutions/meeting/README.md) 与会后知识沉淀** | **实时说话人分离**、混合会议回声去重、**结构化 AI 会议纪要**（双语原话定位 + 逐句录音回放）与会后二阶段字幕校准。 | [#59](https://github.com/VUILabsAI/Luna-Translator/issues/59), [#50](https://github.com/VUILabsAI/Luna-Translator/issues/50), [#51](https://github.com/VUILabsAI/Luna-Translator/issues/51) |
| **P1** | **声音克隆、OBS 独立音轨与开放分发** | **原声保留 / 零样本声音克隆**适配器、**OBS 独立翻译音轨**、弱网端侧回退字幕，以及 **Homebrew / Release APK / F-Droid** 开放包分发。 | [#60](https://github.com/VUILabsAI/Luna-Translator/issues/60), [#61](https://github.com/VUILabsAI/Luna-Translator/issues/61), [#62](https://github.com/VUILabsAI/Luna-Translator/issues/62), [#51](https://github.com/VUILabsAI/Luna-Translator/issues/51) |
| **P2** | **垂直实时扩展场景** | 会议实时回复提词器、低占用游戏语音悬浮字幕与本地音视频批量转译配音。 | [#51](https://github.com/VUILabsAI/Luna-Translator/issues/51) |

[完整优先级路线图与需求来源](docs/roadmap.zh-CN.md)（[English](docs/roadmap.md)） · [现有场景指南](solutions/README.md) · [开放认领的 `help wanted` Issue](https://github.com/VUILabsAI/Luna-Translator/issues?q=is%3Aissue+is%3Aopen+label%3A%22help+wanted%22)

<details>
<summary><strong>社区版界面模拟演示（无需 API Key）</strong></summary>

[![Web 社区版模拟会话记录：中英示例字幕与音频回放控件](docs/assets/community-web-demo.jpg)](docs/assets/community-web-demo.mp4)

[观看模拟界面录屏（MP4）](docs/assets/community-web-demo.mp4)：在默认 `DEMO_MODE=true` 下用 WAV 输入体验字幕、历史记录和回放流程（示例字幕由模拟模式生成）。真实语音同传效果请直接查看顶部的 [真实同传演示](#真实同传演示)。

</details>

## 公开评测基准

**FLEURS · RealSI · xCOMET · MetricX-24** —— 我们认为「最快、最准、最贴合场景」必须用**公开可复现的数据说话**。Luna Translator 内置开放同传评测框架与零依赖 Node 22+ 自动化 CLI，可在同一套 `/ws/translate` 真实语速推流条件下横向对比 **Luna 公共 API**、**OpenAI Realtime API**、**Google Gemini Live API** 与 **阿里云百炼**。

| 评测赛道 | 公开数据集 / 场景 | 标准化指标 | 必交可审计产物 |
| --- | --- | --- | --- |
| **赛道 1 · 多语种基准** | **Google FLEURS**（102 种语言） | **xCOMET**（`[0, 1]` ↑）· **MetricX-24**（`[0, 25]` ↓） | `dataset-manifest.jsonl` + `raw-events.jsonl` |
| **赛道 2 · 实时同传延迟** | **RealSI**（真实同传流式场景） | **TTFT** / **TTFA** / **RTF**（P50 & P90） | `predictions.jsonl` + `scores-xcomet*.json` |
| **赛道 3 · 语音翻译语料** | **CoVoST 2 · MuST-C · CVSS** | 译文质量 + 流式稳定性与完整度 | `scores-metricx24.jsonl` + `summary.json` |
| **赛道 4 · 真实业务场景** | 会议、讲座、口音、中英夹杂与专有名词 | 延迟 + 术语准确率 + 人工听感回放 | 完整可复现结果包（`config.json` + `README.md`） |

```sh
# 零 npm 依赖一键跑通本地同传中继评测（Node 22+）：
node benchmarks/scripts/run-benchmark.mjs \
  --providers luna --track fleurs --source zh --target en \
  --password-file data/admin-password \
  --manifest path/to/dataset-manifest.jsonl --out results/luna-fleurs-zh-en
```

**[评测指南与数据规范](benchmarks/README.zh-CN.md)**（[English](benchmarks/README.md)） · **[同传模型评测专区（Discussion #95）](https://github.com/VUILabsAI/Luna-Translator/discussions/95)** · **[提交你的评测报告](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml)** · **[多 API 评测追踪（#90）](https://github.com/VUILabsAI/Luna-Translator/issues/90)**

## 最新动态

- **2026-12-12 · [v0.3.3](https://github.com/VUILabsAI/Luna-Translator/releases/tag/v0.3.3)** · 合入 **5 项社区开发者贡献的 Web 实用升级**——一键导出 **SRT / WebVTT 字幕**（[#92](https://github.com/VUILabsAI/Luna-Translator/pull/92) `@Jaym-0`，关闭 [#42](https://github.com/VUILabsAI/Luna-Translator/issues/42)）、**历史会话关键词搜索与时间戳跳播**（[#89](https://github.com/VUILabsAI/Luna-Translator/pull/89) `@JuanMCanchala`，关闭 [#73](https://github.com/VUILabsAI/Luna-Translator/issues/73)）、**切后台 60 秒自动暂停对话采集**（[#83](https://github.com/VUILabsAI/Luna-Translator/pull/83) `@zy19940510`，关闭 [#67](https://github.com/VUILabsAI/Luna-Translator/issues/67)）、**开麦 5 秒静音非阻塞提示**（[#88](https://github.com/VUILabsAI/Luna-Translator/pull/88) `@TssHack`，关闭 [#71](https://github.com/VUILabsAI/Luna-Translator/issues/71)）及 **停止采集尾部补零防尾句截断**（[#82](https://github.com/VUILabsAI/Luna-Translator/pull/82) `@Gamttae`，关闭 [#68](https://github.com/VUILabsAI/Luna-Translator/issues/68)）；同步发布 **公开同传评测框架与一键自动化 CLI**（`FLEURS` · `RealSI` · `xCOMET` · `MetricX-24`，[#93](https://github.com/VUILabsAI/Luna-Translator/pull/93)、[#94](https://github.com/VUILabsAI/Luna-Translator/pull/94)、[#97](https://github.com/VUILabsAI/Luna-Translator/pull/97)、[Discussion #95](https://github.com/VUILabsAI/Luna-Translator/discussions/95)），并打通国内/国际双官网与美/港/大陆 iOS App Store 及 macOS/Android 官方直链。
- **2026-12-11 · [v0.3.2](https://github.com/VUILabsAI/Luna-Translator/releases/tag/v0.3.2)** · 交付进程外 **OBS Browser Source 透明双语字幕源**（`/overlay` + `/ws/overlay`，[#75](https://github.com/VUILabsAI/Luna-Translator/pull/75)，关闭 [#45](https://github.com/VUILabsAI/Luna-Translator/issues/45)），加固 `/ws/translate` 鉴权前会话槽位安全（[GHSA-w7vj-vf9m-5r9j](https://github.com/VUILabsAI/Luna-Translator/security/advisories/GHSA-w7vj-vf9m-5r9j)，[#81](https://github.com/VUILabsAI/Luna-Translator/pull/81)），新增 Web 实时译音倍速调节（`0.75x–1.5x`，[#79](https://github.com/VUILabsAI/Luna-Translator/pull/79) `@JuanMCanchala`），同步 macOS 悬浮字幕与 Web 长会话性能修复（[#80](https://github.com/VUILabsAI/Luna-Translator/pull/80)），并在 Release 自动附带 Android APK 与 macOS Universal 客户端包（[#76](https://github.com/VUILabsAI/Luna-Translator/pull/76)）。
- **2026-12-10 · [v0.3.1](https://github.com/VUILabsAI/Luna-Translator/releases/tag/v0.3.1)** · 新增 **Google Gemini Live API（BYOK）** 实时语音同传适配器（`backend/providers/gemini/`），由社区开发者 `@JuanMCanchala` 贡献合入（[#64](https://github.com/VUILabsAI/Luna-Translator/pull/64)，关闭 [#41](https://github.com/VUILabsAI/Luna-Translator/issues/41)），同步四端 `Gemini Live` 显示名（[#65](https://github.com/VUILabsAI/Luna-Translator/pull/65)）并发布多架构 `:0.3.1` GHCR 镜像。
- **2026-12-10 · [v0.3.0](https://github.com/VUILabsAI/Luna-Translator/releases/tag/v0.3.0)** · 正式开源原生 **macOS**（[`macos/`](macos/README.md)）与 **Android**（[`android/`](android/README.md)）社区版客户端，公开多架构 GHCR 容器镜像，并发布[全场景同声传译开源路线图](docs/roadmap.zh-CN.md)。
- **2026-12-10 · [v0.2.1](https://github.com/VUILabsAI/Luna-Translator/releases/tag/v0.2.1)** · 发布多架构 GHCR 容器镜像（`compose.images.yaml`）与 Web 实时同传快捷键（`M` 静音、`Space` 暂停/继续），由社区开发者 `@JuanMCanchala` 与 `@krsumit193-crypto` 贡献合入。
- **2026-12-09 · [v0.2.0](https://github.com/VUILabsAI/Luna-Translator/releases/tag/v0.2.0)** · 新增全球通用 **OpenAI Realtime API（BYOK）** 适配器、60 秒快速启动指南与流式架构延迟文档。

<details>
<summary>历史版本动态（v0.1.0–v0.1.5）</summary>

- **v0.1.5** · Web 中英德界面切换、百炼多语种输入，以及 Luna 粤语字幕、译音与回放。[发布说明](docs/release-v0.1.5.md#中文)
- **2026-12-04 · [v0.1.4](https://github.com/VUILabsAI/Luna-Translator/releases/tag/v0.1.4)** · 社区版安全维护更新，升级 WebSocket 依赖和 Go 工具链。[发布说明](docs/release-v0.1.4.md)
- **2026-12-03 · [v0.1.3](https://github.com/VUILabsAI/Luna-Translator/releases/tag/v0.1.3)** · 首次在发行包中提供 [iOS 社区版源码](ios/README.md)。社区 Web 按录音开始时间保存和排序历史记录，支持导出 TXT，并在语音识别中断或上游连接失败时显示提示。[发布说明](docs/release-v0.1.3.md)
- **2026-11-29 · main** · 自托管 Web 的浏览器标题、登录页和会话分享入口统一使用「Luna 同传」，iOS 社区版同步更新简体中文工作区名称。
- **2026-11-27 · main** · 社区 Web 修复原文识别重连后字幕停止更新的问题，Welcome 页更新简繁品牌名。Go 后端的 Luna Bearer 适配器改用结构化术语词对，VAD 默认关闭。[模型配置与协议](docs/providers.md)
- **2026-11-24 · [v0.1.2](https://github.com/VUILabsAI/Luna-Translator/releases/tag/v0.1.2)** · 参考 iOS 1.0.11（131）与 Android 87 的历史加载优化，社区 Web 先显示服务端已有记录，在后台补存并刷新列表。历史详情可重新检查暂缺的音轨，保留已可播放的音频。晚到的浏览器检查点不会覆盖已完成的记录。社区 Web 沿用 iOS 1.0.11（128）的界面样式。
- **2026-11-23 · [v0.1.1](https://github.com/VUILabsAI/Luna-Translator/releases/tag/v0.1.1)** · 新增四个双语场景指南和 Go Quickstart。听课示例附带真实中译英的译文和译音。公开发行包已通过干净环境的 Docker Compose 启动、WAV 输入和浏览器回放验收。[验收记录](docs/validation.md#v011)
- **2026-10-30 · [v0.1.0](https://github.com/VUILabsAI/Luna-Translator/releases/tag/v0.1.0)**：发布首个 Web + Go 后端社区版，提供 Docker Compose 启动、Luna / 百炼适配、历史与音频归档、可撤销分享，以及独立的公开 CI。

</details>

## 从实时交流，到回听分享

| 场景 | 如何使用 |
|---|---|
| 单人同传 | 选择输入和目标语言，查看原译文并播放译音；一次最多选择 3 种目标语言。 |
| 面对面对话 | 中英双方轮流发言，切换当前发言方，上下两侧分别查看对应语言字幕。 |
| 会后回听 | 打开历史，查看已保存文字，播放或下载原音与译音 WAV。 |
| 分享记录 | 为历史生成限时快照链接，接收者无需工作区密码即可查看；可随时撤销。 |
| 开发与联调 | 无模型密钥时走模拟流程，也可用 PCM16 WAV 按实时速度复现同传链路。 |

### 核心能力

- **实时字幕与译音**：支持中文 / 英文输入；目标语言由 Luna 公共 API 提供，最多同时输出 3 种。
- **单人和双向交互**：快速开始或中英轮流对话，保留双方的文字与音轨。
- **完整会话记录**：本地数据卷持久保存历史与音频，支持浏览、回放、下载和删除。
- **可撤销分享**：生成最长 30 天的分享快照；撤销链接或删除原记录后，链接失效。
- **可扩展服务接入**：通过应用层适配器调用 Luna 同传、百炼 ASR 与 Embedding。
- **独立部署**：两个容器、一个数据卷、自动生成工作区密码，无需外部数据库或短信平台。

## 参考架构

![Luna Translator 社区版架构：浏览器、Go 后端、外部模型 API 与持久化数据卷](docs/assets/architecture.svg)

模型凭据保留在后端。浏览器负责采集和播放，后端负责服务编排与数据保存。完整接口和数据生命周期见 [架构说明](docs/architecture.md) 与 [服务协议](docs/providers.md)。

## 安装与快速开始

> 社区版可在本机运行模拟体验，无需模型 API Key。只需要调用 API 时，可以直接看 [Go API 快速开始](examples/quickstart/README.md)：示例直连国内同传 v3，使用 `X-API-Key`。社区版通过 [Bearer 模型适配器](docs/providers.md#luna-公共-api)接入自己的模型服务。

### 1. 下载项目

安装 [Docker Engine / Docker Desktop 与 Compose](https://docs.docker.com/compose/install/)，然后克隆仓库：

```sh
git clone https://github.com/VUILabsAI/Luna-Translator.git
cd Luna-Translator
```

也可以从 [Releases](https://github.com/VUILabsAI/Luna-Translator/releases) 下载 ZIP 或 tar.gz 并解压；同页提供 SHA-256 校验文件。

### 2. 一条命令启动

**最快方式（直接拉取公开多架构 GHCR 镜像，支持 `linux/amd64` + `linux/arm64`，免本地编译）：**

```sh
docker compose -f compose.yaml -f compose.images.yaml up -d
```

**或本地源码构建启动**（脚本会自动等待健康检查并打印工作区密码）：

macOS / Linux：

```sh
sh ./start.sh
```

Windows PowerShell：

```powershell
./start.ps1
```

打开 <http://localhost:8088> 登录即可体验（使用 `compose.images.yaml` 时，可通过 `docker compose exec backend cat /data/admin-password` 查看自动生成的工作区密码）。

Docker 部署无需本机安装 Node.js 或 Go。需要自定义端口、远程 HTTPS、备份或升级时，参见 [部署指南](docs/deployment.md)。

> **默认模拟模式**只显示固定示例字幕和提示音，不会识别或翻译实际语音。模拟音频进入本机后端；接入真实服务后，音频才会发送给所配置的提供方。

### 3. 试用一次会话

选择输入和输出语言，点击「开始同传」，完成音频授权后开始说话。也可先选择无压缩 PCM16 WAV，按实时速度发送测试音频。会话完成后，可以查看历史、回放音频或生成分享链接；面对面交流时切换「对话」模式。

## 接入模型服务

各项能力可以按需配置：

| 能力 | 推荐服务 | 接入准备 | 在社区版中的用途 |
|---|---|---|---|
| **专用同传（首选）** | **[Luna 公共 API](https://simultrans.lunalabs.cn/api-docs)** | `LUNA_API_KEY`（注册即送约 10 分钟额度） | 支持 **14 种输入语言、19 种输出语言**（见 [API 文档](https://simultrans.lunalabs.cn/api-docs)）；实时译文与合成语音（含粤语音轨）、术语热词与可选 VAD。 |
| 全球通用 BYOK 同传 | [OpenAI Realtime API](docs/providers.md#openai-realtime-api全球通用-byok) | `OPENAI_API_KEY` | 18 种输入/输出语言实时语音同传，服务端自动完成 `16 kHz → 24 kHz` 重采样与并行原文转写。 |
| 全球通用 BYOK 同传 | [Google Gemini Live API](docs/providers.md#google-gemini-live-api全球通用-byok) | `GEMINI_API_KEY` | 直接推流 `16 kHz` PCM16（`gemini-4-live-translate`），输出 24 kHz 译音，支持源语种自动识别与可选预设音色。 |
| 原文识别 | [百炼 `qwen3-asr-flash-realtime`](https://help.aliyun.com/zh/model-studio/real-time-speech-recognition-user-guide) | API Key、工作空间与地域 | 为 Luna 链路补充原文字幕。 |
| 可选翻译服务 | [百炼 Qwen LiveTranslate](https://help.aliyun.com/en/model-studio/qwen3-5-livetranslate-flash-realtime) | API Key、工作空间与地域 | Web 单人同传支持中、英、德、西、意、瑞典、法、荷兰和丹麦语输入。 |
| 向量评分 | [百炼 `text-embedding-v4`](https://help.aliyun.com/zh/model-studio/text-embedding-synchronous-api) | API Key 与 Embedding 完整接口地址 | 通过后端接口计算整段原译文相似度，供开发者调用与扩展。 |

先复制配置示例（macOS / Linux 使用 `cp .env.example .env`；PowerShell 使用 `Copy-Item .env.example .env`），再编辑 `.env`：

```dotenv
# 方案 1（首选，专用同传）：Luna 公共 API — 支持 14 种输入、19 种输出语言，含粤语音轨、术语热词与可选 VAD（注册即送约 10 分钟同传额度）。
# API 文档与密钥申请：https://simultrans.lunalabs.cn/api-docs
DEMO_MODE=false
LUNA_API_KEY=your-luna-api-key
# 可选热词与推理侧 VAD：
# LUNA_ENABLE_VAD=false
# LUNA_HOTWORDS='[{"source":"西湖","target":"West Lake"}]'

# 方案 2（全球通用 BYOK）：OpenAI Realtime API，只填 OPENAI_API_KEY 即可开箱跑通。
# OPENAI_API_KEY=your-openai-api-key
# OPENAI_REALTIME_MODEL=gpt-realtime
# OPENAI_REALTIME_VOICE=alloy

# 方案 3（全球通用 BYOK）：Google Gemini Live API，只填 GEMINI_API_KEY 即可开箱跑通。
# GEMINI_API_KEY=your-gemini-api-key
# GEMINI_LIVE_MODEL=gemini-4-live-translate
# GEMINI_LIVE_VOICE=

# 方案 4：可选百炼原文识别。设为 true 同时启用 LiveTranslate。
ENABLE_BAILIAN_TRANSLATE=false
DASHSCOPE_API_KEY=
DASHSCOPE_WORKSPACE_ID=
DASHSCOPE_REGION=cn-beijing
```

> [!NOTE]
> **欢迎参与多模型同传横向评测与数据集共建（`FLEURS` · `RealSI` · `CoVoST 2` · 真实场景）**：在 `.env` 中同时填入 `LUNA_API_KEY` 与其他服务商密钥后，即可在设置中自由切换、用同一段 16 kHz WAV 录音横向对比首字延迟（`TTFT`）、译音延迟（`TTFA`）、长流滞后（`StreamLAAL`）、术语命中率与 14 输入 / 19 输出语种表现。查看 [**同传模型评测框架（`benchmarks/`）**](benchmarks/README.zh-CN.md)、[**提交评测报告表单**](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml)，或参与 [**Issue #90**](https://github.com/VUILabsAI/Luna-Translator/issues/90) 与 [**Discussions 讨论区**](https://github.com/VUILabsAI/Luna-Translator/discussions)！

重新运行启动脚本以应用配置。更多参数（热词、VAD、粤语音轨、自定义 Realtime 网关与协议细节）见 [模型配置与协议](docs/providers.md)（[English](docs/providers.en.md)）及 [流式架构与延迟指南](docs/engineering-streaming.md)。自己的 `.env` 和密钥应留在本机，不提交到仓库或公开 Issue。

## 本地开发

需要 **Node.js 22.12+、Go 1.26.11+**。在仓库根目录安装依赖：

```sh
npm ci
```

macOS / Linux 在一个终端启动模拟后端：

```sh
DATA_DIR="$PWD/data" DEMO_MODE=true go -C backend run .
```

在另一个终端启动前端：

```sh
npm run dev --workspace web
```

打开 <http://localhost:5173>。首次生成的工作区密码位于 `data/admin-password`；前端通过 Vite 代理连接本机 `8080` 后端。

构建与检查：

```sh
npm run build
npm test
go -C backend test -race ./...
python3 scripts/check-public-content.py
```

| 目录 | 内容 |
|---|---|
| `web/` | Web 页面、音频交互、历史与分享界面。 |
| [`ios/`](ios/README.md) | SwiftUI iOS 客户端、原生音频和模拟器测试。 |
| [`macos/`](macos/README.md) | SwiftUI macOS 客户端、ScreenCaptureKit 系统音频捕获、悬浮双语字幕与原生音频引擎。 |
| [`android/`](android/README.md) | Kotlin + Jetpack Compose Android 客户端与原生音频核心引擎。 |
| `packages/core/`、`packages/ui-shared/` | 共享文本状态、协议与浏览器音频逻辑。 |
| `backend/community/` | 独立工作区 API、会话编排与持久化。 |
| `backend/providers/` | 外部模型服务客户端适配器。 |
| [`benchmarks/`](benchmarks/README.zh-CN.md) | 实时同传模型评测基准框架（`FLEURS`、`RealSI`、`CoVoST 2`）、报告模板与社区榜单。 |
| [`solutions/`](solutions/README.md) | 会议、听课、直播和通话的场景指南与接入范围。 |
| [`examples/quickstart/`](examples/quickstart/README.md) | 可运行的国内同传 v3 Go 示例。 |
| `docs/` | 架构、部署、服务接入、验收与路线图。 |

## 部署范围与验收说明

社区版面向**单工作区部署**。使用同一部署密码的人共享历史与模型额度。不同用户需要独立部署，远程浏览器麦克风需要有效 HTTPS。

已完成真实合成语音的中译英 / 英译中、浏览器历史与分享、容器启动和公开 CI 验证。真人麦克风、耳机 / 回声、Safari / Edge、Windows 实机及长会话负载尚未完成验收，具体记录见 [验证说明](docs/validation.md) 与 [全场景同声传译路线图](docs/roadmap.zh-CN.md)。

## 官方网页版与产品介绍

| 地区 | 官方网站（Welcome） | 官方网页版 |
|---|---|---|
| 中国大陆（`lunalabs.cn`） | [国内官网（简体中文）](https://simultrans.lunalabs.cn/welcome/?lang=zh-CN&utm_source=github) | [打开大陆网页版](https://simultrans.lunalabs.cn/) |
| 国际通用（`vuilabs.ai`） | [国际官网（English）](https://simultrans.vuilabs.ai/welcome/en/?utm_source=github) | [打开国际网页版](https://simultrans.vuilabs.ai/) |
| 美国（北美） | [北美官网（English）](https://simultrans.vuilabs.ai/us/welcome/?lang=en&utm_source=github) | [打开北美网页版](https://simultrans.vuilabs.ai/us/) |

官方网页版与独立部署的社区工作区使用各自的账号和数据。国际和北美网页版需要先登录。官方 API 的能力和协议另见[国内同传 API 文档](https://doc.vuilabs.cn/api-reference/realtime-interpretation/)。

### 官方移动端预览

<p>
  <img src="docs/assets/official-android-preview.jpg" alt="Android 1.0.11（90）访客首页与快速同传入口（模拟器截图）" width="205" />
</p>

29 秒 iPhone 真机中译英实时同传演示请直接查看顶部 [真实同传演示](#真实同传演示)。上方 Android 图片来自 1.0.11（90）构建的模拟器。

官方 iOS App 现已上架 [**中国大陆 App Store**](https://apps.apple.com/cn/app/luna%E5%90%8C%E4%BC%A0/id6806330215)、[**中国香港 App Store**](https://apps.apple.com/hk/app/luna-%E5%90%8C%E5%82%B3/id6806330215) 与 [**美区 App Store**](https://apps.apple.com/us/app/luna-translator/id6806330215)；官方桌面与安卓安装包可直接下载 [**macOS DMG**](https://simultrans.lunalabs.cn/api/downloads/macos/latest) 与 [**Android APK**](https://simultrans.lunalabs.cn/api/downloads/android/latest)，完整产品详情请访问 [国内官网（`lunalabs.cn`）](https://simultrans.lunalabs.cn/welcome/?lang=zh-CN&utm_source=github) 或 [国际官网（`vuilabs.ai`）](https://simultrans.vuilabs.ai/welcome/en/?utm_source=github)。自托管开源客户端构建指南见 [iOS](ios/README.md)、[macOS](macos/README.md) 与 [Android](android/README.md)。

## FAQ 与排障

- **没有 API Key 能运行吗？** 可以。默认模拟模式无需模型凭据，可体验字幕、历史和分享流程；真实翻译见[模型接入](#接入模型服务)。
- **启动失败或端口被占用？** 用 `docker compose logs` 查日志，必要时在 `.env` 中修改 `PORT`。更多问题见[部署排障](docs/deployment.md#常见问题)。
- **无法使用麦克风？** 检查浏览器权限；远程访问需要 HTTPS。也可选择无压缩 PCM16 WAV 文件测试。

## 项目状态

<p>
  <a href="https://github.com/VUILabsAI/Luna-Translator/stargazers"><img src="https://img.shields.io/github/stars/VUILabsAI/Luna-Translator?style=flat-square&logo=github&label=Stars&color=6E40C9" alt="GitHub Stars" /></a>
  <a href="https://github.com/VUILabsAI/Luna-Translator/releases/latest"><img src="https://img.shields.io/github/v/release/VUILabsAI/Luna-Translator?style=flat-square&label=Release&color=6E40C9" alt="最新社区版发行版本" /></a>
  <a href="#安装与快速开始"><img src="https://img.shields.io/badge/Docker%20Compose-self--hosted-6E40C9?style=flat-square&logo=docker&logoColor=white" alt="通过 Docker Compose 自托管" /></a>
  <a href="https://github.com/VUILabsAI/Luna-Translator/actions/workflows/ci.yml"><img src="https://github.com/VUILabsAI/Luna-Translator/actions/workflows/ci.yml/badge.svg?branch=main" alt="Community checks" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-Apache_2.0-blue.svg" alt="License: Apache-2.0" /></a>
  <img src="https://img.shields.io/github/languages/top/VUILabsAI/Luna-Translator" alt="仓库主要语言" />
</p>

### Trendshift 官方成就

Luna 在 [Trendshift 官方成就页](https://trendshift.io/repositories/379533#achievements) 获得以下排名。

| 榜单 | 名次 | 首次获得 |
|---|---:|---|
| TypeScript 日榜 | **第 1 名** | 2026-11-29 |
| 全语言日榜 | **第 12 名** | 2026-11-29 |
| TypeScript 周榜 | **第 6 名** | [2026 年第 49 周](https://trendshift.io/weekly/2026/49?language=TypeScript) |

下方榜单记录汇总另有时间戳的实时榜单历史最佳名次与 GitHub 主题排名。

<p>
  <a href="https://trendshift.io/repositories/379533#achievements"><img src="https://trendshift.io/api/badge/trendshift/repositories/379533/daily" alt="Trendshift 官方成就：全语言日榜" width="250" /></a>
  <a href="https://trendshift.io/repositories/379533#achievements"><img src="https://trendshift.io/api/badge/trendshift/repositories/379533/weekly?language=TypeScript" alt="Trendshift 官方成就 · TypeScript 周榜第 6 名" width="250" /></a>
</p>

### 榜单记录

<!-- rankings:records:start -->
<!-- 由 scripts/readme-badges.mjs 生成，请修改 docs/rankings.json 后重新运行 -->

Trendshift 官方成就置顶。 每个榜单展示已核验的历史最佳。按名次从高到低排列，同名次优先展示全站榜，再按获得时间从新到旧。GitHub 主题按累计 Star 排序。

| 名次 | 获得时间（UTC） | 徽章 | 说明 |
|---:|---|---|---|
| **#1** | 2026-11-29 | <a href="https://trendshift.io/repositories/379533#achievements"><img src="https://trendshift.io/api/badge/trendshift/repositories/379533/daily?language=TypeScript" alt="Trendshift 官方成就 · TypeScript 日榜" width="230" /></a> | Trendshift 日榜 · TypeScript · 官方成就 |
| **#1** | 2026-12-10 04:46:11 | <a href="https://github.com/topics/ai-translator?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-ai-translator-1-zh-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-ai-translator-1-zh.svg" alt="#1 Repository Of AI 翻译器 · GitHub 主题榜 · 按 Star 排序" width="255" height="60" /></picture></a> | GitHub 主题 · ai-translator |
| **#1** | 2026-12-09 18:30:56 | <a href="https://github.com/topics/voice-translator?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-voice-translator-1-zh-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-voice-translator-1-zh.svg" alt="#1 Repository Of 语音翻译器 · GitHub 主题榜 · 按 Star 排序" width="255" height="60" /></picture></a> | GitHub 主题 · voice-translator |
| **#1** | 2026-12-09 18:30:50 | <a href="https://github.com/topics/simultaneous-interpreting?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-simultaneous-interpreting-1-zh-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-simultaneous-interpreting-1-zh.svg" alt="#1 Repository Of 同声传译 · GitHub 主题榜 · 按 Star 排序" width="255" height="60" /></picture></a> | GitHub 主题 · simultaneous-interpreting |
| **#1** | 2026-12-09 18:30:48 | <a href="https://github.com/topics/openai-realtime?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-openai-realtime-1-zh-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-openai-realtime-1-zh.svg" alt="#1 Repository Of OpenAI Realtime · GitHub 主题榜 · 按 Star 排序" width="255" height="60" /></picture></a> | GitHub 主题 · openai-realtime |
| **#1** | 2026-12-09 18:30:47 | <a href="https://github.com/topics/meeting-translator?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-meeting-translator-1-zh-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-meeting-translator-1-zh.svg" alt="#1 Repository Of 会议翻译 · GitHub 主题榜 · 按 Star 排序" width="255" height="60" /></picture></a> | GitHub 主题 · meeting-translator |
| **#1** | 2026-12-09 18:30:45 | <a href="https://github.com/topics/live-translate?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-live-translate-1-zh-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-live-translate-1-zh.svg" alt="#1 Repository Of 实时同译 · GitHub 主题榜 · 按 Star 排序" width="255" height="60" /></picture></a> | GitHub 主题 · live-translate |
| **#1** | 2026-12-09 18:30:44 | <a href="https://github.com/topics/audio-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-audio-translation-1-zh-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-audio-translation-1-zh.svg" alt="#1 Repository Of 音频翻译 · GitHub 主题榜 · 按 Star 排序" width="255" height="60" /></picture></a> | GitHub 主题 · audio-translation |
| **#1** | 2026-12-09 09:26:11 | <a href="https://github.com/topics/speech-to-speech?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-speech-to-speech-1-zh-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-speech-to-speech-1-zh.svg" alt="#1 Repository Of 语音到语音 · GitHub 主题榜 · 按 Star 排序" width="255" height="60" /></picture></a> | GitHub 主题 · speech-to-speech |
| **#1** | 2026-12-06 14:35:57 | <a href="https://github.com/topics/translation-api?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-translation-api-1-zh-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-translation-api-1-zh.svg" alt="#1 Repository Of 翻译 API · GitHub 主题榜 · 按 Star 排序" width="255" height="60" /></picture></a> | GitHub 主题 · translation-api |
| **#1** | 2026-12-06 14:35:56 | <a href="https://github.com/topics/voice-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-voice-translation-1-zh-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-voice-translation-1-zh.svg" alt="#1 Repository Of 语音翻译 · GitHub 主题榜 · 按 Star 排序" width="255" height="60" /></picture></a> | GitHub 主题 · voice-translation |
| **#1** | 2026-12-06 00:25:44 | <a href="https://github.com/topics/simultaneous-interpretation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-simultaneous-interpretation-1-zh-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-simultaneous-interpretation-1-zh.svg" alt="#1 Repository Of 同声传译 · GitHub 主题榜 · 按 Star 排序" width="255" height="60" /></picture></a> | GitHub 主题 · simultaneous-interpretation |
| **#1** | 2026-12-06 00:25:42 | <a href="https://github.com/topics/live-captions?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-live-captions-1-zh-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-live-captions-1-zh.svg" alt="#1 Repository Of 实时字幕 · GitHub 主题榜 · 按 Star 排序" width="255" height="60" /></picture></a> | GitHub 主题 · live-captions |
| **#1** | 2026-11-29 00:05:40 | <a href="https://github.com/topics/live-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-live-translation-1-zh-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-live-translation-1-zh.svg" alt="#1 Repository Of 现场翻译 · GitHub 主题榜 · 按 Star 排序" width="255" height="60" /></picture></a> | GitHub 主题 · live-translation |
| **#1** | 2026-11-28 05:01:00 | <a href="https://github.com/topics/simultaneous-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-simultaneous-translation-1-zh-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-simultaneous-translation-1-zh.svg" alt="#1 Repository Of 同声翻译 · GitHub 主题榜 · 按 Star 排序" width="255" height="60" /></picture></a> | GitHub 主题 · simultaneous-translation |
| **#1** | 2026-11-28 00:05:41 | <a href="https://github.com/topics/real-time-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-real-time-translation-1-zh-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-real-time-translation-1-zh.svg" alt="#1 Repository Of 实时翻译 · GitHub 主题榜 · 按 Star 排序" width="255" height="60" /></picture></a> | GitHub 主题 · real-time-translation |
| **#1** | 2026-11-26 08:45:54 | <a href="https://github.com/topics/speech-to-speech-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-speech-to-speech-translation-1-zh-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-speech-to-speech-translation-1-zh.svg" alt="#1 Repository Of 语音到语音翻译 · GitHub 主题榜 · 按 Star 排序" width="255" height="60" /></picture></a> | GitHub 主题 · speech-to-speech-translation |
| **#2** | 2026-11-27 01:51:46 | <a href="https://trendshift.io/"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/trendshift-daily-all-2-dark.svg" /><img src="docs/assets/badges/rankings/trendshift-daily-all-2.svg" alt="Trendshift daily · all languages #2" width="255" height="44" /></picture></a> | Trendshift 日榜 · 全语言 |
| **#2** | 2026-12-06 14:37:45 | <a href="https://github.com/topics/realtime-translator?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-realtime-translator-2-zh-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-realtime-translator-2-zh.svg" alt="#2 Repository Of 实时翻译器 · GitHub 主题榜 · 按 Star 排序" width="255" height="44" /></picture></a> | GitHub 主题 · realtime-translator |
| **#2** | 2026-12-06 14:35:55 | <a href="https://github.com/topics/bilingual-subtitles?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-bilingual-subtitles-2-zh-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-bilingual-subtitles-2-zh.svg" alt="#2 Repository Of 双语字幕 · GitHub 主题榜 · 按 Star 排序" width="255" height="44" /></picture></a> | GitHub 主题 · bilingual-subtitles |
| **#2** | 2026-11-30 01:35:16 | <a href="https://trendshift.io/weekly?language=TypeScript"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/trendshift-weekly-typescript-2-dark.svg" /><img src="docs/assets/badges/rankings/trendshift-weekly-typescript-2.svg" alt="Trendshift weekly · TypeScript #2" width="255" height="44" /></picture></a> | Trendshift 周榜 · TypeScript |
| **#4** | 2026-11-30 05:35:15 | <a href="https://trendshift.io/weekly"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/trendshift-weekly-all-4-dark.svg" /><img src="docs/assets/badges/rankings/trendshift-weekly-all-4.svg" alt="Trendshift weekly · all languages #4" width="255" height="44" /></picture></a> | Trendshift 周榜 · 全语言 |
| **#5** | 2026-11-29 00:05:44 | <a href="https://github.com/topics/speech-translation?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-speech-translation-5-zh-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-speech-translation-5-zh.svg" alt="#5 Repository Of 语音翻译 · GitHub 主题榜 · 按 Star 排序" width="255" height="44" /></picture></a> | GitHub 主题 · speech-translation |
| **#13** | 2026-12-09 18:30:56 | <a href="https://github.com/topics/voice-cloning?o=desc&amp;s=stars"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/badges/rankings/topic-stars-voice-cloning-13-zh-dark.svg" /><img src="docs/assets/badges/rankings/topic-stars-voice-cloning-13-zh.svg" alt="#13 Repository Of 声音克隆 · GitHub 主题榜 · 按 Star 排序" width="255" height="44" /></picture></a> | GitHub 主题 · voice-cloning |

数据来自 [docs/rankings.json](docs/rankings.json)。[榜单维护](docs/rankings.md)
<!-- rankings:records:end -->

## 交流与贡献

欢迎在 [GitHub Discussions](https://github.com/VUILabsAI/Luna-Translator/discussions)（含 [同传模型开放评测专区 · Discussion #95](https://github.com/VUILabsAI/Luna-Translator/discussions/95)）分享模型实测对比与真实场景方案，通过 [Issues](https://github.com/VUILabsAI/Luna-Translator/issues) 反馈问题或提出需求，也欢迎认领 [`help wanted`](https://github.com/VUILabsAI/Luna-Translator/issues?q=is%3Aissue+is%3Aopen+label%3A%22help+wanted%22) 路线图 Issue 提交 Pull Request。

- [贡献指南](CONTRIBUTING.md)：开发检查与提交说明。
- [公开评测基准](benchmarks/README.zh-CN.md)：使用 `FLEURS` / `RealSI` 与 `xCOMET` / `MetricX-24` 提交可复现的模型评测数据。
- [安全报告](SECURITY.md)：私有凭据、录音及安全问题的报告方式。
- [第三方声明](THIRD_PARTY_NOTICES.md)：依赖、字体与素材许可。

如果 Luna Translator 帮到了你的会议、听课或直播，欢迎点一颗 ⭐ 支持，让更多人发现开源实时同声传译。

### 贡献者

<a href="https://github.com/VUILabsAI/Luna-Translator/graphs/contributors">
  <img src="https://contrib.rocks/image?repo=VUILabsAI/Luna-Translator" alt="Luna Translator 贡献者" />
</a>

### Star 增长趋势

<a href="https://www.star-history.com/#VUILabsAI/Luna-Translator&amp;Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=VUILabsAI/Luna-Translator&amp;type=Date&amp;theme=dark" />
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=VUILabsAI/Luna-Translator&amp;type=Date" />
    <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=VUILabsAI/Luna-Translator&amp;type=Date" />
  </picture>
</a>

## 许可证

应用代码采用 [Apache License 2.0](LICENSE)，第三方组件遵循各自许可。本仓库不分发 ASR、同传、Embedding 对齐等模型的权重、训练代码、训练数据或内部模型推理实现；模型服务的使用条件由提供方规定。
