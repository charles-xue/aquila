"""Days 1–3 CLI: streaming ASR + VAD on mic or file, latency CSV.

Examples:
  python -m asr.cli --config configs/cpu.yaml --file eval/fixtures/pipeline_demo.wav
  python -m asr.cli --config configs/cpu.yaml --file eval/fixtures/pipeline_demo.wav --mode fixed
  python -m asr.cli --config configs/cpu.yaml --mic --duration 15
  python -m asr.cli --compare   # VAD vs fixed on fixtures, write comparison CSV
"""

from __future__ import annotations

import argparse
import csv
import logging
import sys
import time
from pathlib import Path
from typing import List, Optional

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from asr.stream import StreamingASR, TranscriptChunk, mic_frames
from asr.vad import Segmenter
from pipeline.relay import LatencyLogger, load_config

logger = logging.getLogger("asr.cli")


def _load_audio(path: Path, target_sr: int = 16000) -> np.ndarray:
    import soundfile as sf

    audio, sr = sf.read(str(path), dtype="float32", always_2d=False)
    if audio.ndim > 1:
        audio = audio.mean(axis=-1)
    if sr != target_sr:
        duration = len(audio) / sr
        n = int(duration * target_sr)
        x_old = np.linspace(0, 1, num=len(audio), endpoint=False)
        x_new = np.linspace(0, 1, num=n, endpoint=False)
        audio = np.interp(x_new, x_old, audio).astype(np.float32)
    return audio.astype(np.float32)


def build_segmenter(cfg: dict, mode: str) -> Segmenter:
    audio = cfg.get("audio", {})
    vad = cfg.get("vad", {})
    return Segmenter(
        sample_rate=int(audio.get("sample_rate", 16000)),
        chunk_ms=int(audio.get("chunk_ms", 32)),
        fixed_window_ms=int(audio.get("fixed_window_ms", 1000)),
        mode=mode,
        threshold=float(vad.get("threshold", 0.5)),
        min_speech_ms=int(vad.get("min_speech_ms", 250)),
        min_silence_ms=int(vad.get("min_silence_ms", 300)),
        speech_pad_ms=int(vad.get("speech_pad_ms", 100)),
        max_speech_ms=int(vad.get("max_speech_ms", 15000)),
    )


def build_asr(cfg: dict, mock: bool = False) -> StreamingASR:
    asr_cfg = cfg.get("asr", {})
    return StreamingASR(
        model_size=asr_cfg.get("model_size", "tiny"),
        device=asr_cfg.get("device", "auto"),
        compute_type=asr_cfg.get("compute_type", "auto"),
        language=asr_cfg.get("language", "en"),
        beam_size=int(asr_cfg.get("beam_size", 1)),
        mock=mock,
    )


def run_file(
    asr: StreamingASR,
    segmenter: Segmenter,
    audio: np.ndarray,
    latency_logger: Optional[LatencyLogger] = None,
) -> List[TranscriptChunk]:
    segmenter.reset()
    chunk = segmenter.chunk_samples
    results: List[TranscriptChunk] = []
    for i in range(0, len(audio), chunk):
        frame = audio[i : i + chunk]
        if len(frame) < chunk:
            frame = np.pad(frame, (0, chunk - len(frame)))
        for seg in segmenter.push(frame):
            tr = asr.transcribe_segment(seg)
            if tr.text.strip():
                results.append(tr)
                logger.info(
                    "[%s/%s] %.0fms | %r",
                    tr.flush_mode,
                    tr.flush_reason,
                    tr.latency_ms,
                    tr.text,
                )
                if latency_logger:
                    row = tr.to_latency_row()
                    row["listener_id"] = "asr-cli"
                    latency_logger.log_sync(row)
    final_seg = segmenter.flush()
    if final_seg is not None:
        tr = asr.transcribe_segment(final_seg)
        if tr.text.strip():
            results.append(tr)
            logger.info(
                "[%s/%s] %.0fms | %r",
                tr.flush_mode,
                tr.flush_reason,
                tr.latency_ms,
                tr.text,
            )
            if latency_logger:
                row = tr.to_latency_row()
                row["listener_id"] = "asr-cli"
                latency_logger.log_sync(row)
    return results


def run_mic(
    asr: StreamingASR,
    segmenter: Segmenter,
    duration_s: float,
    latency_logger: Optional[LatencyLogger] = None,
) -> List[TranscriptChunk]:
    results: List[TranscriptChunk] = []
    t_end = time.time() + duration_s
    logger.info("Listening for %.0fs (Ctrl+C to stop early)…", duration_s)
    try:
        for frame in mic_frames(
            sample_rate=segmenter.sample_rate,
            chunk_ms=int(1000 * segmenter.chunk_samples / segmenter.sample_rate),
        ):
            for seg in segmenter.push(frame):
                tr = asr.transcribe_segment(seg)
                if tr.text.strip():
                    results.append(tr)
                    print(f"  >> {tr.text}  ({tr.latency_ms:.0f}ms ASR)")
                    if latency_logger:
                        row = tr.to_latency_row()
                        row["listener_id"] = "asr-mic"
                        latency_logger.log_sync(row)
            if time.time() >= t_end:
                break
    except KeyboardInterrupt:
        logger.info("Interrupted")
    final_seg = segmenter.flush()
    if final_seg is not None:
        tr = asr.transcribe_segment(final_seg)
        if tr.text.strip():
            results.append(tr)
            print(f"  >> {tr.text}  ({tr.latency_ms:.0f}ms ASR)")
    return results


