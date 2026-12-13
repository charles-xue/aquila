# Aquila · 实时翻译耳机

一个低延迟的实时翻译系统，支持云端翻译和离线翻译两种模式。

## 功能特性

- **流式翻译**：边说边译，不等对方说完就输出
- **语音识别**：使用 Web Speech API 实现实时语音识别
- **语音合成**：翻译结果自动语音播报；默认 **Edge 神经语音**（微软 Edge 神经网络音色，免费、免密钥、高拟人，借鉴自 Sirius 项目），另可选火山/阿里云百炼 CosyVoice/百度/Azure 或浏览器自带
- **翻译缓存 + 重试**：热词缓存命中即时返回，上游抖动自动重试并限流，缓解 MyMemory 免费额度与延迟
- **双模式支持**：
  - 云端翻译：豆包/阿里云/百度翻译 API（填凭证走真实接口，未配置自动降级 MyMemory，零配置可用）
  - 离线翻译：Argos Translate 本地模型
- **WebSocket 实时通信**：低延迟的双向通信
- **双向同传房间**（`/ws/conference`）：两人加入同一房间，各自设定源/目标语言，一方说话后按对方语言实时互译并播报，附双语会话记录
- **专业术语表**：按语言对配置「原文→期望译文」，翻译时用掩码占位保证术语不被模型改写，SQLite 持久化
- **翻译历史**：每次翻译自动入库，可按关键词/语言对筛选；「修正并记住」把错译一键回写术语表，形成越用越准的纠错闭环
- **同传会话持久化**：房间结束后自动落库，支持会话列表、双语回看与 SRT 导出（服务重启不丢）
- **术语表 CSV 批量导入/导出**：真实会议的大批术语可一次导入（带逐行校验与错误提示）
- **运行看板**：缓存命中率、平均延迟、失败率、各 provider 表现的累计快照
- **流式 TTS**（`POST /tts/stream`）：Edge 神经语音边合成边以 `audio/mpeg` 分块下发，缓存命中即时流式返回，未命中则实时流式合成并在完成时回填缓存；非 Edge provider 自动降级为单块缓冲流式。相较整句合成首包延迟更低
- **流式语音识别**（`WS /ws/asr/stream`）：PCM16 音频帧上行，服务端 faster-whisper 滚动产出 `partial`/`final` 识别结果（支持 `config` 切语言、`commit` 成句、`reset` 丢弃缓冲），迟到音频帧会复用最近 partial，供低延迟字幕/同传场景使用
- **语言自动检测扩展**：`guess_language` 新增泰语/俄语/阿拉伯语等语系识别（zh/ja/ko/th/ru/ar/fr/de/es/it/pt/en），流式 ASR 与路由共用

## 快速开始

### 1. 安装依赖

```bash
pip install -r requirements.txt
```

### 2. 启动服务器

```bash
python apps/server/main.py
# 或：scripts/start.sh（macOS/Linux）、scripts/start_win.ps1（Windows）
```

服务器将在 http://localhost:8002 启动。

### 3. 打开浏览器

访问 http://localhost:8002 即可使用。

## 使用方法

### 文字翻译
1. 在输入框输入文字
2. 点击"发送"或按 Enter 键
3. 查看翻译结果

### 语音翻译
1. 点击 🎤 按钮开始录音
2. 对着麦克风说话
3. 系统会实时识别并翻译
4. 再次点击按钮停止录音

### 切换翻译模式
- **云端翻译**：使用云端 API，翻译质量高，需要网络
- **离线翻译**：使用本地模型，保护隐私，无需网络

## 项目结构

按 Polaris 同款 **Monorepo（`apps/` + `packages/`）+ DDD 分层** 组织，详见 `docs/STRUCTURE.md`：

```text
Aquila/
├── apps/
│   ├── server/                  # 可运行后端应用（interfaces 层）
│   │   ├── main.py              # 启动入口（uvicorn :8002）
│   │   └── aquila_api/          # app.py 路由 + config.py 路径配置
│   └── web/index.html           # 单页前端（HTML + CSS + JS）
├── packages/core/aquila/        # 可复用核心库（无需安装即可 import）
│   ├── domain/                  # 领域层：BaseTranslator / BaseTTS 抽象
│   └── infrastructure/          # 基础设施层：translators + tts 实现
├── data/                        # 运行时数据（git 忽略）
├── vendor/                      # 只读参考源码（RealtimeSTT、whisper_streaming 等，见 vendor/README.md）
├── scripts/                     # 跨平台启动脚本
├── docs/                        # 设计文档
├── requirements.txt             # 顶层统一依赖
└── README.md
```

