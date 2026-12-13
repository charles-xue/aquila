# ESP32-S3 语音终端对接指南

这份文档是给真实固件开发用的对接规格，基于当前 `/ws/voice` 的**确切**协议实现，
不假设任何尚未落地的能力。目标终端是"实时对话小熊"的第一版硬件样机。

## 1. 硬件与成本基准

第一版建议半双工（按键说话），避开回声消除（AEC），这是压低成本和调试难度的关键。

| 部件 | 建议 | 说明 |
|------|------|------|
| MCU | ESP32-S3 | Wi-Fi + 足够的 RAM 跑音频任务；官方有语音 AI 加速 |
| 麦克风 | I2S 数字麦（如 INMP441） | 直接输出 PCM，省掉 ADC 和模拟前端 |
| 功放+喇叭 | MAX98357A + 4Ω 喇叭 | I2S 输入 D 类功放，无需 DAC |
| 按键 | 1 个 GPIO 按键 | 按住说话、松开提交；后续再加唤醒词 |
| 供电 | 5V/2A | 省电模式可后续优化 |

**为什么先做半双工**：全双工需要 AEC（扬声器声音不能回灌麦克风），这在廉价喇叭+
紧密壳体的结构上很难调。半双工用按键明确区分"我在听"和"我在播"，协议里已支持
`abort` 打断，等第一版跑通后再升级唤醒词与全双工。

## 2. 两种识别模式（重要选择）

`/ws/voice` 支持两条识别路径，固件二选一：

**模式 A — 服务端 ASR 音频直连（推荐给 ESP32）**
- 设备只需采集 PCM16 音频帧并推送，服务端 VAD 成句 + 识别。
- ESP32 不需要跑任何语音识别模型，RAM/算力压力最小。
- 需要设 `AQUILA_ASR_ENGINE=faster-whisper` 并装依赖；首轮会下载模型。
- 握手时检查 `features.server_asr == true` 才走这条路。

**模式 B — 客户端 STT 文本帧（零配置回退）**
- 设备端做识别，把最终文本通过 `stt` 帧提交。
- 适合服务端没配 ASR，或已经有别的识别引擎的情况。
- 握手时 `features.server_asr == false`，回退到此模式。

固件应同时实现两者，按握手能力自动切换。

## 3. 连接与握手

WebSocket 地址：`ws://<host>:8002/ws/voice`（生产用 wss + TLS）。

首帧必须是 JSON `hello`（10 秒内，否则服务端关闭，code=1008）：

```json
{
  "type": "hello", "version": 1, "transport": "websocket",
  "audio_params": {
    "format": "pcm16", "sample_rate": 16000, "channels": 1, "frame_duration": 20
  },
  "config": {
    "mode": "chat", "source_lang": "zh", "target_lang": "zh",
    "voice": "default", "tts_delivery": "device",
    "persona": "你是一只叫小熊的可爱语音助手"
  }
}
```

- `format` 可为 `pcm16` 或 `opus`。Opus 需服务端有引擎，握手时会协商；
  不支持会返回 `unsupported_audio` 并关闭（code=1003）。
- `sample_rate` 8–48kHz，`channels` 必须为 1，`frame_duration` 10–1000ms。
  16kHz/20ms 是推荐值（每帧 640 字节）。
- `mode`：`chat`（对话小熊，走小 LLM）、`cloud` / `offline`（翻译）。
- `tts_delivery`：`device`（默认，零带宽，设备本地合成）或 `server`（服务端流式音频）。

服务端回 `hello`，关键字段：

```json
{
  "type": "hello", "features": {
    "server_asr": true, "asr_engine": "faster-whisper",
    "opus": false, "server_stream_tts": false,
    "tts_delivery": "device", "barge_in": true, "chat": true
  }, "modes": ["cloud", "offline", "chat"], "session_id": "..."
}
```

固件必须读取 `features` 决定走哪条识别/播报路径，不要写死。

## 4. 一轮对话的帧序列

### 模式 A（服务端 ASR）

```
设备 → 服务端  {type: listen, state: start, mode: manual}   # 按键按下
服务端 → 设备  {type: listen, state: start, generation: 1}
设备 → 服务端  <二进制 PCM16 帧> × N                        # 持续推音频
服务端 → 设备  {type: vad, state: start}                    # 检测到说话
服务端 → 设备  {type: vad, state: stop, duration_ms, audio_bytes}
服务端 → 设备  {type: stt, text: "...", source: server_asr}  # 识别结果
服务端 → 设备  {type: tts, state: start}
服务端 → 设备  {type: tts, state: sentence_start, translated, meta:{route}}
服务端 → 设备  {type: tts, state: stop, reason: eos}
设备          播放 TTS / 合成音频
```

`device-local` 模式下 `sentence_start.tts` 是合成指令（`text`/`voice`/`provider`），
设备自己合成播报；`server` 模式下改为收到 `ATTS` 二进制音频帧后直接播放。