def compare_modes(cfg: dict, files: List[Path], mock: bool = False) -> dict:
    """A/B VAD vs fixed-window on the same files."""
    asr = build_asr(cfg, mock=mock)
    lat = LatencyLogger(cfg.get("eval", {}).get("latency_csv", "eval/logs/latency.csv"))
    summary = {"modes": {}, "files": [str(f) for f in files]}

    for mode in ("vad", "fixed"):
        all_lat: List[float] = []
        all_text: List[str] = []
        n_seg = 0
        for path in files:
            audio = _load_audio(path, int(cfg.get("audio", {}).get("sample_rate", 16000)))
            seg = build_segmenter(cfg, mode)
            results = run_file(asr, seg, audio, lat)
            n_seg += len(results)
            all_lat.extend(r.latency_ms for r in results)
            all_text.append(" ".join(r.text for r in results))
        mean_lat = sum(all_lat) / max(len(all_lat), 1)
        summary["modes"][mode] = {
            "segments": n_seg,
            "asr_latency_mean_ms": round(mean_lat, 2),
            "asr_latency_p50_ms": round(sorted(all_lat)[len(all_lat) // 2], 2) if all_lat else 0,
            "transcripts": all_text,
        }
        logger.info("mode=%s segments=%d mean_asr=%.1fms", mode, n_seg, mean_lat)

    out = ROOT / "eval" / "logs" / "asr_vad_compare.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    import json

    out.write_text(json.dumps(summary, indent=2, ensure_ascii=False), encoding="utf-8")
    # CSV for interview tables
    csv_path = ROOT / "eval" / "logs" / "asr_vad_compare.csv"
    with csv_path.open("w", newline="", encoding="utf-8") as fh:
        w = csv.writer(fh)
        w.writerow(["mode", "segments", "asr_latency_mean_ms", "asr_latency_p50_ms"])
        for mode, s in summary["modes"].items():
            w.writerow([mode, s["segments"], s["asr_latency_mean_ms"], s["asr_latency_p50_ms"]])
    print(json.dumps(summary, indent=2, ensure_ascii=False))
    print(f"Wrote {out}")
    return summary


def main(argv=None) -> None:
    parser = argparse.ArgumentParser(description="Days 1–3: ASR + VAD streaming")
    parser.add_argument("--config", default=str(ROOT / "configs" / "cpu.yaml"))
    parser.add_argument("--file", default=None)
    parser.add_argument("--mic", action="store_true")
    parser.add_argument("--duration", type=float, default=15.0)
    parser.add_argument("--mode", choices=["vad", "fixed"], default=None)
    parser.add_argument("--compare", action="store_true", help="VAD vs fixed on fixtures")
    parser.add_argument("--mock", action="store_true")
    parser.add_argument("-v", "--verbose", action="store_true")
    args = parser.parse_args(argv)

    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )
    cfg = load_config(args.config)
    mode = args.mode or cfg.get("vad", {}).get("mode", "vad")

    if args.compare:
        fixtures = sorted((ROOT / "eval" / "fixtures").glob("*.wav"))
        fixtures = [f for f in fixtures if f.name not in ("demo_tone.wav", "smoke.wav")]
        if not fixtures:
            fixtures = list((ROOT / "eval" / "fixtures").glob("*.wav"))
        if not fixtures:
            raise SystemExit("No fixtures. Run: python scripts/make_speech_fixture.py")
        compare_modes(cfg, fixtures, mock=args.mock)
        return

    asr = build_asr(cfg, mock=args.mock)
    segmenter = build_segmenter(cfg, mode)
    lat = LatencyLogger(cfg.get("eval", {}).get("latency_csv", "eval/logs/latency.csv"))

    if args.mic:
        results = run_mic(asr, segmenter, args.duration, lat)
    else:
        path = Path(args.file) if args.file else ROOT / "eval" / "fixtures" / "pipeline_demo.wav"
        if not path.exists():
            raise SystemExit(f"Missing {path}. Run: python scripts/make_speech_fixture.py")
        audio = _load_audio(path)
        results = run_file(asr, segmenter, audio, lat)

    print(f"\n=== {len(results)} segments (mode={mode}) ===")
    for r in results:
        print(f"  [{r.latency_ms:6.0f}ms] {r.text}")
    if results:
        mean = sum(r.latency_ms for r in results) / len(results)
        print(f"ASR mean latency: {mean:.1f} ms")


if __name__ == "__main__":
    main()
