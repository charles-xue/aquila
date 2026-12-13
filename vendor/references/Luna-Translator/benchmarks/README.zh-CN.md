# 实时同声传译模型评测基准与对比框架

**简体中文** · [English](README.md)

> **产品定位与目标：** Luna 同传（Luna Translator）致力于打造**世界上最快的实时同声传译产品——最快、最准、最贴合真实场景的产品与全场景开源解决方案**，用公开、可复现、可审计的延迟（`TTFT` / `TTFA` / `StreamLAAL`）、语义评分（`xCOMET` / `MetricX-24`）与真实场景评测持续迭代。

Luna Translator 通过统一的 Go 流式同传中继（`/ws/translate`）支持自由切换多家实时语音同传模型：

- **[Luna 公共 API](https://simultrans.lunalabs.cn/api-docs)**（专用同传，支持 **14 种输入语言 / 19 种输出语言**、粤语 `yue` 译音、结构化术语热词与可选 VAD）
- **OpenAI Realtime API**（`gpt-realtime`，BYOK）
- **Google Gemini Live API**（`gemini-4-live-translate`，BYOK）
- **阿里云百炼 Qwen LiveTranslate**（`qwen3.5-livetranslate-flash-realtime`）
- **自定义 / 全本地开源管线**（如 Whisper / SenseVoice + 本地 LLM + Kokoro / Piper TTS，见 [#46](https://github.com/VUILabsAI/Luna-Translator/issues/46)）

本目录定义了**开放、可复现的同传模型评测框架**，覆盖学术与行业通用的公开基准数据集（**Google FLEURS**、**RealSI**、**CoVoST 2 / MuST-C**）及社区真实场景测试集，帮助开发者和用户在完全一致的 `16 kHz` 音频输入下横向对比各家模型的延迟、准确度、语音自然度与成本差异。

- **提交评测报告（结构化表单）：** [提交同传模型评测报告](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml)
- **评测与数据集征集总帖：** [Issue #90](https://github.com/VUILabsAI/Luna-Translator/issues/90)
- **主观听感对比、问答与投票：** [GitHub Discussions 社区讨论](https://github.com/VUILabsAI/Luna-Translator/discussions)

---

## 一、四大评测赛道（通用公开基准 + 真实场景）

为了同时衡量**多语种覆盖广度**与**真实长时同声传译抗压能力**，评测分为 4 个互补赛道：

| 赛道 | 推荐基准数据集 | 音频形态与时长 | 语种覆盖 | 核心考察点 |
|---|---|---|---|---|
| **赛道 1：多语种广度基准** | **[Google FLEURS](https://huggingface.co/datasets/google/fleurs)**（[论文 arXiv:2205.12446](https://arxiv.org/abs/2205.12446)，CC-BY-4.0） | 清晰朗读平行语料（`16 kHz`，单句约 5–15 秒） | 102 种语言（完整覆盖 Luna 14 输入 / 19 输出语种矩阵，含中、英、日、韩、德、法、西、粤语等） | 多语种准确率（**xCOMET** / **MetricX-24**）、口音鲁棒性、基础 `TTFT`/`TTFA`、快速可复现回归对比 |
| **赛道 2：真实长音频同声传译** | **[RealSI](https://github.com/byteresearchcla/RealSI)**（[论文 arXiv:2407.14718](https://arxiv.org/abs/2407.14718)） | **3–7 分钟连续真实即兴演讲**，覆盖科技、医疗、教育、金融、法律、环保、科学、艺术等 10 大领域 | 中译英（`zh2en`）与英译中（`en2zh`） | **同传场景黄金基准**：延迟与忠实度权衡（`StreamLAAL`）、长流稳定性、漏译/幻觉率、长停顿切分表现 |
| **赛道 3：讲座与多说话人基准** | **[CoVoST 2](https://github.com/facebookresearch/covost)** / **MuST-C** / **CVSS** | 众包多说话人（CoVoST 2）、TED 演讲（MuST-C）、语音到语音配对（CVSS） | `21 → en`、`en → 15`、TED 讲座 | 听课/峰会连续上下文连贯性、多说话人口音泛化、语音到语音译音保真度 |
| **赛道 4：社区真实压力场景** | `benchmarks/datasets/<name>/`（含仓库内置 [`solutions/classroom/sample-zh.wav`](../solutions/classroom/sample-zh.wav)） | 15–120 秒真实或合成场景音频（需开放授权） | 任意语种，优先征集**中英混说**、**粤语（`yue`）**、**专业术语热词**、**嘈杂会议室** | 术语热词命中率（`LUNA_HOTWORDS`）、噪音抗干扰、快语速演讲、停止收音时尾句完整保留 |

> **版权与合规说明：** 请**不要**将第三方大型数据集原始音频（如 FLEURS / RealSI 完整音频包）直接提交到本仓库。提交评测结果 PR 时，只需在 `benchmarks/results/` 下提交评测配置、样本 ID 列表和 Markdown/JSON 报告，音频按官方上游脚本自行获取。仅允许在 `benchmarks/datasets/` 下提交明确开放授权（`CC0` / `CC-BY-4.0`）或合成的小体积自定义样例音频。

---

## 二、统一评测维度

鼓励在每份报告中尽量记录客观测量值，并将**量化指标**与**主观听感体验**分开呈现：

| 分类 | 核心指标 | 口径说明 |
|---|---|---|
| **响应延迟** | **TTFT（首字译文延迟，ms，P50 / P90）** | 从有效语音起始帧到收到首条有效译文字幕的耗时 |
| **出声延迟** | **TTFA（首音译音延迟，ms，P50 / P90）** | 从有效语音起始帧到收到首段非静音译音音频帧的耗时 |
| **长流同传延迟** | **StreamLAAL / AL（秒）** | 3–7 分钟连续音频（如 **RealSI**）上的流式同传平均滞后 |
| **翻译准确度（主指标）** | **xCOMET（`[0, 1]`，↑ 越高越好）** | WMT 神经评估指标 + 错误片段标注（[Unbabel/COMET](https://github.com/Unbabel/COMET)：`Unbabel/XCOMET-XL` 或 `Unbabel/XCOMET-XXL`，同时支持有参考译文与无参考 QE 打分） |
| **翻译准确度（主指标）** | **MetricX-24（`[0, 25]`，↓ 越低越好）** | Google WMT24 MQM 误差回归指标（[google-research/metricx](https://github.com/google-research/metricx)：`google/metricx-24-hybrid-xl-v2p6` / `large` / `xxl`，`0` 分表示无错，支持有参考与 `--qe` 无参考打分） |
| **翻译准确度（辅助指标）** | **COMET-22 / chrF++ / BLEU / LLM-Judge** | 可选补充指标，与 xCOMET / MetricX-24 并列展示（需注明模型/工具版本） |
| **同传忠实度** | **漏译率 & 幻觉率** | 统计整句丢失、无中生有、抢话截断等真实听感痛点 |
| **术语表现** | **热词命中率（%）** | 专有名词、缩略语、行业术语命中率（如对比开启/关闭 `LUNA_HOTWORDS`） |
| **语音与稳定性** | **译音自然度 / 字幕闪烁 / 尾句完整性** | 语音流利度与口音（含粤语）、字幕反复回改闪烁情况、点击停止时尾句是否完整 |
| **单位成本** | **每分钟预估成本（USD / min）** | 换算为每分钟输入音频的 API 费用，方便开发者做成本选型 |

---

## 三、自动化语义评分标准（`xCOMET` & `MetricX-24`）

传统词面指标（如 `BLEU`）会严重误杀同声传译中合理的口语意译与语序重组。本框架统一采用 WMT 业界公认的神经评估指标 **`xCOMET`** 与 **`MetricX-24`**（同时支持 `FLEURS`/`RealSI` 有参考译文评分与真实录音无参考 QE 评分）：

1. **统一预测输出文件（`predictions.jsonl`）**：每条样本 × 每个服务商输出一行 JSON：
   ```json
   {"id":"fleurs_zh_en_001","provider":"luna","source":"大家好，今天我们来测试实时同声传译。","hypothesis":"Hello everyone, today we are testing real-time simultaneous interpretation.","reference":"Hello everyone, today we will test real-time simultaneous interpretation."}
   ```
   *（若无人工参考译文，可将 `"reference": ""` 并走无参考 QE 模式。）*

2. **使用 `xCOMET` 评分（`[0, 1]`，↑ 越高越好，附逐句错误片段标注）**：
   ```sh
   # 推荐 Unbabel/XCOMET-XL（显存充足可用 Unbabel/XCOMET-XXL）
   comet-score -s src.txt -t hyp.txt -r ref.txt \
     --model Unbabel/XCOMET-XL \
     --to_json scores-xcomet.json
   ```

3. **使用 `MetricX-24` 评分（`[0, 25]` MQM 误差分，↓ 越低越好，`0` 为满分）**：
   ```sh
   # Hybrid 模型同时支持有参考与无参考（加 --qe）打分
   python -m metricx24.predict \
     --tokenizer google/mt5-xl \
     --model_name_or_path google/metricx-24-hybrid-xl-v2p6 \
     --max_input_length 1536 \
     --batch_size 1 \
     --input_file predictions.jsonl \
     --output_file scores-metricx24.jsonl
   ```

---

## 四、公平复现约定与必传过程/结果数据要求

为确保各模型对比结果**可审计、可复现、杜绝“只贴截图/只报结论”**，所有入榜评测必须遵守：

1. **字节级一致音频输入**：统一使用无压缩 **`16 kHz`、16-bit 有符号小端单声道 PCM WAV**（与 [`docs/engineering-streaming.md`](../docs/engineering-streaming.md) 协议一致）。
2. **按 `1.0x` 实时速率推流**：通过 Luna Web 工作区或阶段 B 一键脚本实时推流，还原真实同传流式节奏，而非离线整段上传。
3. **必须上传完整的过程数据与结果数据（入榜硬性要求）**：入榜 PR 或评测报告**必须附带评测样本清单、逐句流式时间戳日志、各模型原始输出、以及 `xCOMET` / `MetricX-24` 原始打分文件**（详见第六节清单）。仅贴汇总数字或主观文字的帖子欢迎发在 Discussions 作为*未核验体验反馈*，不计入正式榜单。
4. **严禁泄露密钥或上传无授权版权音频**：提交前务必移除 `LUNA_API_KEY`、`OPENAI_API_KEY`、`GEMINI_API_KEY`、`DASHSCOPE_API_KEY`；第三方大型数据集（`FLEURS` / `RealSI`）在 `dataset-manifest.jsonl` 中记录精确样本 ID 与参考文本即可，勿上传第三方版权音频原包。

---

## 五、社区对比榜单（基线与开放提交）

> **当前状态：** 评测框架已上线，欢迎社区提交首批附完整过程与结果数据的横向对比！可通过 PR 提交到 `benchmarks/results/YYYY-MM-DD-<track>-<tag>/` 或填写 [模型评测表单](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml) 附数据包链接入榜。

### 赛道 1：Google FLEURS（多语种平行语音）

| 服务商 | 模型 / 配置 | 数据子集与语向 | TTFT（P50/P90） | TTFA（P50/P90） | xCOMET (↑) | MetricX-24 (↓) | 过程与报告 |
|---|---|---|---|---|---|---|---|
| **Luna 公共 API** | `LUNA_API_KEY` | `fleurs-test`（`zh → en`、`en → zh`、`zh → yue`、`en → ja/de`） | *待基线* | *待基线* | *待基线* | *待基线* | [提交评测 →](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml) |
| **OpenAI Realtime API** | `gpt-realtime` | `fleurs-test`（`zh → en`、`en → zh`） | *待基线* | *待基线* | *待基线* | *待基线* | [提交评测 →](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml) |
| **Google Gemini Live API** | `gemini-4-live-translate` | `fleurs-test`（`zh → en`、`en → zh`） | *待基线* | *待基线* | *待基线* | *待基线* | [提交评测 →](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml) |
| **百炼 Qwen LiveTranslate** | `qwen3.5-livetranslate-flash-realtime` | `fleurs-test`（`zh → en`、`en → zh`） | *待基线* | *待基线* | *待基线* | *待基线* | [提交评测 →](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml) |

### 赛道 2：RealSI（3–7 分钟连续真实同声传译）

| 服务商 | 模型 / 配置 | 分集与语向 | StreamLAAL / TTFT | TTFA | xCOMET (↑) | MetricX-24 (↓) | 每分钟成本 | 过程与报告 |
|---|---|---|---|---|---|---|---|---|
| **Luna 公共 API** | `LUNA_API_KEY` | `RealSI`（`zh2en` / `en2zh`） | *待基线* | *待基线* | *待基线* | *待基线* | *待补充* | [提交评测 →](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml) |
| **OpenAI Realtime API** | `gpt-realtime` | `RealSI`（`zh2en` / `en2zh`） | *待基线* | *待基线* | *待基线* | *待基线* | *待补充* | [提交评测 →](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml) |
| **Google Gemini Live API** | `gemini-4-live-translate` | `RealSI`（`zh2en` / `en2zh`） | *待基线* | *待基线* | *待基线* | *待基线* | *待补充* | [提交评测 →](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml) |
| **百炼 Qwen LiveTranslate** | `qwen3.5-livetranslate-flash-realtime` | `RealSI`（`zh2en` / `en2zh`） | *待基线* | *待基线* | *待基线* | *待基线* | *待补充* | [提交评测 →](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml) |

### 赛道 4：仓库内置听课样例与真实场景参考

| 服务商 | 模型 / 配置 | 样例与语向 | 原音 → 译音时长 | 关键核验结果 | 记录 |
|---|---|---|---|---|---|
| **Luna 公共 API（v3）** | 国内同传 v3（`X-API-Key`） | [`solutions/classroom/sample-zh.wav`](../solutions/classroom/sample-zh.wav)（`zh → en`） | `13.81 s → 15.03 s` | 真实端到端中译英译文与英文合成语音已归档，无截断 | [实测验收记录](../solutions/classroom/validation.md) |

---

## 六、必传数据包结构（过程数据 + 分数与结果数据）

每次正式入榜评测需在 `benchmarks/results/YYYY-MM-DD-<track>-<tag>/` 下提交完整的**评测数据清单、过程日志、原始预测与打分结果**：

```text
benchmarks/
├── README.md
├── README.zh-CN.md
├── templates/
│   └── result-template.md
├── datasets/
│   └── <dataset-name>/                 # 开放授权小体积自定义测试集（CC0 / CC-BY-4.0）
│       ├── README.md                   # 场景、录制条件与授权说明
│       ├── manifest.jsonl              # 音频清单（结构见下）
│       └── audio/                      # 16 kHz 16-bit 单声道 PCM WAV
└── results/
    └── YYYY-MM-DD-<track>-<tag>/       # 正式入榜必传数据包
        ├── README.md                   # 可读性汇总表、配置说明与听感总结
        ├── config.json                 # 脱敏运行配置（服务商、模型 ID、VAD、热词、Luna 版本、网络地域）
        ├── dataset-manifest.jsonl      # 实际评测样本清单（FLEURS/RealSI ID、时长、原文与参考译文）
        ├── raw-events.jsonl            # 过程数据：逐句流式时间戳日志（起音、TTFT、TTFA、增量字幕、结束事件）
        ├── predictions.jsonl           # 原始模型译文（{"id","provider","source","hypothesis","reference"}）
        ├── scores-xcomet.json          # xCOMET 原始打分结果（系统总分 + 逐句分 + 错误片段标注）
        ├── scores-metricx24.jsonl      # MetricX-24 原始打分结果（逐句 0–25 误差分）
        └── summary.json                # 汇总指标 JSON（延迟分位、xCOMET、MetricX-24、热词命中率、预估成本）
```

| 文件 | 是否必传 | 作用 |
|---|---|---|
| `README.md` | **必传** | 展示对比汇总表、模型版本与主观听感差异 |
| `config.json` | **必传** | 脱敏实验参数，保证结果可复现 |
| `dataset-manifest.jsonl` | **必传** | 明确具体评测的样本集合与参考译文（自定义开放音频可附 `audio/`） |
| `raw-events.jsonl` | **必传** | 记录 WebSocket 流式全过程时间戳（起音、首字、首音、中间字幕、结束），核验延迟真实性 |
| `predictions.jsonl` | **必传** | 保留各模型原始输出，支持第三方随时用新指标重新复算 |
| `scores-xcomet.json` / `scores-metricx24.jsonl` | **至少传其一（强烈建议两者都传）** | `comet-score`（`xCOMET`）与 `metricx24.predict`（`MetricX-24`）未修改原始打分输出 |
| `summary.json` | **必传** | 机器可读的聚合分数，方便自动更新总榜 |

### `manifest.jsonl` 示例

```json
{
  "id": "fleurs_zh_en_001",
  "dataset": "fleurs",
  "audio_path": "audio/clip_001.wav",
  "duration_sec": 12.4,
  "source_lang": "zh",
  "target_langs": ["en", "ja", "yue"],
  "domain": "general",
  "hotwords": [{"source": "同声传译", "target": "simultaneous interpretation"}],
  "transcript": "大家好，今天我们来测试实时同声传译模型的延迟与准确度。",
  "reference_translations": {
    "en": "Hello everyone, today we are benchmarking the latency and accuracy of real-time simultaneous interpretation models."
  },
  "license": "CC-BY-4.0"
}
```

---

## 七、一键多模型自动评测脚本（CLI）与参与方式

使用仓库内置零依赖脚本（需 Node.js 22+），一条命令即可把同一段 `16 kHz` WAV 或 `FLEURS` / `RealSI` `manifest.jsonl` 自动走本地 `/ws/translate` 跑完 `.env` 里已配好的全部模型，并自动生成整套可审计的过程与结果数据包：

```sh
# 1. 用单个 WAV 快速跑完所有已就绪服务商（--providers auto）
node benchmarks/scripts/run-benchmark.mjs \
  --wav solutions/classroom/sample-zh.wav \
  --url http://127.0.0.1:8088 \
  --password-file data/admin-password \
  --providers auto \
  --source zh --target en \
  --track custom \
  --out benchmarks/results/$(date +%F)-custom-run

# 或批量评测 FLEURS / RealSI 的 manifest.jsonl：
node benchmarks/scripts/run-benchmark.mjs \
  --manifest path/to/manifest.jsonl \
  --url http://127.0.0.1:8088 \
  --password-file data/admin-password \
  --providers luna,openai,gemini \
  --track fleurs \
  --out benchmarks/results/$(date +%F)-fleurs-zh-en

# 2. 按生成目录 README.md 中的命令跑完 xCOMET / MetricX-24 评分后，一键回填汇总表：
node benchmarks/scripts/merge-scores.mjs --dir benchmarks/results/$(date +%F)-fleurs-zh-en
```

脚本会自动产出 `config.json`（不含密钥与密码）、`dataset-manifest.jsonl`、`raw-events.jsonl`、`predictions.jsonl`、`xcomet/<provider>/{src,hyp,ref}.txt`、`summary.json` 与 `README.md`。

### 正式入榜提交流程

1. **PR 入榜（正式榜单必选）：** 将包含 `scores-xcomet-*.json` 与/或 `scores-metricx24.jsonl` 的完整 `benchmarks/results/YYYY-MM-DD-<track>-<name>/` 目录运行 `python3 scripts/check-public-content.py` 核验无密钥泄露后提 PR 并关联 `#90`。
2. **结构化表单提交：** 填写 [同传模型评测报告表单](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml) 附数据包或 PR 链接。
3. **社区听感讨论：** 欢迎在 [Discussion #95](https://github.com/VUILabsAI/Luna-Translator/discussions/95) 交流各模型主观体验与场景对比。
