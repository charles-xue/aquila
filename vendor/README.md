# vendor/ — 本地依赖源码（只读）

本目录预留给上游第三方源码，与 Polaris 的 `vendor/vnpy/` 语义一致：
放入的都是**只读**的外部依赖源码，默认不修改、不提交改动。

Aquila 通过 `requirements.txt` 声明 PyPI 依赖（fastapi / uvicorn / httpx / edge-tts /
argostranslate）。本目录存放两类**只读**竞品/同类源码，仅作实现参考，不并入自研代码。

所有仓库均为浅克隆，嵌套 `.git` 已改名 `.git.bak-nested`，原始 LICENSE 完整保留。
同步工具：`scripts/vendor_sync.py`（GitHub 直连被 SNI 阻断时，用 jsDelivr CDN 兜底）。

## references/（实时语音链路）

| 目录 | 来源 | LICENSE | 可参考的点 | 边界 |
|------|------|---------|-----------|------|
| `RealtimeSTT/` | koljaB/RealtimeSTT | Apache-2.0 | VAD(WebRTC+Silero)、实时增量转写、唤醒词、外部 PCM 流 `feed_audio()`、FastAPI WebSocket 服务端、会话隔离与共享推理资源 | 引擎/模型各有独立许可（faster-whisper MIT、pyannote CC-BY-4.0 需署名），商用前逐个核对。仅借鉴链路设计 |

## 低成本语音硬件参考

| 目录 | 来源 | LICENSE | 可参考的点 | 边界 |
|------|------|---------|-----------|------|
| `78-xiaozhi-esp32/` | 78/xiaozhi-esp32 | MIT | 轻量终端 + 云端智能；`hello/listen/abort/stt/tts` JSON 控制帧；同一条 WebSocket 复用二进制音频；Opus、AEC、设备状态机与 MCP | 仅作只读参考。Aquila 当前独立实现 PCM16 VAD 与可取消会话，尚未宣称兼容其 Opus 音频格式或服务端 ASR |

## 流式翻译 / 同声传译参考

| 目录 | 来源 | LICENSE | 可参考的点 |
|------|------|---------|-----------|
| `ufal-whisper_streaming/` | ufal/whisper_streaming | MIT | LocalAgreement 稳态算法、Whisper 增量转写、`SentenceAttr` / 句子级切分与端点检测，是低延迟同传的经典基线 |
| `backspacetg-simul_whisper/` | backspacetg/simul_whisper | MIT | SimulWhisper 策略：基于 attention 的 wait-k 决策、稳定/不稳定 token 判定，自适应分段输出 |
| `QuentinFuxa-WhisperLiveKit/` | QuentinFuxa/WhisperLiveKit | Apache-2.0（SimulStreaming 双许可） | 端到端实时 STT + NLLB 翻译 + 说话人分离；多后端（faster-whisper/whisper.cpp/openai-api）、VAD、FastAPI 流式服务、前端 UI |

> 未拉取：`whisperX`（BSD-2）、`SeamlessM4T`（权重 CC-BY-NC 禁商用），按需再取。

## 已提炼进自研代码的设计（忒修斯式）

不复制上游代码，按「先抽象端口 → 再实现适配器」在 `packages/core/aquila/` 落地：

- 参考竞品的低延迟要求 → `ResilientTranslator`：LRU 缓存 + 重试 + 并发上限；缓存键含术语掩码，术语变更即失效
- 参考 RealSTT/WLK 的多后端思路 → `Translator` / `TTS` 端口 + 可插拔 provider（含**免费免密钥**的 Edge 神经 TTS）
- 参考 WLK 的 FastAPI 流式服务 → `/ws/translate` 与 `/ws/conference` 双向同传、会话隔离
- 参考小智的设备协议与状态切换 → `/ws/voice`：`hello/listen/abort/stt/tts`、PCM16 二进制帧 VAD、轮次编号使迟到结果失效、可打断的设备端 TTS 指令
- 参考 SimulStreaming 的术语一致性 → SQLite 术语表掩码占位，保证专有名词不被模型改写
- 竞品运维要求 → `/health`、可选 API Token + 严格 CORS、21 个自动化测试

自研代码放 `packages/core/aquila/`；上游代码永不修改。