分层依赖方向：`apps/server`（接口） → `aquila.infrastructure`（适配器） → `aquila.domain`（抽象）。

## 接入真实翻译 API

全部通过环境变量注入（不写入代码、不入库），详见下方「安全与云端配置」表：

- **阿里云**：设 `AQUILA_CLOUD_PROVIDER=aliyun` + `AQUILA_ALIYUN_AK_ID` / `AQUILA_ALIYUN_AK_SECRET`
- **百度**：设 `AQUILA_CLOUD_PROVIDER=baidu` + `AQUILA_BAIDU_APPID` / `AQUILA_BAIDU_SECRET`
- **豆包（火山方舟）**：设 `AQUILA_CLOUD_PROVIDER=doubao` + `AQUILA_DOUBAO_API_KEY`（OpenAI 兼容接口，可选 endpoint/model）

未配置凭证或请求失败时自动降级到 MyMemory（免费公共接口），零配置即可使用。
音频合成推荐直接用 `edge` provider（免费、免密钥、神经网络音色）；需要云厂商音色时再按请求传凭证。

## 启用离线翻译

取消 `requirements.txt` 中的注释：

```
argostranslate>=1.8.0
```

然后重新安装依赖：

```bash
pip install -r requirements.txt
```

首次使用时会自动下载语言包（约 100-200MB/语言对）。

## 语音智能体设备实验

访问 `http://localhost:8002/voice-lab` 可验证小智式语音会话链路：

- `WS /ws/voice`：首帧 `hello` 协商音频参数，随后复用 JSON 控制帧与 PCM16 二进制音频帧。
- `listen start/detect/stop`：开始监听、唤醒打断、停止监听；`abort` 取消当前翻译/播报。
- PCM16 单声道（8–48kHz）服务端 VAD：输出语音开始/成句事件，静音仅保留有界预滚缓冲。
- **音频直连（设备无需本地识别）**：`hello.features.server_asr=true` 时，成句音频会自动重采样到 16 kHz 并送服务端 ASR，返回带 `source=server_asr` 与识别元数据的 `stt` 帧，再进入下面的业务分流。ESP32 这类没有 Web Speech 的终端只需持续推音频帧。未启用 ASR 或 `hello.config.server_asr=false` 时回退到客户端 `stt` 帧。
- 识别文本就绪后，按 `config.mode` 分流：
  - `cloud` / `offline`：复用术语表和翻译管线，`ASR → MT → TTS`，不让 LLM 进入关键链路；
  - `chat`：`ASR → 小型 LLM → TTS`，复用豆包 OpenAI 兼容配置（默认小模型 `doubao-lite-32k`），带每会话短上下文（最近 4 轮 / 1200 字符上限）与口语化短回答。未配密钥时明确返回 `engine=local` 的本地演示回复，绝不冒充 LLM。
- 返回的 `tts.sentence_start` 带 `meta.route`（chat/translate）与 chat 的 `engine`/`model`/`latency_ms`。
- 每轮带 `generation`，新监听或打断后，迟到的旧翻译/回复结果不会继续播报；切换模式会清空对话短上下文。

- **Opus 音频**：设备可在 `hello.audio_params.format=opus` 协商 Opus 压缩（约省 55% 流量），由 PyAV/libopus 解码后喂入同一 VAD；无引擎时明确拒绝并回退 PCM16。
- **服务端流式音频**：`hello.config.tts_delivery=server` 时，合成音频以 `ATTS` 二进制帧逐块下发（含首包延迟字段），设备可边收边播；默认 `device` 模式仍是零带宽指令，不改变现有行为。

