"""Days 4–6 CLI: full ASR → MT → TTS async pipeline with hop latency.

Examples:
  python -m pipeline.cli --config configs/cpu.yaml --file eval/fixtures/pipeline_demo.wav
  python -m pipeline.cli --config configs/cpu.yaml --file eval/fixtures/hello_thanks.wav --save-audio
  python -m pipeline.cli --config configs/cpu.yaml --mic --duration 20
  python -m pipeline.cli --config configs/cpu.yaml --bench
"""

from __future__ import annotations

import argparse
import asyncio
import json
import logging
import sys
import time
from pathlib import Path
from typing import List

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from pipeline.relay import (
    PipelineEvent,
    build_pipeline_from_config,
    load_config,
)

logger = logging.getLogger("pipeline.cli")


async def run_file(pipe, path: Path, save_audio: bool) -> List[PipelineEvent]:
    events = await pipe.process_file(path)
    if save_audio:
        out_dir = ROOT / "eval" / "logs" / "pipeline_audio"
        out_dir.mkdir(parents=True, exist_ok=True)
        for i, ev in enumerate(events):
            if ev.synthesis.samples.size:
                p = out_dir / f"{path.stem}_{i}_{ev.target_lang}.wav"
                ev.synthesis.save(p)
                logger.info("Saved %s", p)
    return events


async def run_mic(pipe, duration_s: float) -> List[PipelineEvent]:
    from asr.stream import mic_frames

    events: List[PipelineEvent] = []
    t_end = time.time() + duration_s
    logger.info("Mic pipeline live for %.0fs…", duration_s)

    def on_ev(ev: PipelineEvent):
        events.append(ev)
        print(
            f"  ASR {ev.asr_latency_ms:.0f}ms | MT {ev.mt_latency_ms:.0f}ms | "
            f"TTS {ev.tts_latency_ms:.0f}ms | E2E {ev.e2e_latency_ms:.0f}ms"
        )
        print(f"    {ev.transcript.text!r}")
        print(f" →  {ev.translation.translated_text!r}")

    pipe.on_event(on_ev)
    try:
        for frame in mic_frames(
            sample_rate=pipe.segmenter.sample_rate,
            chunk_ms=int(1000 * pipe.segmenter.chunk_samples / pipe.segmenter.sample_rate),
        ):
            await pipe.push_audio(frame)
            if time.time() >= t_end:
                break
    except KeyboardInterrupt:
        logger.info("Interrupted")
    final = await pipe.flush()
    if final is not None and final not in events:
        events.append(final)
    return events


async def run_bench(cfg: dict, mock: bool) -> dict:
    """Run pipeline on all speech fixtures; aggregate hop latency."""
    fixtures = sorted((ROOT / "eval" / "fixtures").glob("*.wav"))
    fixtures = [
        f
        for f in fixtures
        if f.name not in ("demo_tone.wav", "smoke.wav")
    ]
    if not fixtures:
        fixtures = list((ROOT / "eval" / "fixtures").glob("*.wav"))

    pipe = build_pipeline_from_config(cfg, mock=mock, listener_id="pipeline-bench")
    hops = {"asr": [], "mt": [], "tts": [], "e2e": []}
    examples = []

    for path in fixtures:
        logger.info("Processing %s", path.name)
        events = await pipe.process_file(path)
        for ev in events:
            hops["asr"].append(ev.asr_latency_ms)
            hops["mt"].append(ev.mt_latency_ms)
            hops["tts"].append(ev.tts_latency_ms)
            hops["e2e"].append(ev.e2e_latency_ms)
            examples.append(
                {
                    "file": path.name,
                    "src": ev.transcript.text,
                    "tgt": ev.translation.translated_text,
                    "asr_ms": round(ev.asr_latency_ms, 1),
                    "mt_ms": round(ev.mt_latency_ms, 1),
                    "tts_ms": round(ev.tts_latency_ms, 1),
                    "e2e_ms": round(ev.e2e_latency_ms, 1),
                }
            )

    def stats(vals):
        if not vals:
            return {"n": 0}
        s = sorted(vals)
        return {
            "n": len(vals),
            "mean_ms": round(sum(vals) / len(vals), 2),
            "p50_ms": round(s[len(s) // 2], 2),
            "p95_ms": round(s[max(int(0.95 * len(s)) - 1, 0)], 2),
            "min_ms": round(min(vals), 2),
            "max_ms": round(max(vals), 2),
        }

    report = {
        "mock": mock,
        "n_files": len(fixtures),
        "files": [f.name for f in fixtures],
        "hops": {k: stats(v) for k, v in hops.items()},
        "examples": examples[:20],
        "config": {
            "asr": cfg.get("asr", {}),
            "mt_model": cfg.get("mt", {}).get("model_name"),
            "tts_backend": cfg.get("tts", {}).get("backend"),
        },
    }
    out = ROOT / "eval" / "logs" / "pipeline_bench.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(report, indent=2, ensure_ascii=False), encoding="utf-8")
    print(json.dumps(report, indent=2, ensure_ascii=False))
    print(f"\nWrote {out}")
    return report


def print_events(events: List[PipelineEvent]) -> None:
    print(f"\n=== {len(events)} pipeline events ===")
    for ev in events:
        print(
            f"  ASR={ev.asr_latency_ms:7.1f}  MT={ev.mt_latency_ms:7.1f}  "
            f"TTS={ev.tts_latency_ms:7.1f}  E2E={ev.e2e_latency_ms:7.1f} ms"
        )
        print(f"    EN: {ev.transcript.text}")
        print(f"    HI: {ev.translation.translated_text}")
    if events:
        print(
            f"\nMeans — ASR {sum(e.asr_latency_ms for e in events)/len(events):.0f}ms | "
            f"MT {sum(e.mt_latency_ms for e in events)/len(events):.0f}ms | "
            f"TTS {sum(e.tts_latency_ms for e in events)/len(events):.0f}ms | "
            f"E2E {sum(e.e2e_latency_ms for e in events)/len(events):.0f}ms"
        )


def main(argv=None) -> None:
    parser = argparse.ArgumentParser(description="Days 4–6: ASR→MT→TTS pipeline")
    parser.add_argument("--config", default=str(ROOT / "configs" / "cpu.yaml"))
    parser.add_argument("--file", default=None)
    parser.add_argument("--mic", action="store_true")
    parser.add_argument("--duration", type=float, default=20.0)
    parser.add_argument("--bench", action="store_true")
    parser.add_argument("--save-audio", action="store_true")
    parser.add_argument("--mock", action="store_true")
    parser.add_argument("-v", "--verbose", action="store_true")
    args = parser.parse_args(argv)

    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )
    cfg = load_config(args.config)

    if args.bench:
        asyncio.run(run_bench(cfg, mock=args.mock))
        return

    pipe = build_pipeline_from_config(cfg, mock=args.mock, listener_id="pipeline-cli")

    if args.mic:
        events = asyncio.run(run_mic(pipe, args.duration))
    else:
        path = (
            Path(args.file)
            if args.file
            else ROOT / "eval" / "fixtures" / "pipeline_demo.wav"
        )
        if not path.exists():
            raise SystemExit(
                f"Missing {path}. Run: python scripts/make_speech_fixture.py"
            )
        events = asyncio.run(run_file(pipe, path, args.save_audio))

    print_events(events)


if __name__ == "__main__":
    main()