### 模式 B（客户端 STT）

```
设备 → 服务端  {type: listen, state: start}
设备 → 服务端  {type: stt, text: "用户说的话"}             # 设备完成识别后提交
服务端 → 设备  {type: stt, text: "...", final: true, generation: N}
# 后续 TTS 序列同上
```

## 5. 打断与 generation（必须实现）

每个控制帧和 TTS 帧都带 `generation`（轮次号）。规则：

- 新的 `listen/start` 或 `abort` 会让 `generation` 递增，使所有旧轮次的异步结果失效。
- **设备收到任何与当前 generation 不符的 TTS 帧必须丢弃**。
- 用户重新按键时，发 `listen/start`，服务端会回一个
  `{type: tts, state: stop, reason: barge_in}` 表示已停止旧播报。
- 主动取消发 `{type: abort, reason: "..."}`。

这套机制保证"用户一打断，迟到的云端回复不会突然冒出来播报"。

## 6. 服务端流式音频帧格式（tts_delivery=server）

二进制帧布局（8 字节头 + 音频数据）：

```
字节 0-3 : ASCII "ATTS"       # magic
字节 4-5 : generation (大端 uint16)
字节 6-7 : seq 序号 (大端 uint16)
字节 8+   : MP3 数据 (audio/mpeg)
```

收到首块前会有 `sentence_start` 带 `first_chunk_ms`（首包延迟）。固件可据此
统计真实延迟。`tts stop` 带 `chunks` 和 `audio_bytes`。设备可边收边解码播放，
或攒到 stop 一次性播放（实现更简单，首包优势会打折）。

## 7. 错误码

| code | 含义 | 设备处理 |
|------|------|----------|
| `invalid_hello` | 首帧不是 hello | 检查握手逻辑 |
| `unsupported_audio` | 格式/采样率不支持 | 回退 pcm16/16k |
| `opus_decode_failed` | Opus 包损坏 | 重发或回退 pcm16 |
| `asr_empty` / `asr_failed` | 服务端识别空/失败 | 提示用户重试 |
| `stt_too_long` | 文本超 5000 字符 | 截断 |
| `busy` | 会话忙 | 先发 abort 或等待 |
| `translation_failed` | 翻译/对话失败 | 提示重试 |

WebSocket 关闭码：1002（协议错）、1003（不支持的格式）、1008（令牌无效/hello 超时）。

## 8. 鉴权

设置 `AQUILA_API_TOKEN` 后，连接需带令牌（三选一）：

- Header `X-Aquila-Token: <token>`
- Header `Authorization: Bearer <token>`
- URL 参数 `?token=<token>`

令牌错误会被 close(1008)。

## 9. 内存与实时性预算（ESP32-S3）

| 项目 | 估算 | 说明 |
|------|------|------|
| VAD 预滚缓冲 | ~9.6KB | 服务端 0.3s@16kHz；设备侧可不缓存 |
| 单音频帧 | 640B | 20ms@16kHz PCM16 |
| Opus 帧 | ~100-300B | 比 PCM 省 ~55%，弱网推荐 |
| I2S DMA | 2×640B | 双缓冲 |
| PSRAM | 建议开启 | 若做本地缓冲/解码，外挂 PSRAM 更稳 |

20ms 帧率意味着每 20ms 要有一次 I2S 中断+网络发送。建议：采集放 I2S DMA 中断，
网络发送放独立任务，用环形缓冲解耦，不要在中断里做网络 I/O。

## 10. 分阶段落地路径

1. **阶段 0（无硬件）**：用 `voice-lab.html` 和 `test_voice.py` 的 mock 设备验证协议。
2. **阶段 1（半双工 + 设备本地 TTS）**：按键说话，提交 stt 文本（模式 B），
   设备本地合成播报。最省带宽，先跑通对话闭环。
3. **阶段 2（服务端 ASR 直连）**：改推 PCM16 音频帧（模式 A），去掉设备识别依赖。
4. **阶段 3（Opus）**：弱网场景切 Opus 帧，降低流量。
5. **阶段 4（流式音频）**：`tts_delivery=server`，边收边播降首包延迟（注意 Edge
   冷启动可能到 10s+，需配合 TTS 缓存/prewarm）。
6. **阶段 5（唤醒词 + 全双工）**：本地唤醒词检测 + AEC，去掉按键。

## 11. 明确的边界

以下能力**尚未**在服务端实现，固件不要依赖：

- 服务端流式 ASR 的**增量中间结果**（目前只在成句后返回最终 `stt`）
- 端到端语音大模型（当前是 ASR→文本→LLM/TTS 的级联）
- 真实全双工 AEC（需设备侧或专用 DSP）
- 音频唤醒词的云端下发（唤醒词需设备本地实现）
