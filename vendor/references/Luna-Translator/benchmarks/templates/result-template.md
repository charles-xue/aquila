# Model Benchmark Report: <Track / Dataset> (<Lang Pair>)

- **Date:** YYYY-MM-DD
- **Contributor:** @your-github-handle
- **Luna Translator version / commit:** `v0.3.3` (or commit SHA)
- **Dataset & Subset:** e.g. `FLEURS (test, 50 clips)` / `RealSI (zh2en, tech+finance)` / `Custom`
- **Language Pair(s):** e.g. `zh → en`, `en → zh`, `zh → yue`
- **Network / Region:** e.g. Tokyo / Singapore / Mainland China / US-West
- **Scorers Used:** e.g. `Unbabel/XCOMET-XL` (`[0, 1]` ↑) + `google/metricx-24-hybrid-xl-v2p6` (`[0, 25]` ↓)

## 1. Uploaded Process & Result Artifacts (Mandatory for Leaderboard)

Check all files included in this run directory (`benchmarks/results/YYYY-MM-DD-<track>-<tag>/`):

- [ ] `config.json` (non-secret run configuration)
- [ ] `dataset-manifest.jsonl` (exact clip IDs, durations, source transcripts & reference translations)
- [ ] `raw-events.jsonl` (per-clip streaming timestamps: onset, TTFT, TTFA, deltas, finished)
- [ ] `predictions.jsonl` (raw hypotheses per clip & provider)
- [ ] `scores-xcomet.json` (raw `comet-score --to_json` output with segment scores & error spans)
- [ ] `scores-metricx24.jsonl` (raw `metricx24.predict` output in `[0, 25]`)
- [ ] `summary.json` (aggregated metrics)

## 2. Provider Configurations

> Never include API keys or secrets.

| Provider | Model ID | VAD / Hotwords / Voice Config |
|---|---|---|
| **Luna Public API** | `LUNA_API_KEY` | `LUNA_ENABLE_VAD=false`, hotwords: yes/no |
| **OpenAI Realtime API** | `gpt-realtime` | `OPENAI_REALTIME_VOICE=alloy` |
| **Google Gemini Live API** | `gemini-4-live-translate` | `GEMINI_LIVE_VOICE=default` |
| **Qwen LiveTranslate** | `qwen3.5-livetranslate-flash-realtime` | region: `cn-beijing` |

## 3. Quantitative Results

| Provider | Clips / Duration | TTFT (P50 / P90) | TTFA (P50 / P90) | xCOMET (↑) | MetricX-24 (↓) | Term Hit Rate | Est. Cost / Min |
|---|---|---|---|---|---|---|---|
| **Luna Public API** | | ms / ms | ms / ms | | | % | $ |
| **OpenAI Realtime API** | | ms / ms | ms / ms | | | % | $ |
| **Google Gemini Live API** | | ms / ms | ms / ms | | | % | $ |
| **Qwen LiveTranslate** | | ms / ms | ms / ms | | | % | $ |

## 4. Side-by-Side Sample Outputs & xCOMET Error Spans

> Pick 1–2 representative utterances (e.g., dense technical terms, fast speech, or code-switching).

- **Clip ID:** ...
- **Source transcript:** ...
- **Reference translation:** ...
- **Luna Public API:** ... *(xCOMET / MetricX-24 score + notable spans)*
- **OpenAI Realtime API:** ... *(xCOMET / MetricX-24 score + notable spans)*
- **Google Gemini Live API:** ... *(xCOMET / MetricX-24 score + notable spans)*
- **Qwen LiveTranslate:** ... *(xCOMET / MetricX-24 score + notable spans)*

## 5. Qualitative Observations & Trade-offs

- **Latency & responsiveness:** ...
- **Accuracy, omissions & hallucinations (referencing xCOMET spans):** ...
- **TTS voice naturalness & fluency:** ...
- **Streaming stability (flicker / long turns / stop drain):** ...
- **Overall takeaway (which provider fits which scenario):** ...
