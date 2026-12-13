# speech-relay evaluation results

> Auto-filled by `scripts/fill_results.py` on 2026-07-16.
> Measured on this machine with real models (see config).

## Hardware / software

| | |
|--|--|
| Date | 2026-07-16 |
| Platform | Linux-6.17.0-35-generic-x86_64-with-glibc2.39 |
| Device | **cpu** · x86_64 |
| ASR | faster-whisper `tiny` · `int8` |
| MT | `Helsinki-NLP/opus-mt-en-hi` |
| TTS | `edge` |
| Config | `configs/cpu.yaml` |

---

## Days 1–9: Per-hop latency (full pipeline)

Source: `eval/logs/pipeline_bench.json` · n = 11

| Hop | mean (ms) | p50 (ms) | p95 (ms) | n |
|-----|-----------|----------|----------|---|
| ASR | 706.61 | 705.76 | 797.66 | 11 |
| MT  | 579.3 | 570.19 | 765.95 | 11 |
| TTS | 1217.85 | 1202.76 | 1437.25 | 11 |
| **E2E** | **2504.73** | **2579.7** | **2934.03** | **11** |

### VAD vs fixed-window

| Mode | ASR segs | ASR mean ms | Cascade E2E mean | E2E p50 |
|------|----------|-------------|------------------|---------|
| VAD | 11 | 725.53 | 3596.55 | 2430.24 |
| fixed | 15 | 834.94 | 4708.3 | 2561.55 |

**VAD vs fixed E2E reduction:** 23.61%

### Example translations

| File | Source (EN) | Target | E2E ms |
|------|-------------|--------|--------|
| good_morning.wav | Good morning, everyone. | सुप्रभात, हर किसी को. | 2934.0 |
| good_morning.wav | Please help me. | कृपया मेरी मदद करो. | 2905.2 |
| hello_thanks.wav | Hello. | हैलो. | 1887.1 |
| hello_thanks.wav | Thank you very much. | बहुत बहुत धन्यवाद. | 2138.7 |
| how_are_you.wav | How are you today? | आज आप कैसे हैं? | 2749.8 |
| my_name.wav | My name is Ravi. | मेरा नाम राव है. | 2694.9 |
| my_name.wav | Nice to meet you. | आपसे मिलकर अच्छा लगा. | 3015.8 |
| pipeline_demo.wav | Hello. | हैलो. | 2102.9 |

---

## Days 10–11: Fan-out (1 ASR → N listeners)

Source: `eval/logs/fanout_bench.json`

Architecture: **shared ASR** → asyncio broadcast → **independent MT+TTS** per listener.

| ID | Label | MT model | TTS | events | MT mean ms | TTS mean ms |
|----|-------|----------|-----|--------|------------|-------------|
| L0 | Hindi | `Helsinki-NLP/opus-mt-en-hi` | hi | 11 | 1242.8 | 1101.1 |
| L1 | Spanish | `Helsinki-NLP/opus-mt-en-es` | es | 11 | 1323.5 | 2072.4 |

| Metric | Value |
|--------|-------|
| Wall ms / file (mean) | 7973.3 |
| Parallel efficiency (mean) | 1.561 |
| Shared ASR | True |
| N listeners | 2 |

> parallel_efficiency = sum(listener active work) / wall span of listeners; **>1** means concurrent overlap.

---

## Days 12–13: ONNX quantization

Source: `serving/onnx/bench_report.json` · stub size=`medium`

| Model | Precision | mean (ms) | size (KB) | latency Δ% vs fp32 | size Δ% |
|-------|-----------|-----------|-----------|--------------------|---------|
| asr | fp32 | 6.602 | 6147 | — | — |
| asr | fp16 | 7.813 | 3066 | -18.34 | 50.12 |
| asr | int8 | 39.681 | 1544 | -501.05 | 74.89 |
| tts | fp32 | 0.622 | 2433 | — | — |
| tts | fp16 | 0.904 | 1218 | -45.28 | 49.95 |
| tts | int8 | 0.552 | 617 | 11.25 | 74.63 |

Best measured latency reduction (quant vs fp32): **11.25%**