当前边界：服务端 ASR 默认未启用（需 `AQUILA_ASR_ENGINE=faster-whisper` 并装依赖，首次会下载模型）；启用后 `/ws/voice` 自动走音频直连。Opus 依赖 PyAV（多数 wheel 自带 libopus），缺失时明确降级。服务端流式 TTS 用 Edge，冷启动首包可能到 10s+（配合 TTS 缓存/prewarm 改善）。尚未实现：服务端流式 ASR 的中间结果、真实全双工 AEC、端到端语音大模型。实验室真实麦克风需在系统 Chrome 授权；无麦克风可用内置 PCM 测试音频。ESP32 固件对接规格见 `docs/esp32-integration.md`。对话模式默认走小模型；若需更快/更省，可用 `AQUILA_DIALOGUE_MODEL` 单独指定。

## 质量、数据与设备实验

除主页面外，首页 tab 还提供多个独立实验室页（`/stream-lab.html`、`/wake-lab.html`、`/device-intent-lab.html`、`/voice-lab.html` 等）。相关能力：

- **质量回归**：内置 golden set（BLEU + 术语保留率），可对任意候选译文打分，作为发布前的翻译质量门槛。
- **数据备份**：版本化 JSON 全量导出/导入 history、glossary、sessions；按去重键合并，重复导入无副作用。
- **设备意图**：借鉴小智 MCP 思路，把转写文本解析成结构化设备指令（音量/灯光/空调/媒体）；**只解析、不执行**，不会驱动任何硬件。
- **语音链路追踪**：回放一次会话的时间线，给出各阶段耗时、瓶颈阶段与打断记录。
- **服务端 ASR（可插拔）**：`faster-whisper` 懒加载、缺依赖时明确返回能力状态，不拖垮实时翻译链路。

## 新增 API

| 接口 | 说明 |
|------|------|
| `GET /history?limit=&offset=&keyword=&source_lang=&target_lang=&mode=` | 翻译历史（最新在前，支持筛选），含 `total` |
| `POST /history/{id}/correct` `{translated}` | 纠错：把错译写入术语表并更新历史、清缓存 |
| `DELETE /history` | 清空历史 |
| `GET /glossary/export?source_lang=&target_lang=` | 术语表导出 CSV（带 BOM，Excel 友好） |
| `POST /glossary/import` `{csv, source_lang, target_lang, replace}` | 术语表批量导入 CSV，返回 added/skipped/errors |
| `GET /sessions` · `GET /sessions/{id}` · `DELETE /sessions/{id}` | 同传会话列表 / 详情 / 删除 |
| `GET /sessions/{id}/srt?target_lang=&infer=` | 已保存会话导出双语 SRT |
| `GET /metrics` | 缓存命中率 / 延迟 / 失败率 / 各 provider 累计指标 |
| `GET /glossary?source_lang=&target_lang=` | 查询术语表 |
| `POST /glossary` | 新增术语 `{source, target, source_lang, target_lang}` |
| `DELETE /glossary/{id}` | 删除术语 |
| `POST /glossary/reload` | 重新加载术语掩码 |
| `GET /health` | 健康检查与运行时能力快照（provider / 缓存 / TTS 列表） |
| `GET /offline/status` | 离线模型初始化状态（idle/initializing/ready/error） |
| `POST /offline/init?background=true` | 后台初始化离线模型（不阻塞事件循环） |
| `GET /cache/stats` · `POST /cache/clear` | 查看 / 清空翻译缓存 |
| `GET /tts/providers` · `GET /tts/voices?provider=edge` | TTS 服务商与音色（默认 `edge`，免费免密钥） |
| `WS /ws/conference` | 双向同传房间：首帧 `{type:join, room, name, source_lang, target_lang, mode}`，随后 `{type:text, text}` |
| `WS /ws/voice` · `GET /voice-lab` | 小智式设备握手、PCM16/Opus VAD、服务端 ASR 音频直连（可选）/客户端 STT、可取消翻译/对话路由、设备本地 TTS 指令或服务端流式音频下发；`mode=chat` 走小型 LLM 短上下文 |
| `GET /quality/golden?domain=` · `POST /quality/eval` | golden set 查询与 BLEU/术语保留质量回归打分 |
| `GET /backup/export?note=` · `POST /backup/import` | 版本化全量数据 JSON 导出 / 幂等导入 |
| `POST /api/device-intent/parse` · `/parse-many` · `GET /catalog` | 设备控制意图解析（只解析不执行） |
| `POST /voice-trace/analyze` · `GET /voice-trace/capability` | 语音会话时间线回放与阶段耗时/瓶颈分析 |
| `GET /asr/capability` · `POST /asr/transcribe` | 服务端 ASR 能力查询与转录（默认未启用） |
| `WS /ws/asr/stream` | 流式 ASR：上行 PCM16 二进制帧，控制帧 `{type:config,language}` / `{type:commit}` / `{type:reset}`，下行 `{type:partial\|final,text,ms}` 与 `ready`/`error` |
| `POST /tts/stream` | 流式 TTS：请求体同 `/tts`，返回 `StreamingResponse` 分块音频（`audio/mpeg` 等），Edge 实时分块、其余 provider 缓冲单块 |

