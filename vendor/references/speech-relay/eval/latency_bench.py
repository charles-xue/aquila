"""Per-hop latency benchmark: fixed-window vs VAD flush, full pipeline.

Writes CSV rows consumed by results.md generation.

Run:
  python -m eval.latency_bench --mock
  python -m eval.latency_bench --mock --modes vad,fixed --repeats 20
"""

from __future__ import annotations

import argparse
import asyncio
import csv
import logging
import statistics
import sys
import time
from pathlib import Path
from typing import Dict, List

import numpy as np

ROOT = Path(__file__).resolve().parents[1]  # noqa: E402 — path setup below
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from asr.stream import StreamingASR
from asr.vad import Segmenter
from pipeline.relay import LatencyLogger, SpeechRelayPipeline, load_config
from translate.indictrans2 import IndicTrans2
from tts.synth import create_tts

logger = logging.getLogger("latency_bench")


def make_speech_like(
    sample_rate: int = 16000,
    duration_s: float = 3.0,
    n_bursts: int = 2,
) -> np.ndarray:
    """Synthetic audio with speech-energy bursts separated by silence."""
    n = int(sample_rate * duration_s)
    audio = np.zeros(n, dtype=np.float32)
    burst_len = int(0.7 * sample_rate)
    gap = n // n_bursts
    rng = np.random.default_rng(42)
    for i in range(n_bursts):
        start = i * gap + int(0.15 * sample_rate)
        end = min(start + burst_len, n)
        t = np.arange(end - start) / sample_rate
        f0 = 120 + 30 * i
        tone = 0.25 * np.sin(2 * np.pi * f0 * t)
        tone *= np.hanning(len(tone)).astype(np.float32)
        tone += 0.02 * rng.standard_normal(len(tone)).astype(np.float32)
        audio[start:end] = tone
    return audio


def build_engines(cfg: dict, mock: bool):
    """Load heavy models once; reuse across modes/repeats."""
    asr_cfg = cfg.get("asr", {})
    mt_cfg = cfg.get("mt", {})
    tts_cfg = cfg.get("tts", {})
    asr = StreamingASR(
        model_size=asr_cfg.get("model_size", "tiny"),
        device=asr_cfg.get("device", "auto"),
        compute_type=asr_cfg.get("compute_type", "auto"),
        language=asr_cfg.get("language", "en"),
        beam_size=int(asr_cfg.get("beam_size", 1)),
        mock=mock,
    )
    mt = IndicTrans2(
        model_name="mock" if mock else mt_cfg.get(
            "model_name", "Helsinki-NLP/opus-mt-en-hi"
        ),
        device=mt_cfg.get("device", "auto"),
        src_lang=mt_cfg.get("src_lang", "eng_Latn"),
        tgt_lang=mt_cfg.get("tgt_lang", "hin_Deva"),
        max_length=int(mt_cfg.get("max_length", 128)),
        mock=mock or mt_cfg.get("model_name") == "mock",
    )
    tts = create_tts(
        backend="mock" if mock else tts_cfg.get("backend", "edge"),
        model_name="mock" if mock else tts_cfg.get("model_name", "edge"),
        language=tts_cfg.get("language", "hi"),
        sample_rate=int(tts_cfg.get("sample_rate", 22050)),
        device=tts_cfg.get("device", "cpu"),
        mock=mock,
    )
    return asr, mt, tts


def build_pipeline(
    cfg: dict,
    mode: str,
    mock: bool,
    listener_id: str,
    engines=None,
) -> SpeechRelayPipeline:
    audio = cfg.get("audio", {})
    vad_cfg = cfg.get("vad", {})
    mt_cfg = cfg.get("mt", {})
    tts_cfg = cfg.get("tts", {})
    eval_cfg = cfg.get("eval", {})

    sample_rate = int(audio.get("sample_rate", 16000))
    segmenter = Segmenter(
        sample_rate=sample_rate,
        chunk_ms=int(audio.get("chunk_ms", 32)),
        fixed_window_ms=int(audio.get("fixed_window_ms", 1000)),
        mode=mode,
        threshold=float(vad_cfg.get("threshold", 0.5)),
        min_speech_ms=int(vad_cfg.get("min_speech_ms", 250)),
        min_silence_ms=int(vad_cfg.get("min_silence_ms", 300)),
        speech_pad_ms=int(vad_cfg.get("speech_pad_ms", 100)),
        max_speech_ms=int(vad_cfg.get("max_speech_ms", 15000)),
    )
    if engines is None:
        asr, mt, tts = build_engines(cfg, mock)
    else:
        asr, mt, tts = engines
    lat = LatencyLogger(eval_cfg.get("latency_csv", "eval/logs/latency.csv"))
    return SpeechRelayPipeline(
        asr=asr,
        mt=mt,
        tts=tts,
        segmenter=segmenter,
        src_lang=mt_cfg.get("src_lang", "eng_Latn"),
        tgt_lang=mt_cfg.get("tgt_lang", "hin_Deva"),
        tts_lang=tts_cfg.get("language", "hi"),
        latency_logger=lat,
        listener_id=listener_id,
    )


async def run_once(pipe: SpeechRelayPipeline, audio: np.ndarray) -> List[dict]:
    pipe.segmenter.reset()
    chunk = pipe.segmenter.chunk_samples
    events = []
    for i in range(0, len(audio), chunk):
        frame = audio[i : i + chunk]
        if len(frame) < chunk:
            frame = np.pad(frame, (0, chunk - len(frame)))
        events.extend(await pipe.push_audio(frame))
    final = await pipe.flush()
    if final:
        events.append(final)
    rows = []
    for ev in events:
        rows.extend(ev.to_latency_rows())
    return rows


