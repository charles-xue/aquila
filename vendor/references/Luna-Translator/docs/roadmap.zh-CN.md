# 全场景同声传译开源路线图（Roadmap）

[English](roadmap.md) · 简体中文

**Luna Translator（Luna 同传）** 正在围绕**同传模型与实时语音流引擎**演进为**全场景开源同声传译平台**：以一套模型无关的 Go 流式转发内核（`/ws/translate`）和统一协议为底座，向上覆盖 **跨国会议与双向通话、OBS 多语直播、1 对 N 听课与峰会、面对面对话、会中纠错与会后知识沉淀**，以及全平台桌面/移动端客户端。

> **优先级说明**
> - **`P0`（近期核心）**：直接决定日常同传可靠性、模型自由度与跨平台触达的核心能力。
> - **`P1`（中期全场景扩展）**：补齐多人会议、直播多音轨、扫码广播、移动端双人对谈与会后纪要闭环。
> - **`P2`（远期生态探索）**：面向游戏、影音本地化与会议实时辅助的垂直扩展场景。
> - 欢迎社区开发者认领任意 `help wanted` Issue 并提交 PR。

---

## 已交付底座（`v0.3.0–v0.3.3`）

| 模块 | 已开源能力 |
| --- | --- |
| **流式同传内核、公开评测与自托管部署** | Go WebSocket 中继（`/ws/translate`），支持 **OpenAI Realtime API（BYOK）**、**Google Gemini Live API（BYOK）**（[#64](https://github.com/VUILabsAI/Luna-Translator/pull/64)）、Luna 公共 API 与阿里云百炼；进程外 **OBS `/overlay` 透明字幕源**（[#75](https://github.com/VUILabsAI/Luna-Translator/pull/75)）、鉴权前槽位安全加固（[#81](https://github.com/VUILabsAI/Luna-Translator/pull/81)）、**`FLEURS` / `RealSI`（`xCOMET` · `MetricX-24`）公开评测框架与一键 CLI**（[#93](https://github.com/VUILabsAI/Luna-Translator/pull/93)、[#94](https://github.com/VUILabsAI/Luna-Translator/pull/94)、[#97](https://github.com/VUILabsAI/Luna-Translator/pull/97)）；60 秒 Docker Compose 启动（`./start.sh`）及公开多架构（`linux/amd64` / `linux/arm64`）GHCR 容器镜像（`compose.images.yaml`）。 |
| **四端开源社区客户端** | **Web**（单人同传、中英轮流对话、快捷键、实时译音倍速 `0.75x–1.5x`、历史关键词搜索与时间戳跳播、**SRT / WebVTT 导出**、切后台自动暂停、开麦 5 秒静音提示、尾部补零防尾句截断、回放与可撤销分享）、**iOS**（SwiftUI）、**macOS**（`LunaCommunityMac` + ScreenCaptureKit 免虚拟声卡系统音直采 + 可定制置顶双语悬浮字幕）、**Android**（Kotlin + Jetpack Compose + 前台音频服务）。 |

---

## 1. 同传模型与流式引擎底座（Model & Streaming Core）

| 优先级 | 场景 / 模块 | 核心能力与开源交付物 | 需求来源 | 关联 Issue | 当前状态 |
| --- | --- | --- | --- | --- | --- |
| **P0** | **多模型 BYOK 适配器** | 已合入 **Google Gemini Live API** 实时同传适配器（`backend/providers/gemini/`，[#64](https://github.com/VUILabsAI/Luna-Translator/pull/64)）；持续完善统一 `ModelProvider` 接口与自定义 API Base 配置。 | 社区 BYOK 呼声及开发者对“不锁定单一厂商、支持自定义实时网关”的高频诉求。 | [#41](https://github.com/VUILabsAI/Luna-Translator/issues/41) | **已交付**（[#64](https://github.com/VUILabsAI/Luna-Translator/pull/64)） |
| **P0** | **全本地开源同传管线** | 插件化离线管线：**Whisper / SenseVoice（ASR）→ 本地 LLM / NMT（Ollama / vLLM）→ Kokoro / Piper（TTS）**，满足隐私敏感与零云端依赖部署。 | 开源同传与实时字幕社区最高频诉求之一（零 API 费用与内网离线部署）。 | [#46](https://github.com/VUILabsAI/Luna-Translator/issues/46) | 社区推进中 |
| **P0** | **流式同传稳定性、VAD 与延迟观测** | 可插拔 **TEN VAD / Silero VAD**（解决短句漏检）、防字幕闪烁与防重复刷屏机制、严格翻译指令护栏（防止 LLM 把原话当提问回答）及端到端首字/首音延迟埋点（支持 OpenTelemetry）。 | 实时同传高频工程痛点：短句截断、字幕频繁跳动/重复、LLM 偏航回复与链路排障。 | [#55](https://github.com/VUILabsAI/Luna-Translator/issues/55) | 规划中（开放 PR） |
| **P1** | **语种扩展与自动语种检测（Auto-LID）** | 扩展粤语、东南亚语种与更多欧洲语种支持；双语场景支持免手动切换的自动语种识别。 | 社区语种需求（`#3`、`#25`）及双向会议交互易用性反馈。 | [#3](https://github.com/VUILabsAI/Luna-Translator/issues/3), [#25](https://github.com/VUILabsAI/Luna-Translator/issues/25), [#58](https://github.com/VUILabsAI/Luna-Translator/issues/58) | 规划中 |
| **P1** | **原声保留与零样本声音克隆适配** | 对接支持音色保留的云端 API（含 Luna API），并定义可插拔流式 TTS 接口以接入开源声音克隆运行时（CosyVoice / F5-TTS / Chatterbox）。 | 语音同传用户对“用自己的声音说外语（One voice, every language）”的核心体验诉求。 | [#60](https://github.com/VUILabsAI/Luna-Translator/issues/60) | 规划中（开放 PR） |

---

## 2. 跨国会议与双向通话同传（Meetings, Hybrid Rooms & Call Interpreting）

| 优先级 | 场景 / 模块 | 核心能力与开源交付物 | 需求来源 | 关联 Issue | 当前状态 |
| --- | --- | --- | --- | --- | --- |
| **P0** | **虚拟麦克风与双向通话同传** | 通过 **BlackHole（macOS）/ VB-CABLE（Windows）/ PipeWire（Linux）** 将译文语音注入 **Zoom、Microsoft Teams、Google Meet、腾讯会议、飞书**，并内置音频源一键自检诊断。 | 远程跨国通话刚需，以及桌面端工具在 Teams 等会议软件中常见的无声/路由排障痛点。 | [#49](https://github.com/VUILabsAI/Luna-Translator/issues/49) | 规划中（开放 PR） |
| **P1** | **实时说话人分离（Speaker Diarization）** | 在流式字幕与归档记录中标注不同发言人角色，支持按发言人着色区分，提升多人会议可读性。 | 多人线上/圆桌会议实测反馈与会后待办归属需求。 | [#59](https://github.com/VUILabsAI/Luna-Translator/issues/59) | 规划中（开放 PR） |
| **P1** | **混合会议回声与跨源去重** | 针对“线上会议系统音频 + 会议室本地麦克风”同时拾音的场景，做跨源语义去重，避免同一句话重复翻译两遍。 | 线上线下混合会议室高频真实场景痛点。 | [#51](https://github.com/VUILabsAI/Luna-Translator/issues/51) | 规划中（开放 PR） |
| **P2** | **会议实时回复提词器（Reply Teleprompter）** | 基于会议双语上下文实时生成简短外语表达建议，帮助非母语者在跨国会议中快速开口回应。 | 开源会议字幕生态中的新兴实时辅助工作流。 | [Issues](https://github.com/VUILabsAI/Luna-Translator/issues) | 远期探索 |

---

## 3. 多语直播、推流与影音/游戏同传（OBS Livestreaming & Media）

| 优先级 | 场景 / 模块 | 核心能力与开源交付物 | 需求来源 | 关联 Issue | 当前状态 |
| --- | --- | --- | --- | --- | --- |
| **P0** | **进程外 OBS 透明字幕源（Browser Source）** | 已提供开箱即用的 `/overlay` 透明背景双语字幕页与只读 `/ws/overlay` 广播通道（支持字号/行数/背景样式/单语过滤/`?demo=1` 预览与令牌轮换吊销），通过 Go Relay **进程外运行，彻底规避原生 C++ 插件导致 OBS 崩溃的问题**。 | 跨语种直播字幕需求，以及开源 C++ OBS 插件频繁崩溃的行业痛点。 | [#45](https://github.com/VUILabsAI/Luna-Translator/issues/45) | **已交付**（[接入指南](../solutions/livestream/README.md)） |
| **P1** | **OBS 独立翻译音轨与多语推流** | 通过进程外虚拟音频桥接将译音送入独立音轨，支持 Twitch / YouTube Live / B 站同步输出“原声轨 + 多语同传轨”。 | 多语主播、跨境直播与国际赛事/发布会转播场景。 | [#61](https://github.com/VUILabsAI/Luna-Translator/issues/61) | 规划中（开放 PR） |
| **P2** | **游戏语音悬浮字幕与本地音视频导入转译** | 低占用全屏无边框游戏双语字幕条，以及导入本地音视频文件批量生成双语字幕与配音轨。 | 跨服联机玩家、播客/视频创作者与后期本地化用户。 | [#51](https://github.com/VUILabsAI/Luna-Translator/issues/51) | 规划中（开放 PR） |

---

## 4. 听课、讲座、峰会与面对面同传（Lectures, 1-to-N Conferences & Face-to-Face）

| 优先级 | 场景 / 模块 | 核心能力与开源交付物 | 需求来源 | 关联 Issue | 当前状态 |
| --- | --- | --- | --- | --- | --- |
| **P1** | **1 对 N 多语房间广播（扫码旁听）** | 主讲端一键开启房间并生成二维码/口令，观众用手机或电脑浏览器**免安装扫码加入**，各自选择目标语种看字幕或听译音。 | 留学听课、国际学术讲座、全员大会与线下峰会高价值场景（`solutions/classroom/`）。 | [#57](https://github.com/VUILabsAI/Luna-Translator/issues/57) | 规划中（开放 PR） |
| **P1** | **面对面双人分屏轮流同传** | Web / iOS / Android 上下翻转双屏对谈视图 + 自动语种检测（Auto-LID）+ 可选蓝牙双耳分声道播报。 | 移动端开源同传最高频刚需场景（出境旅行、商务接待、医疗与政务窗口）。 | [#58](https://github.com/VUILabsAI/Luna-Translator/issues/58) | 规划中（开放 PR） |

---

## 5. 会中纠错与会后知识沉淀（In-Session Refinement, Notes & Export）

| 优先级 | 场景 / 模块 | 核心能力与开源交付物 | 需求来源 | 关联 Issue | 当前状态 |
| --- | --- | --- | --- | --- | --- |
| **P0** | **标准双语字幕导出（`.srt` / `.vtt` / `.md`）** | 会话结束一键导出带精确时间轴的双语/单语 SRT 与 WebVTT 文件，直接对接剪辑软件与笔记工具（**已交付** [#92](https://github.com/VUILabsAI/Luna-Translator/pull/92)，关闭 [#42](https://github.com/VUILabsAI/Luna-Translator/issues/42)）。 | 社区导出需求（`#2`、`#42`）及内容创作者工作流。 | [#42](https://github.com/VUILabsAI/Luna-Translator/issues/42) | **已交付**（[#92](https://github.com/VUILabsAI/Luna-Translator/pull/92)） |
| **P0** | **会中术语表与热词即时纠错** | 加载行业词典/人名热词表，会中一键修正误识别术语并自动回溯更新前文双语字幕。 | 技术评审、医疗与金融会议中的专有名词准确率痛点。 | [#51](https://github.com/VUILabsAI/Luna-Translator/issues/51) | 规划中（开放 PR） |
| **P1** | **AI 会议纪要、双语原话定位与二阶段字幕校准** | 防丢失本地录音归档，生成结构化纪要/待办并支持**点击要点直达双语原话与逐句录音回放**，会后后台进行二阶段高精度字幕重校准。 | 形成“会中听得懂、会后可复盘可溯源”的完整同传闭环。 | [#50](https://github.com/VUILabsAI/Luna-Translator/issues/50), [#51](https://github.com/VUILabsAI/Luna-Translator/issues/51) | 规划中（开放 PR） |

---

## 6. 全端客户端覆盖、弱网离线与开放分发（Clients & Distribution）

| 优先级 | 场景 / 模块 | 核心能力与开源交付物 | 需求来源 | 关联 Issue | 当前状态 |
| --- | --- | --- | --- | --- | --- |
| **P0** | **Chrome 浏览器插件端（`chrome.tabCapture`）** | 基于 Manifest V3 的 Chrome/Edge/Brave 扩展，通过 `chrome.tabCapture` + Offscreen `AudioWorklet` 免虚拟声卡直采网页标签页音频，在 YouTube、Google Meet、Zoom 网页版、网课与直播页叠加可拖拽 Shadow DOM 双语字幕，并支持译音播放与原声压低。 | 跨 Windows / macOS / Linux / ChromeOS 免安装桌面客户端、直接同传网页会议/视频/直播的高频诉求。 | [#77](https://github.com/VUILabsAI/Luna-Translator/issues/77) | 规划中（开放 PR） |
| **P0** | **Windows 与 Linux 桌面客户端** | 基于 **WASAPI Loopback（Windows）** 与 **PipeWire / PulseAudio（Linux）** 的系统声音直采、音频源诊断、置顶双语透明浮窗与多桌面跟随。 | 对齐 `macos/` 体验，覆盖 Windows/Linux 桌面端会议、网课与直播用户。 | [#56](https://github.com/VUILabsAI/Luna-Translator/issues/56) | 规划中（开放 PR） |
| **P1** | **弱网端侧字幕回退** | 云端断连或弱网波动时自动降级为端侧离线识别（如 macOS Apple Speech / MLX、Android 端侧模型），保证原文字幕不断流。 | 展会 Wi-Fi、移动场景与跨区网络波动下的可用性保障。 | [#51](https://github.com/VUILabsAI/Luna-Translator/issues/51) | 规划中（开放 PR） |
| **P1** | **开放包分发（Release 二进制 / Homebrew / F-Droid）** | GitHub Release 自动构建并附带 Android APK 与 macOS Universal 安装包及 `CLIENT-SHA256SUMS.txt`（**第一阶段已交付** [#76](https://github.com/VUILabsAI/Luna-Translator/pull/76)），后续补齐 **Homebrew Cask** 与 **F-Droid 兼容**构建清单。 | 降低无 Xcode / Android Studio 环境用户的使用门槛，响应开源包管理器分发诉求。 | [#62](https://github.com/VUILabsAI/Luna-Translator/issues/62) | 推进中（Part 1 已合入 [#76](https://github.com/VUILabsAI/Luna-Translator/pull/76)） |

---

## 参与共建

1. 直接浏览 [`help wanted`](https://github.com/VUILabsAI/Luna-Translator/issues?q=is%3Aissue+is%3Aopen+label%3A%22help+wanted%22) Issue 并在评论区认领或讨论方案。
2. 提交 PR 前可先阅读 [贡献指南](../CONTRIBUTING.md)、[架构说明](architecture.md)、[模型配置与协议](providers.md) 与 [流式架构与延迟指南](engineering-streaming.md)。
3. 如果你有新的同声传译场景需求，欢迎[新建 Issue](https://github.com/VUILabsAI/Luna-Translator/issues/new) 说明音频拓扑、目标平台与延迟预期。
