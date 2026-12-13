# Simultaneous Interpretation Model Benchmarks & Evaluation Framework

[简体中文](README.zh-CN.md) · **English**

> **Mission:** Luna Translator is built to be the **world's fastest, most accurate, and most scenario-ready simultaneous interpreting product & open-source solution** — grounded in open, auditable latency (`TTFT` / `TTFA` / `StreamLAAL`), semantic quality (`xCOMET` / `MetricX-24`), and real-world scenario benchmarks.

Luna Translator connects multiple real-time speech-to-speech simultaneous interpreting providers behind one unified Go streaming relay (`/ws/translate`):

- **[Luna Public API](https://simultrans.lunalabs.cn/api-docs)** — Dedicated simultaneous interpreting (**14 input / 19 output languages**, Cantonese `yue` audio, structured terminology hotwords, optional VAD)
- **OpenAI Realtime API** (`gpt-realtime`, BYOK)
- **Google Gemini Live API** (`gemini-4-live-translate`, BYOK)
- **Alibaba Cloud Model Studio Qwen LiveTranslate** (`qwen3.5-livetranslate-flash-realtime`)
- **Custom / Local Open-Source Pipelines** (e.g., Whisper / SenseVoice + local LLM + Kokoro / Piper TTS, see [#46](https://github.com/VUILabsAI/Luna-Translator/issues/46))

This directory defines an **open, reproducible benchmark framework** so developers, researchers, and end-users can compare simultaneous interpreting models side-by-side on identical `16 kHz` audio streams across standard public benchmarks (**FLEURS**, **RealSI**, **CoVoST 2 / MuST-C**) and real-world community test sets.

- **Submit a benchmark report (structured form):** [New Model Benchmark Report](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml)
- **Open benchmark & dataset hub:** [Issue #90](https://github.com/VUILabsAI/Luna-Translator/issues/90)
- **Discuss results, subjective listening impressions & polls:** [GitHub Discussions](https://github.com/VUILabsAI/Luna-Translator/discussions)

---

## 1. Benchmark Tracks (Standard Public Datasets + Real-World Scenarios)

To evaluate both **multilingual breadth** and **real-world live simultaneous interpreting pressure**, benchmarks are organized into 4 complementary tracks:

| Track | Dataset / Source | Audio Style & Length | Language Scope | Primary Focus |
|---|---|---|---|---|
| **Track 1 — Multilingual Breadth** | **[Google FLEURS](https://huggingface.co/datasets/google/fleurs)** ([paper: arXiv:2205.12446](https://arxiv.org/abs/2205.12446), CC-BY-4.0) | Clean read parallel speech (`16 kHz`, ~5–15 s utterances) | 102 languages (directly covers Luna's 14 input / 19 output matrix incl. `zh`, `en`, `ja`, `ko`, `de`, `fr`, `es`, `yue`) | Cross-lingual accuracy (**xCOMET** / **MetricX-24**), accent robustness, baseline `TTFT` / `TTFA`, fast reproducible regression checks |
| **Track 2 — Real-World Simultaneous Interpreting** | **[RealSI](https://github.com/byteresearchcla/RealSI)** ([paper: arXiv:2407.14718](https://arxiv.org/abs/2407.14718)) | **Continuous 3–7 min** spontaneous & unprepared speeches across 10 real-world domains (Tech, Finance, Law, Healthcare, Education, etc.) | `zh → en` & `en → zh` | **Gold standard for live interpreting**: latency-vs-fidelity trade-off (`StreamLAAL`), long-form streaming stability, omission/hallucination rate, pause handling |
| **Track 3 — Lectures & Diverse Speakers** | **[CoVoST 2](https://github.com/facebookresearch/covost)** / **MuST-C** / **CVSS** | Diverse crowd-sourced speakers (CoVoST 2), TED lectures (MuST-C), speech-to-speech pairs (CVSS) | `21 → en`, `en → 15`, TED talks | Long-form lecture coherence, multi-speaker accent generalization, speech-to-speech audio fidelity |
| **Track 4 — Community Real-World Stress Tests** | `benchmarks/datasets/<name>/` (incl. built-in [`solutions/classroom/sample-zh.wav`](../solutions/classroom/sample-zh.wav)) | 15–120 s real-world clips (open-licensed or synthetic) | Any pair, esp. **Chinese–English code-switching**, **Cantonese (`yue`)**, **domain hotwords** | Terminology/hotword hit rate (`LUNA_HOTWORDS`), noisy meetings, fast technical talks, final-utterance preservation on stop |

> **Licensing note:** Do **not** commit copyrighted third-party dataset audio (such as full FLEURS or RealSI audio archives) directly into this repository. Instead, commit only the lightweight metadata / subset IDs, evaluation scripts/configs, and Markdown/JSON benchmark reports under `benchmarks/results/`, referencing official upstream download instructions. Only small open-licensed (`CC0` / `CC-BY-4.0`) or synthetic custom clips may be committed under `benchmarks/datasets/`.

---

## 2. Unified Evaluation Dimensions

Every benchmark submission should measure as many of the following dimensions as practical, clearly distinguishing **measured numbers** from **subjective notes**:

| Category | Metric | Definition & Measurement Notes |
|---|---|---|
| **Latency** | **TTFT (ms, P50 / P90)** | Time from speech onset (first non-silent PCM frame) to first meaningful translated caption delta |
| **Latency** | **TTFA (ms, P50 / P90)** | Time from speech onset to first non-silent translated TTS audio chunk |
| **Latency (Long-Form)** | **StreamLAAL / AL (s)** | Simultaneous lagging metric on continuous 3–7 min streams (especially for **RealSI**) |
| **Translation Fidelity (Primary)** | **xCOMET (`[0, 1]`, ↑ higher is better)** | Neural MT evaluation + error-span detection ([Unbabel/COMET](https://github.com/Unbabel/COMET): `Unbabel/XCOMET-XL` or `Unbabel/XCOMET-XXL`; supports both reference-based and reference-free QE) |
| **Translation Fidelity (Primary)** | **MetricX-24 (`[0, 25]`, ↓ lower is better)** | Google WMT24 MQM error regression metric ([google-research/metricx](https://github.com/google-research/metricx): `google/metricx-24-hybrid-xl-v2p6` / `large` / `xxl`; `0` = no errors, supports reference-based & `--qe`) |
| **Translation Fidelity (Auxiliary)** | **COMET-22 / chrF++ / BLEU / LLM-Judge** | Optional auxiliary metrics alongside xCOMET & MetricX-24 (state exact model/scorer version) |
| **Interpreting Quality** | **Omission & Hallucination Rate** | Dropped clauses, invented content, or premature sentence cut-offs |
| **Terminology** | **Hotword Hit Rate (%)** | Exact hit rate on proper nouns, acronyms, and domain jargon (e.g., `LUNA_HOTWORDS` on vs. off) |
| **Speech & Streaming** | **Audio Naturalness / Flicker / Stop Drain** | TTS pronunciation & prosody (incl. Cantonese `yue`), subtitle flicker/revisions, final utterance preservation on Stop |
| **Cost** | **Est. Cost per Minute (USD)** | Provider token/audio billing normalized to USD per minute of input audio |

---

## 3. Automated Semantic Scoring (`xCOMET` & `MetricX-24`)

Traditional n-gram metrics (`BLEU`) heavily penalize natural simultaneous interpreting paraphrases and word-order compression. Our benchmark standardizes on **neural WMT-grade metrics** that evaluate true semantic fidelity and work both with references (`FLEURS`, `RealSI`, `CoVoST 2`) and reference-free QE (real-world audio):

1. **Standard Prediction File (`predictions.jsonl`)**: Every benchmark run outputs one JSON object per clip & provider:
   ```json
   {"id":"fleurs_zh_en_001","provider":"luna","source":"大家好，今天我们来测试实时同声传译。","hypothesis":"Hello everyone, today we are testing real-time simultaneous interpretation.","reference":"Hello everyone, today we will test real-time simultaneous interpretation."}
   ```
   *(For reference-free QE runs without reference translations, set `"reference": ""`.)*

2. **Score with `xCOMET` (`[0, 1]`, ↑ higher is better, includes span-level error annotations)**:
   ```sh
   # Recommended: Unbabel/XCOMET-XL (or Unbabel/XCOMET-XXL when GPU VRAM permits)
   comet-score -s src.txt -t hyp.txt -r ref.txt \
     --model Unbabel/XCOMET-XL \
     --to_json scores-xcomet.json
   ```

3. **Score with `MetricX-24` (`[0, 25]` MQM error scale, ↓ lower is better, `0` = perfect)**:
   ```sh
   # Hybrid model supports both reference-based and reference-free (--qe) scoring
   python -m metricx24.predict \
     --tokenizer google/mt5-xl \
     --model_name_or_path google/metricx-24-hybrid-xl-v2p6 \
     --max_input_length 1536 \
     --batch_size 1 \
     --input_file predictions.jsonl \
     --output_file scores-metricx24.jsonl
   ```

---

## 4. Fair Reproduction Protocol & Mandatory Submission Artifacts

To ensure apples-to-apples, auditable comparisons across providers:

1. **Use byte-identical input audio**: Uncompressed **`16 kHz`, 16-bit signed little-endian mono PCM WAV** (matching Luna's uniform `/ws/translate` wire format documented in [`docs/engineering-streaming.md`](../docs/engineering-streaming.md)).
2. **Stream at real-time speed (`1.0x`)**: Replay the WAV file through Luna Translator's Web workspace (or Phase B automated CLI runner) so every provider experiences realistic streaming cadence rather than offline batch upload.
3. **Upload verifiable process & result artifacts (Mandatory for Leaderboard)**: Leaderboard entries **must** include the complete, auditable evaluation bundle (input manifest, timestamped streaming trace, raw model hypotheses, and raw `xCOMET` / `MetricX-24` score outputs — see Section 6 below). Posts with only summary numbers or screenshots are welcomed in Discussions as *unverified observations*, not leaderboard entries.
4. **Never commit secrets or unlicensed audio**: Strip `LUNA_API_KEY`, `OPENAI_API_KEY`, `GEMINI_API_KEY`, and `DASHSCOPE_API_KEY` from all logs, configs, and PRs. For large third-party datasets (`FLEURS`, `RealSI`), commit exact clip IDs & metadata in `dataset-manifest.jsonl` rather than copyrighted audio archives.

---

## 5. Community Leaderboard (Baseline & Open Submissions)

> **Status:** Framework live — community submissions are now open! Submit a verifiable artifact bundle via PR under `benchmarks/results/YYYY-MM-DD-<track>-<tag>/` or file the [Model Benchmark Form](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml) linking your data artifacts.

### Track 1: Google FLEURS (Multilingual Parallel Speech)

| Provider | Model / Config | Subset & Lang Pair | TTFT (P50/P90) | TTFA (P50/P90) | xCOMET (↑) | MetricX-24 (↓) | Artifacts & Report |
|---|---|---|---|---|---|---|---|
| **Luna Public API** | `LUNA_API_KEY` | `fleurs-test` (`zh → en`, `en → zh`, `zh → yue`, `en → ja/de`) | *Pending* | *Pending* | *Pending* | *Pending* | [Submit →](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml) |
| **OpenAI Realtime API** | `gpt-realtime` | `fleurs-test` (`zh → en`, `en → zh`) | *Pending* | *Pending* | *Pending* | *Pending* | [Submit →](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml) |
| **Google Gemini Live API** | `gemini-4-live-translate` | `fleurs-test` (`zh → en`, `en → zh`) | *Pending* | *Pending* | *Pending* | *Pending* | [Submit →](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml) |
| **Qwen LiveTranslate** | `qwen3.5-livetranslate-flash-realtime` | `fleurs-test` (`zh → en`, `en → zh`) | *Pending* | *Pending* | *Pending* | *Pending* | [Submit →](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml) |

### Track 2: RealSI (3–7 Min Continuous Simultaneous Interpreting)

| Provider | Model / Config | Split & Direction | StreamLAAL / TTFT | TTFA | xCOMET (↑) | MetricX-24 (↓) | Cost / Min | Artifacts & Report |
|---|---|---|---|---|---|---|---|---|
| **Luna Public API** | `LUNA_API_KEY` | `RealSI` (`zh2en` / `en2zh`) | *Pending* | *Pending* | *Pending* | *Pending* | *TBD* | [Submit →](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml) |
| **OpenAI Realtime API** | `gpt-realtime` | `RealSI` (`zh2en` / `en2zh`) | *Pending* | *Pending* | *Pending* | *Pending* | *TBD* | [Submit →](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml) |
| **Google Gemini Live API** | `gemini-4-live-translate` | `RealSI` (`zh2en` / `en2zh`) | *Pending* | *Pending* | *Pending* | *Pending* | *TBD* | [Submit →](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml) |
| **Qwen LiveTranslate** | `qwen3.5-livetranslate-flash-realtime` | `RealSI` (`zh2en` / `en2zh`) | *Pending* | *Pending* | *Pending* | *Pending* | *TBD* | [Submit →](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml) |

### Track 4: Built-in Classroom & Custom Real-World Reference

| Provider | Model / Config | Clip & Lang Pair | Input → Output Audio | Key Observations | Source |
|---|---|---|---|---|---|
| **Luna Public API (v3)** | Mainland China v3 (`X-API-Key`) | [`solutions/classroom/sample-zh.wav`](../solutions/classroom/sample-zh.wav) (`zh → en`) | `13.81 s → 15.03 s` | Real verified end-to-end text & synthesized English speech; non-empty WAV & transcript archived | [Validation record](../solutions/classroom/validation.md#live-v3-validation) |

---

## 6. Mandatory Artifact Bundle & Directory Convention

Every verified benchmark submission must upload **evaluation data metadata, raw process traces, model hypotheses, and raw scorer outputs** under a dedicated run folder:

```text
benchmarks/
├── README.md
├── README.zh-CN.md
├── templates/
│   └── result-template.md
├── datasets/
│   └── <dataset-name>/                 # Small open-licensed custom sets (CC0 / CC-BY-4.0)
│       ├── README.md                   # Domain, recording setup, license
│       ├── manifest.jsonl              # Clip metadata (schema below)
│       └── audio/                      # 16 kHz 16-bit mono PCM WAV clips
└── results/
    └── YYYY-MM-DD-<track>-<tag>/       # Mandatory verifiable submission bundle
        ├── README.md                   # Summary tables, configs & qualitative analysis
        ├── config.json                 # Non-secret run config (providers, models, VAD, hotwords, commit SHA, region)
        ├── dataset-manifest.jsonl      # Exact clip IDs, durations, source transcripts & references used
        ├── raw-events.jsonl            # Per-clip timestamped streaming trace (onset, TTFT, TTFA, deltas, stop/finished)
        ├── predictions.jsonl           # Standardized {"id","provider","source","hypothesis","reference"} per clip
        ├── scores-xcomet.json          # Raw xCOMET output (system + segment scores + error spans)
        ├── scores-metricx24.jsonl      # Raw MetricX-24 output (segment scores in [0, 25])
        └── summary.json                # Aggregated latency, xCOMET, MetricX-24, hotword hit rate & est. cost
```

| Artifact File | Requirement | Purpose |
|---|---|---|
| `README.md` | **Required** | Human-readable summary table, provider versions, and listening observations |
| `config.json` | **Required** | Reproducible non-secret run config (Luna commit/release, model IDs, VAD, hotwords, network region) |
| `dataset-manifest.jsonl` | **Required** | Exact evaluated samples (`FLEURS` / `RealSI` IDs or custom open-licensed audio paths + transcripts/references) |
| `raw-events.jsonl` | **Required** | Process trace of WebSocket streaming timestamps (`onset_ms`, `first_text_ms`, `first_audio_ms`, deltas, `finished_ms`) |
| `predictions.jsonl` | **Required** | Raw per-clip model outputs paired with source & reference for independent re-scoring |
| `scores-xcomet.json` / `scores-metricx24.jsonl` | **Required (at least one, both recommended)** | Unedited raw outputs from `comet-score` (`xCOMET`) and/or `metricx24.predict` (`MetricX-24`) |
| `summary.json` | **Required** | Machine-readable aggregate metrics for leaderboard updates |

### Standard `manifest.jsonl` Schema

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

## 7. Automated Multi-Provider Runner & How to Contribute

Run all configured providers in `.env` (`luna`, `openai`, `gemini`, `aliyun`, or `demo`) on identical `16 kHz` WAV clips with one command (requires Node.js 22+, zero extra dependencies):

```sh
# 1. Stream a single WAV or a FLEURS / RealSI manifest.jsonl across all ready providers
node benchmarks/scripts/run-benchmark.mjs \
  --wav solutions/classroom/sample-zh.wav \
  --url http://127.0.0.1:8088 \
  --password-file data/admin-password \
  --providers auto \
  --source zh --target en \
  --track custom \
  --out benchmarks/results/$(date +%F)-custom-run

# Or run a full FLEURS / RealSI manifest.jsonl:
node benchmarks/scripts/run-benchmark.mjs \
  --manifest path/to/manifest.jsonl \
  --url http://127.0.0.1:8088 \
  --password-file data/admin-password \
  --providers luna,openai,gemini \
  --track fleurs \
  --out benchmarks/results/$(date +%F)-fleurs-zh-en

# 2. Run xCOMET & MetricX-24 using the commands printed in <out>/README.md, then merge scores:
node benchmarks/scripts/merge-scores.mjs --dir benchmarks/results/$(date +%F)-fleurs-zh-en
```

The runner automatically writes the full auditable bundle (`config.json`, `dataset-manifest.jsonl`, `raw-events.jsonl`, `predictions.jsonl`, `xcomet/<provider>/{src,hyp,ref}.txt`, `summary.json`, and `README.md`) without ever saving API keys or workspace passwords.

### Submitting to the Official Leaderboard

1. **PR submission (Required for Official Leaderboard):** Commit your `benchmarks/results/YYYY-MM-DD-<track>-<short-name>/` bundle (including `scores-xcomet-*.json` and/or `scores-metricx24.jsonl`), verify no secrets via `python3 scripts/check-public-content.py`, and open a Pull Request referencing `#90`.
2. **Structured Issue Report:** File the [Model Benchmark Report Form](https://github.com/VUILabsAI/Luna-Translator/issues/new?template=model_benchmark.yml) linking your PR or artifact bundle.
3. **Discussion & Listening Reviews:** Share subjective impressions in [Discussion #95](https://github.com/VUILabsAI/Luna-Translator/discussions/95).