def _load_bench_audio(cfg: dict) -> "np.ndarray":
    """Prefer real speech fixtures; fall back to synthetic bursts."""
    sample_rate = int(cfg.get("audio", {}).get("sample_rate", 16000))
    fixtures_dir = Path(__file__).resolve().parents[1] / "eval" / "fixtures"
    candidates = [
        fixtures_dir / "pipeline_demo.wav",
        fixtures_dir / "hello_thanks.wav",
        fixtures_dir / "how_are_you.wav",
    ]
    for path in candidates:
        if path.exists():
            import soundfile as sf

            audio, sr = sf.read(str(path), dtype="float32", always_2d=False)
            if audio.ndim > 1:
                audio = audio.mean(axis=-1)
            if sr != sample_rate:
                duration = len(audio) / sr
                n = int(duration * sample_rate)
                x_old = np.linspace(0, 1, num=len(audio), endpoint=False)
                x_new = np.linspace(0, 1, num=n, endpoint=False)
                audio = np.interp(x_new, x_old, audio).astype(np.float32)
            logger.info("Bench audio: %s (%.1fs)", path.name, len(audio) / sample_rate)
            return audio.astype(np.float32)
    logger.info("Bench audio: synthetic speech-like bursts")
    return make_speech_like(sample_rate=sample_rate, duration_s=3.0, n_bursts=2)


async def bench(cfg: dict, modes: List[str], repeats: int, mock: bool) -> Dict:
    audio = _load_bench_audio(cfg)
    engines = build_engines(cfg, mock)

    summary: Dict = {"modes": {}, "mock": mock, "repeats": repeats}
    all_rows: List[dict] = []

    for mode in modes:
        hop_stats: Dict[str, List[float]] = {"asr": [], "mt": [], "tts": [], "e2e": []}
        n_events = 0
        for r in range(repeats):
            pipe = build_pipeline(
                cfg,
                mode=mode,
                mock=mock,
                listener_id=f"bench-{mode}-{r}",
                engines=engines,
            )
            rows = await run_once(pipe, audio)
            all_rows.extend(rows)
            # one e2e row per event
            e2e_rows = [x for x in rows if x["hop"] == "e2e"]
            n_events += len(e2e_rows)
            for row in rows:
                hop = row["hop"]
                if hop in hop_stats:
                    hop_stats[hop].append(float(row["latency_ms"]))

        mode_summary = {}
        for hop, vals in hop_stats.items():
            if not vals:
                mode_summary[hop] = {"n": 0}
                continue
            mode_summary[hop] = {
                "n": len(vals),
                "mean_ms": round(statistics.mean(vals), 2),
                "p50_ms": round(statistics.median(vals), 2),
                "p95_ms": round(
                    sorted(vals)[max(int(0.95 * len(vals)) - 1, 0)], 2
                ),
                "min_ms": round(min(vals), 2),
                "max_ms": round(max(vals), 2),
            }
        mode_summary["events_total"] = n_events
        summary["modes"][mode] = mode_summary
        logger.info("mode=%s summary=%s", mode, mode_summary)

    # Compare VAD vs fixed if both present
    if "vad" in summary["modes"] and "fixed" in summary["modes"]:
        v = summary["modes"]["vad"].get("e2e", {}).get("mean_ms")
        f = summary["modes"]["fixed"].get("e2e", {}).get("mean_ms")
        if v and f and f > 0:
            summary["vad_vs_fixed_e2e_reduction_pct"] = round(100.0 * (1.0 - v / f), 2)

    out_csv = Path(cfg.get("eval", {}).get("latency_csv", "eval/logs/latency.csv"))
    out_csv.parent.mkdir(parents=True, exist_ok=True)
    # Also write a dedicated bench dump
    bench_csv = out_csv.parent / "latency_bench_summary.csv"
    with bench_csv.open("w", newline="", encoding="utf-8") as fh:
        w = csv.writer(fh)
        w.writerow(["mode", "hop", "n", "mean_ms", "p50_ms", "p95_ms", "min_ms", "max_ms"])
        for mode, ms in summary["modes"].items():
            for hop in ("asr", "mt", "tts", "e2e"):
                s = ms.get(hop, {})
                if not s or s.get("n", 0) == 0:
                    continue
                w.writerow(
                    [
                        mode,
                        hop,
                        s["n"],
                        s["mean_ms"],
                        s["p50_ms"],
                        s["p95_ms"],
                        s["min_ms"],
                        s["max_ms"],
                    ]
                )
    summary["bench_csv"] = str(bench_csv)
    return summary


def main(argv=None) -> None:
    parser = argparse.ArgumentParser(description="speech-relay latency benchmark")
    parser.add_argument("--config", default=str(ROOT / "configs" / "default.yaml"))
    parser.add_argument("--modes", default="vad,fixed")
    parser.add_argument("--repeats", type=int, default=10)
    parser.add_argument("--mock", action="store_true")
    parser.add_argument("-v", "--verbose", action="store_true")
    args = parser.parse_args(argv)

    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )
    cfg = load_config(args.config)
    modes = [m.strip() for m in args.modes.split(",") if m.strip()]
    t0 = time.perf_counter()
    summary = asyncio.run(bench(cfg, modes, args.repeats, mock=args.mock))
    summary["wall_s"] = round(time.perf_counter() - t0, 2)

    import json

    print(json.dumps(summary, indent=2))
    out = ROOT / "eval" / "logs" / "latency_bench.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(summary, indent=2), encoding="utf-8")
    print(f"\nWrote {out}")


if __name__ == "__main__":
    main()