## 安全与云端配置

| 环境变量 | 作用 | 默认 |
| --- | --- | --- |
| `AQUILA_CLOUD_PROVIDER` | `mymemory`（零配置）/ `aliyun` / `baidu` / `doubao` | `mymemory` |
| `AQUILA_ALIYUN_AK_ID` / `AQUILA_ALIYUN_AK_SECRET` | 阿里机器翻译凭证；缺任一会自动降级 MyMemory | 空 |
| `AQUILA_BAIDU_APPID` / `AQUILA_BAIDU_SECRET` | 百度翻译凭证 | 空 |
| `AQUILA_DOUBAO_API_KEY` / `AQUILA_DOUBAO_ENDPOINT` / `AQUILA_DOUBAO_MODEL` | 豆包（火山方舟）OpenAI 兼容接口（会议纪要与 `/ws/voice` 对话模式共用） | 空 |
| `AQUILA_DIALOGUE_MODEL` / `AQUILA_DIALOGUE_ENDPOINT` | 对话模式单独覆盖模型/端点（优先于上面），默认小模型 `doubao-lite-32k` | 空 |
| `AQUILA_ASR_ENGINE` / `AQUILA_ASR_MODEL` | 服务端 ASR 引擎与模型；`faster-whisper` 需另装依赖，默认 `none` 不启用 | `none` / `base` |
| `AQUILA_ASR_BEAM_SIZE` / `AQUILA_ASR_CPU_THREADS` | 服务端 ASR 解码 beam 宽与 CPU 线程数（0 = 自动取 `min(8, cpu_count)`）；用于延迟/精度权衡 | `1` / 自动 |
| `AQUILA_CACHE_SIZE` / `AQUILA_TRANSLATE_RETRIES` | 翻译缓存容量与重试次数 | `512` / `2` |
| `AQUILA_CORS_ORIGINS` | 允许的前端来源，逗号分隔；显式 `*` 才放开所有来源 | 仅 localhost:8002 |
| `AQUILA_API_TOKEN` | 设置后 `/translate`、`/languages`、`/tts*`、`/ws/translate` 与 `/ws/voice` 需携带令牌（`X-Aquila-Token` / Bearer / `?token=`）；静态页面保持开放 | 空（本机零配置） |

## 运行测试

```bash
.venv/Scripts/python.exe -m unittest discover -s packages/core/aquila/tests -v
.venv/Scripts/python.exe -m unittest discover -s apps/server/tests -v
```

## 技术栈

- **后端**：Python + FastAPI + WebSocket + SQLite（历史/术语持久化）
- **前端**：HTML5 + CSS3 + 原生 JavaScript（单页，无构建步骤）
- **语音识别**：Web Speech API（浏览器端）
- **语音合成**：6 个 provider —— `webspeech`（浏览器端）、`edge`（微软神经语音，**免费免密钥**）、火山/阿里云/百度/Azure（按请求传凭证）
- **翻译**：
  - 云端：MyMemory（零配置默认）/ 阿里云 / 百度 / 豆包，经 `ResilientTranslator` 包装提供 LRU 缓存 + 重试 + 并发上限
  - 离线：Argos Translate (OpenNMT)
- **安全**：可选 API Token（Header/Bearer/Query）+ 严格 CORS 白名单，默认仅本机可访问
- **参考源码**：`vendor/references/`、`vendor/*`（上游只读，见 `vendor/README.md`）

## 延迟优化建议

1. **使用 WebSocket**：避免 HTTP 请求开销
2. **流式处理**：边识别边翻译，不等待完整句子
3. **本地缓存**：缓存常用翻译结果
4. **预测翻译**：基于上下文预测翻译结果

## License

MIT