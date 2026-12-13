# Vendor · 只读上游参考

本目录存放**只读**的竞品 / 同类开源源码，与 Polaris 的 `vendor/vnpy/` 语义一致：
仅作实现参考，**不修改、不并入自研代码**。Aquila 自身依赖由顶层 `requirements.txt` 声明。

所有仓库均为浅克隆或 CDN 拉取，嵌套 `.git` 已改名 `.git.bak-nested`，原始 LICENSE 完整保留。
每个目录的 `SOURCE.json` 记录来源、分支、同步方式与文件数。
同步工具：`scripts/vendor_sync.py`（`git clone --depth 1` 优先，jsDelivr CDN 兜底；`--only <name>` 可单个同步）。

## 实时语音链路（VAD / 流式识别）

| 目录 | 来源 | LICENSE | 可参考的点 | 边界 |
|------|------|---------|-----------|------|
| `references/RealtimeSTT/` | koljaB/RealtimeSTT | Apache-2.0 | VAD(WebRTC+Silero)、实时增量转写、唤醒词、外部 PCM 流 `feed_audio()`、FastAPI WebSocket 服务端、会话隔离与共享推理资源 | 各 ASR 引擎另有独立许可（faster-whisper MIT、pyannote CC-BY-4.0 需署名），商用前逐个核对；仅借鉴链路设计 |

## 流式翻译 / 同声传译（经典基线）

| 目录 | 来源 | LICENSE | 可参考的点 |
|------|------|---------|-----------|
| `ufal-whisper_streaming/` | ufal/whisper_streaming | MIT | LocalAgreement 稳态算法、Whisper 增量转写、`SentenceAttr` / 句子级切分与端点检测，低延迟同传经典基线 |
| `backspacetg-simul_whisper/` | backspacetg/simul_whisper | MIT | SimulWhisper：基于 attention 的 wait-k 决策、稳定/不稳定 token 判定，自适应分段输出 |
| `QuentinFuxa-WhisperLiveKit/` | QuentinFuxa/WhisperLiveKit | Apache-2.0（SimulStreaming 双许可） | 端到端实时 STT + NLLB 翻译 + 说话人分离；多后端、VAD、FastAPI 流式服务与前端 UI |

## 2026 新增竞品（第二批）

| 目录 | 来源 | LICENSE | 可参考的点 | 边界 |
|------|------|---------|-----------|------|
| `references/speech-to-speech/` | huggingface/speech-to-speech | Apache-2.0 | 四段可插拔流水线（Silero VAD → Parakeet STT → LLM → Qwen3-TTS）、OpenAI Realtime 兼容 WS 协议、`Smart Turn` 轮次判定、**误打断恢复**（`false_interruption.py`：咳嗽等短语音不取消回复、按 `min_interruption_words` 决定恢复或丢弃）、推测轮次 / 取消竞态管理、turn-latency 埋点 | 默认链路需 GPU 与多模型权重；Aquila 只提炼与设备无关的纯逻辑判定，不引入模型依赖 |
| `references/Luna-Translator/` | VUILabsAI/Luna-Translator | Apache-2.0 | 实时双语字幕（抗闪烁/抗重复）、实时译语音频、SRT/WebVTT 导出、术语热词、Web/iOS/macOS/Android 多端、Go `/ws/translate` relay、Docker 自托管 BYOK | 依赖 Luna/OpenAI Realtime/Gemini Live API Key；客户端为多语言工程，Aquila 仅参考字幕与术语思路 |
| `references/Hy-SimulMT/` | Tencent-Hunyuan/Hy-SimulMT | 腾讯自研许可（见 LICENSE-Hy-SimulMT.txt） | 2026-10 发布的实时语音同传模型；`SimulInfer` 推理服务 + `SimulTrain` 训练工具，StreamLAAL 延迟/质量权衡评估，中英双向语音到语音 | 权重与推理栈非 Apache/MIT，商用需单独遵循许可；Aquila 不引入模型或权重，仅作对标参考 |
| `references/speech-relay/` | csy20/speech-relay | 未声明（README 仅描述实现） | 流式 ASR→MT→TTS over WebRTC、Silero VAD、**一条 ASR 流 fan-out 到 N 个目标语言**、FLEURS WER + 延迟评测框架、ONNX/Triton 部署 | 许可未声明，仅读思路不拷贝代码；WebRTC 栈比 Aquila 的 WS 重，暂不移植 |
| `references/Tomoru/` | ACAne0320/Tomoru | **GPL-3.0** | 系统音频采集实时双语字幕（视频/直播/游戏/会议），Windows/macOS/Linux 桌面端 | **GPL-3.0 与本项目 MIT 不兼容，仅供架构参考，禁止移植源码或派生** |
| `references/StreamSpeech/` | ictnlp/StreamSpeech | MIT | 离线与同传一体化：ASR / 语音翻译 / 语音合成统一模型，流式与离线共享骨架 | 需模型权重与训练栈；Aquila 保持 ASR→MT→TTS 解耦，不改成端到端 |
| `references/SenseVoice/` | QwenAudio/SenseVoice | MIT | C++ 单二进制 SenseVoice 服务，OpenAI 兼容 REST / SSE / OpenAI Realtime WS，CPU 优先 + 服务端 VAD | 适合做 Aquila 服务端 ASR 的替代后端参考；当前 ASR 仍走 faster-whisper 适配器 |

> 所有 `vendor/references/*` 目录均已放入 `SOURCE.json` 记录来源/分支/许可证；二进制大文件（whl/tar.gz/mp4/图片）已剔除，只保留源码与文档。

## 从新竞品落地到自研代码（忒修斯式更新）

- 参考 HF speech-to-speech 的误打断恢复 → `aquila.domain.false_interruption`：纯逻辑判定，CJK/拉丁文打断词数统计，`min_interruption_words` 门槛 + 超时兜底；不改变现有「真打断即 abort」默认行为
- 参考 Luna 的字幕抗闪烁 → 复用已有 `stable_prefix`（LocalAgreement）与 `transcript_cleanup`（循环折叠），不重复实现
- 参考 speech-relay 的 WER/CER 评测 → `aquila.domain.asr_metrics`：NFKC 归一化、中英混合分词（CJK 按字）、Levenshtein 含 S/D/I 计数、单条+语料级微平均、零依赖。补齐 `quality_eval`（只有 BLEU、面向翻译）在 ASR 侧的缺口；已接入 `POST /quality/asr`（unit=word|char，限 500 对）
- 参考 Hy-SimulMT 的 StreamLAAL 延迟/质量权衡概念 → `aquila.domain.stream_lag`：AL / LAAL / 时间域 Stream-LA，配合 `wait_k` 决策做数值化延迟对比（自洽轻量实现，非论文 bit-exact 复现）
- 参考 speech-relay 的一流多语言 fan-out → `aquila.domain.fanout`：一条转写并发扇出到 N 个目标语言，注入 sync/async translate、失败隔离、并发效率统计；已接入 `/ws/conference` 的 `fanout` 消息（target_langs 列表，回推 `fanout_result` 含各语言译文/失败/延迟与并发效率），每条上限 16 语言；原有双人 `broadcast_text` 行为不变
- 参考 SenseVoice 的 OpenAI 兼容 ASR → 现有 `ASRManager` + `/asr/transcribe` 已覆盖可插拔端口，保持架构不变

自研代码放 `packages/core/aquila/`；上游代码永不修改。
