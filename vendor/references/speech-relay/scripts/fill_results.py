"""Fill eval/results.md from measured JSON logs (no invented numbers)."""

from __future__ import annotations

import json
import platform
from datetime import date
from pathlib import Path
from typing import Any, Dict, Optional


def _load(path: Path) -> Optional[Dict[str, Any]]:
    if not path.exists():
        return None
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return None


def _hop(stats: dict, key: str, field: str = "mean_ms") -> str:
    s = stats.get(key) or {}
    if not s or s.get("n", 0) == 0:
        return "—"
    return str(s.get(field, "—"))


def fill_results(root: Path) -> Path:
    logs = root / "eval" / "logs"
    pipeline = _load(logs / "pipeline_bench.json") or {}
    asr_cmp = _load(logs / "asr_vad_compare.json") or {}
    lat_bench = _load(logs / "latency_bench.json") or {}
    onnx = _load(root / "serving" / "onnx" / "bench_report.json") or {}
    wer = _load(logs / "wer_cer.json") or {}
    fanout = _load(logs / "fanout_bench.json") or _load(logs / "fanout_last.json") or {}

    hops = pipeline.get("hops") or {}
    modes = lat_bench.get("modes") or {}
    vad_e2e = (modes.get("vad") or {}).get("e2e") or {}
    fixed_e2e = (modes.get("fixed") or {}).get("e2e") or {}
    vad_asr = (asr_cmp.get("modes") or {}).get("vad") or {}
    fixed_asr = (asr_cmp.get("modes") or {}).get("fixed") or {}

    reduction = lat_bench.get("vad_vs_fixed_e2e_reduction_pct")
    if reduction is None and vad_e2e.get("mean_ms") and fixed_e2e.get("mean_ms"):
        reduction = round(
            100.0 * (1.0 - vad_e2e["mean_ms"] / fixed_e2e["mean_ms"]), 2
        )

    cfg = pipeline.get("config") or {}
    asr_cfg = cfg.get("asr") or {}
    examples = pipeline.get("examples") or []
    ex_rows = "\n".join(
        f"| {e.get('file','')} | {e.get('src','')[:40]} | {e.get('tgt','')[:40]} | "
        f"{e.get('e2e_ms','')} |"
        for e in examples[:8]
    ) or "| — | — | — | — |"

    # ONNX table
    onnx_rows = []
    best_reduction = None
    for kind, block in (onnx.get("variants") or {}).items():
        for prec, b in (block.get("bench") or {}).items():
            if "mean_ms" in b:
                red = b.get("latency_reduction_pct", "—")
                if isinstance(red, (int, float)) and prec != "fp32":
                    if best_reduction is None or red > best_reduction:
                        best_reduction = red
                szr = b.get("size_reduction_pct", "—")
                onnx_rows.append(
                    f"| {kind} | {prec} | {b['mean_ms']:.3f} | {b.get('size_kb', 0):.0f} | {red} | {szr} |"
                )
    onnx_table = "\n".join(onnx_rows) or "| — | — | — | — | — | — |"

    # Fan-out section
    fan_listeners = fanout.get("listeners") or []
    fan_rows = []
    if fan_listeners and fanout.get("per_listener"):
        for lis in fan_listeners:
            lid = lis.get("id")
            entries = (fanout.get("per_listener") or {}).get(lid) or []
            n = sum(e.get("n", 0) for e in entries)
            mt_vals = [e.get("mt_mean_ms") for e in entries if e.get("mt_mean_ms") is not None]
            tts_vals = [e.get("tts_mean_ms") for e in entries if e.get("tts_mean_ms") is not None]
            mt_m = round(sum(mt_vals) / len(mt_vals), 1) if mt_vals else "—"
            tts_m = round(sum(tts_vals) / len(tts_vals), 1) if tts_vals else "—"
            fan_rows.append(
                f"| {lid} | {lis.get('label')} | `{lis.get('mt_model','')[:40]}` | "
                f"{lis.get('tts_lang')} | {n} | {mt_m} | {tts_m} |"
            )
    elif fanout.get("listeners") and fanout.get("concurrency"):
        for lis in fan_listeners:
            fan_rows.append(
                f"| {lis.get('id')} | {lis.get('label')} | `{lis.get('mt_model','')[:40]}` | "
                f"{lis.get('tts_lang')} | — | — | — |"
            )
    fan_table = "\n".join(fan_rows) or "| — | — | — | — | — | — | — |"

    conc = {}
    if fanout.get("concurrency"):
        # mean parallel efficiency across files
        pe = [
            c.get("parallel_efficiency", 0)
            for c in fanout["concurrency"]
            if isinstance(c, dict)
        ]
        if pe:
            conc = {
                "parallel_efficiency_mean": round(sum(pe) / len(pe), 3),
                "n_files": len(pe),
                "wall_ms_mean": fanout.get("wall_ms_mean", "—"),
            }
    elif fanout.get("concurrency") and isinstance(fanout["concurrency"], dict):
        conc = fanout["concurrency"]

    # WER
    fleurs = (wer.get("tasks") or {}).get("fleurs_hi") or wer
    fleurs_base = (wer.get("tasks") or {}).get("fleurs_hi_base") or {}
    en_fix = (wer.get("tasks") or {}).get("english_fixtures") or {}
    wer_mock = wer.get("mock") or fleurs.get("mock")
    wer_notes = wer.get("notes") or []

    hw = platform.processor() or platform.machine()
    try:
        import torch

        gpu = "cuda" if torch.cuda.is_available() else "cpu"
        if torch.cuda.is_available():
            hw = torch.cuda.get_device_name(0)
    except Exception:
        gpu = "cpu"

    mock_note = (
        "**Includes mock tasks** — check each section."
        if pipeline.get("mock") or lat_bench.get("mock") or wer_mock
        else "Measured on this machine with real models (see config)."
    )

    md = f"""# speech-relay evaluation results

> Auto-filled by `scripts/fill_results.py` on {date.today()}.
> {mock_note}

## Hardware / software

| | |
|--|--|
| Date | {date.today()} |
| Platform | {platform.platform()} |
| Device | **{gpu}** · {hw} |
| ASR | faster-whisper `{asr_cfg.get('model_size', '?')}` · `{asr_cfg.get('compute_type', '?')}` |
| MT | `{cfg.get('mt_model', '?')}` |
| TTS | `{cfg.get('tts_backend', '?')}` |
| Config | `configs/cpu.yaml` |

---

## Days 1–9: Per-hop latency (full pipeline)

Source: `eval/logs/pipeline_bench.json` · n = {_hop(hops, 'e2e', 'n')}

| Hop | mean (ms) | p50 (ms) | p95 (ms) | n |
|-----|-----------|----------|----------|---|
| ASR | {_hop(hops, 'asr')} | {_hop(hops, 'asr', 'p50_ms')} | {_hop(hops, 'asr', 'p95_ms')} | {_hop(hops, 'asr', 'n')} |
| MT  | {_hop(hops, 'mt')} | {_hop(hops, 'mt', 'p50_ms')} | {_hop(hops, 'mt', 'p95_ms')} | {_hop(hops, 'mt', 'n')} |
| TTS | {_hop(hops, 'tts')} | {_hop(hops, 'tts', 'p50_ms')} | {_hop(hops, 'tts', 'p95_ms')} | {_hop(hops, 'tts', 'n')} |
| **E2E** | **{_hop(hops, 'e2e')}** | **{_hop(hops, 'e2e', 'p50_ms')}** | **{_hop(hops, 'e2e', 'p95_ms')}** | **{_hop(hops, 'e2e', 'n')}** |

### VAD vs fixed-window

| Mode | ASR segs | ASR mean ms | Cascade E2E mean | E2E p50 |
|------|----------|-------------|------------------|---------|
| VAD | {vad_asr.get('segments', '—')} | {vad_asr.get('asr_latency_mean_ms', '—')} | {vad_e2e.get('mean_ms', '—')} | {vad_e2e.get('p50_ms', '—')} |
| fixed | {fixed_asr.get('segments', '—')} | {fixed_asr.get('asr_latency_mean_ms', '—')} | {fixed_e2e.get('mean_ms', '—')} | {fixed_e2e.get('p50_ms', '—')} |

**VAD vs fixed E2E reduction:** {reduction if reduction is not None else '—'}%

### Example translations

| File | Source (EN) | Target | E2E ms |
|------|-------------|--------|--------|
{ex_rows}

---

## Days 10–11: Fan-out (1 ASR → N listeners)

Source: `eval/logs/fanout_bench.json`

Architecture: **shared ASR** → asyncio broadcast → **independent MT+TTS** per listener.

| ID | Label | MT model | TTS | events | MT mean ms | TTS mean ms |
|----|-------|----------|-----|--------|------------|-------------|
{fan_table}

| Metric | Value |
|--------|-------|
| Wall ms / file (mean) | {conc.get('wall_ms_mean', fanout.get('wall_ms_mean', '—'))} |
| Parallel efficiency (mean) | {conc.get('parallel_efficiency_mean', conc.get('parallel_efficiency', '—'))} |
| Shared ASR | {fanout.get('shared_asr', True)} |
| N listeners | {len(fan_listeners) or '—'} |

> parallel_efficiency = sum(listener active work) / wall span of listeners; **>1** means concurrent overlap.

---

## Days 12–13: ONNX quantization

Source: `serving/onnx/bench_report.json` · stub size=`{onnx.get('size', '?')}`

| Model | Precision | mean (ms) | size (KB) | latency Δ% vs fp32 | size Δ% |
|-------|-----------|-----------|-----------|--------------------|---------|
{onnx_table}

Best measured latency reduction (quant vs fp32): **{best_reduction if best_reduction is not None else '—'}%**

Triton staged paths: `{onnx.get('triton_staged', [])}`

Notes: {(lambda n: ' '.join(n) if n else '—')(onnx.get('notes') or [])}

> Honesty: `faster-whisper` is CTranslate2; ONNX path quantizes a torch encoder/decoder **stub** (and optional openai-whisper encoder) for serving/quantization skill signal.

---

## Day 14: WER / CER

### English fixtures (primary for this EN→HI pipeline)

Source language of the cascade is **English**. These fixtures are the speech files used in Days 1–9.

| Metric | Value |
|--------|-------|
| n | {en_fix.get('n', '—')} |
| **WER** | **{en_fix.get('wer', '—')}** ({en_fix.get('wer_pct', '—')}%) |
| **CER** | **{en_fix.get('cer', '—')}** ({en_fix.get('cer_pct', '—')}%) |
| Model | faster-whisper `{en_fix.get('model_size', asr_cfg.get('model_size', 'tiny'))}` |

### FLEURS Hindi ASR (secondary)

| Metric | tiny (n={fleurs.get('n', '—')}) | base (n={fleurs_base.get('n', '—')}) |
|--------|--------------------------------|-------------------------------------|
| WER | {fleurs.get('wer', '—')} ({fleurs.get('wer_pct', '—')}%) | {fleurs_base.get('wer', '—')} ({fleurs_base.get('wer_pct', '—')}%) |
| CER | {fleurs.get('cer', '—')} | {fleurs_base.get('cer', '—')} |
| ASR latency mean | {fleurs.get('asr_latency_mean_ms', '—')} ms | {fleurs_base.get('asr_latency_mean_ms', '—')} ms |

> **Caveat:** Multilingual Whisper tiny/base without Hindi fine-tuning often emits Latin/Urdu script while FLEURS refs are Devanagari, inflating WER. Do not claim production Hindi ASR from these numbers. Primary resume signal: English fixture WER + cascade latency.

{chr(10).join('> ' + n for n in wer_notes) if wer_notes else ''}

Examples (EN fixtures):
{chr(10).join(f"- ref=`{e.get('ref','')}` hyp=`{e.get('hyp','')}`" for e in (en_fix.get('examples') or [])[:5]) or '- —'}

---

## Resume bullets (measured — fill only from tables above)

```
• Built end-to-end streaming ASR→MT→TTS pipeline over WebRTC, delivering live translated
  audio with {_hop(hops, 'e2e', 'p50_ms')}ms p50 / {_hop(hops, 'e2e')}ms mean end-to-end latency
  (EN→HI; CPU profile: faster-whisper tiny/int8 · OPUS-MT · edge-tts).
• Implemented VAD-triggered segmentation (Silero-VAD) vs fixed-window flushing, reducing
  end-to-end latency {reduction if reduction is not None else 'X'}% with cleaner transcripts.
• Designed fan-out architecture serving one ASR stream to {len(fan_listeners) or 'N'} concurrent
  listeners with independent per-user MT targets and TTS (parallel_efficiency≈{conc.get('parallel_efficiency_mean', conc.get('parallel_efficiency', 'X'))}).
• Quantized ASR/TTS encoder stubs to ONNX Runtime (fp16/int8), cutting inference latency
  up to {best_reduction if best_reduction is not None else 'X'}% vs fp32 on CPU.
• Built evaluation harness: WER {en_fix.get('wer', 'X')} on English speech fixtures (source ASR)
  and FLEURS Hindi probes (n={fleurs.get('n', 'X')}); per-hop latency across the full pipeline.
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
| {date.today()} | Days 1–14 measured results auto-filled |
"""

    out = root / "eval" / "results.md"
    out.write_text(md, encoding="utf-8")
    return out


if __name__ == "__main__":
    root = Path(__file__).resolve().parents[1]
    path = fill_results(root)
    print(f"Wrote {path}")