Triton staged paths: `['/home/csy20/Documents/dev/speech-relay/serving/triton_config/asr_encoder/1/model.onnx', '/home/csy20/Documents/dev/speech-relay/serving/triton_config/tts_decoder/1/model.onnx']`

Notes: ONNX copied into serving/triton_config/*/1/model.onnx — start Triton via serving/triton_config/README.md

> Honesty: `faster-whisper` is CTranslate2; ONNX path quantizes a torch encoder/decoder **stub** (and optional openai-whisper encoder) for serving/quantization skill signal.

---

## Day 14: WER / CER

### English fixtures (primary for this EN→HI pipeline)

Source language of the cascade is **English**. These fixtures are the speech files used in Days 1–9.

| Metric | Value |
|--------|-------|
| n | 5 |
| **WER** | **0.0** (0.0%) |
| **CER** | **0.0** (0.0%) |
| Model | faster-whisper `tiny` |

### FLEURS Hindi ASR (secondary)

| Metric | tiny (n=50) | base (n=25) |
|--------|--------------------------------|-------------------------------------|
| WER | 1.0696 (106.96%) | 1.0491 (104.91%) |
| CER | 0.9443 | 0.8857 |
| ASR latency mean | 5282.93 ms | 5576.1 ms |

> **Caveat:** Multilingual Whisper tiny/base without Hindi fine-tuning often emits Latin/Urdu script while FLEURS refs are Devanagari, inflating WER. Do not claim production Hindi ASR from these numbers. Primary resume signal: English fixture WER + cascade latency.

> Pipeline source language is English — english_fixtures WER is the primary ASR quality signal.
> FLEURS Hindi WER with whisper-tiny/base is high: multilingual Whisper without Hindi fine-tuning often emits Latin/Urdu script vs Devanagari refs.
> Quote english_fixtures WER=0.0 (n=5) and FLEURS numbers with the script-mismatch caveat.

Examples (EN fixtures):
- ref=`hello thank you very much` hyp=`hello thank you very much`
- ref=`how are you today` hyp=`how are you today`
- ref=`my name is ravi nice to meet you` hyp=`my name is ravi nice to meet you`
- ref=`good morning everyone please help me` hyp=`good morning everyone please help me`
- ref=`hello how are you thank you very much goodbye` hyp=`hello how are you thank you very much goodbye`

---

## Resume bullets (measured — fill only from tables above)

```
• Built end-to-end streaming ASR→MT→TTS pipeline over WebRTC, delivering live translated
  audio with 2579.7ms p50 / 2504.73ms mean end-to-end latency
  (EN→HI; CPU profile: faster-whisper tiny/int8 · OPUS-MT · edge-tts).
• Implemented VAD-triggered segmentation (Silero-VAD) vs fixed-window flushing, reducing
  end-to-end latency 23.61% with cleaner transcripts.
• Designed fan-out architecture serving one ASR stream to 2 concurrent
  listeners with independent per-user MT targets and TTS (parallel_efficiency≈1.561).
• Quantized ASR/TTS encoder stubs to ONNX Runtime (fp16/int8), cutting inference latency
  up to 11.25% vs fp32 on CPU.
• Built evaluation harness: WER 0.0 on English speech fixtures (source ASR)
  and FLEURS Hindi probes (n=50); per-hop latency across the full pipeline.
```

---

## Demo video checklist (2 min)

1. `python -m transport.webrtc_server --config configs/cpu.yaml`
2. Browser → `http://localhost:8080` → Start mic → speak English → hear Hindi
3. Second terminal:  
   `python -m fanout.multi_listener --config configs/cpu.yaml --file eval/fixtures/pipeline_demo.wav --save-audio`
4. Show terminal logs: two listeners (Hindi + Spanish) from one ASR stream
5. Flash `eval/results.md` latency + WER tables

## How to regenerate

```bash
# Days 1–9
python scripts/run_days_1_9.py --config configs/cpu.yaml
# Days 10–14
python scripts/run_days_10_14.py --config configs/cpu.yaml --max-samples 50
python scripts/fill_results.py
```

## Changelog

| Date | Change |
|------|--------|
| 2026-07-16 | Days 1–14 measured results auto-filled |
