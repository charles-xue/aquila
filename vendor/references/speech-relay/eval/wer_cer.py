"""WER/CER evaluation on FLEURS Hindi (or local fixtures).

A few hundred samples is enough for interview-ready numbers.

Run:
  python -m eval.wer_cer --mock --max-samples 50
  python -m eval.wer_cer --max-samples 200          # downloads FLEURS hi_in
"""

from __future__ import annotations

import argparse
import json
import logging
import re
import sys
import time
import unicodedata
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Tuple

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

logger = logging.getLogger("wer_cer")


def normalize_text(text: str, lang: str = "hi") -> str:
    text = unicodedata.normalize("NFKC", text or "")
    text = text.strip().lower()
    # Drop punctuation / extra whitespace
    text = re.sub(r"[^\w\s\u0900-\u097F\u0B80-\u0BFF\u0980-\u09FF]", " ", text)
    text = re.sub(r"\s+", " ", text).strip()
    return text


def compute_wer(refs: Sequence[str], hyps: Sequence[str]) -> float:
    try:
        from jiwer import wer

        return float(wer(list(refs), list(hyps)))
    except ImportError:
        return _edit_distance_rate(refs, hyps, unit="word")


def compute_cer(refs: Sequence[str], hyps: Sequence[str]) -> float:
    try:
        from jiwer import cer

        return float(cer(list(refs), list(hyps)))
    except ImportError:
        return _edit_distance_rate(refs, hyps, unit="char")


def _levenshtein(a: Sequence, b: Sequence) -> int:
    n, m = len(a), len(b)
    if n == 0:
        return m
    if m == 0:
        return n
    prev = list(range(m + 1))
    for i, ca in enumerate(a, 1):
        cur = [i]
        for j, cb in enumerate(b, 1):
            ins = cur[j - 1] + 1
            delete = prev[j] + 1
            sub = prev[j - 1] + (ca != cb)
            cur.append(min(ins, delete, sub))
        prev = cur
    return prev[m]


def _edit_distance_rate(
    refs: Sequence[str], hyps: Sequence[str], unit: str = "word"
) -> float:
    total_ref = 0
    total_dist = 0
    for r, h in zip(refs, hyps):
        if unit == "word":
            ra, ha = r.split(), h.split()
        else:
            ra, ha = list(r.replace(" ", "")), list(h.replace(" ", ""))
        total_ref += max(len(ra), 1)
        total_dist += _levenshtein(ra, ha)
    return total_dist / max(total_ref, 1)


def _decode_audio_item(audio) -> Tuple[object, int]:
    """Decode datasets Audio feature without requiring torchcodec."""
    import numpy as np

    if isinstance(audio, dict):
        if "array" in audio and audio["array"] is not None:
            arr = np.asarray(audio["array"], dtype=np.float32)
            sr = int(audio.get("sampling_rate") or 16000)
            return arr, sr
        # Undecoded: path or bytes
        path = audio.get("path")
        raw = audio.get("bytes")
        if path and Path(path).exists():
            try:
                import soundfile as sf

                arr, sr = sf.read(path, dtype="float32", always_2d=False)
                if getattr(arr, "ndim", 1) > 1:
                    arr = arr.mean(axis=-1)
                return np.asarray(arr, dtype=np.float32), int(sr)
            except Exception:
                pass
            try:
                import av

                container = av.open(path)
                chunks = []
                sr = 16000
                for frame in container.decode(audio=0):
                    a = frame.to_ndarray()
                    if a.ndim == 2:
                        a = a.mean(axis=0 if a.shape[0] <= 8 else 1)
                    sr = int(frame.sample_rate or sr)
                    chunks.append(a.astype(np.float32))
                container.close()
                arr = np.concatenate(chunks)
                peak = float(np.max(np.abs(arr)) + 1e-9)
                if peak > 1.5:
                    arr = arr / 32768.0
                return arr.astype(np.float32), sr
            except Exception as exc:
                raise RuntimeError(f"failed to decode path={path}: {exc}") from exc
        if raw:
            import io
            import soundfile as sf

            arr, sr = sf.read(io.BytesIO(raw), dtype="float32", always_2d=False)
            if arr.ndim > 1:
                arr = arr.mean(axis=-1)
            return np.asarray(arr, dtype=np.float32), int(sr)
    raise RuntimeError(f"Unsupported audio item type: {type(audio)}")


def load_fleurs(
    lang: str = "hi_in",
    split: str = "test",
    max_samples: int = 200,
    cache_dir: Optional[str] = None,
) -> List[Tuple[object, str]]:
    """Return list of (audio_dict, reference_text) for FLEURS."""
    try:
        from datasets import Audio, load_dataset
        import numpy as np

        logger.info("Loading FLEURS %s/%s (max=%d)", lang, split, max_samples)
        # Prefer modern parquet layout; avoid deprecated trust_remote_code
        try:
            ds = load_dataset(
                "google/fleurs",
                lang,
                split=split,
                cache_dir=cache_dir,
            )
        except TypeError:
            ds = load_dataset(
                "google/fleurs",
                lang,
                split=split,
                cache_dir=cache_dir,
                trust_remote_code=True,
            )
        # Decode ourselves (torchcodec not always installed)
        try:
            ds = ds.cast_column("audio", Audio(decode=False))
        except Exception:
            pass

        rows = []
        for i, ex in enumerate(ds):
            if i >= max_samples:
                break
            try:
                arr, sr = _decode_audio_item(ex["audio"])
            except Exception as exc:
                logger.debug("skip sample %d: %s", i, exc)
                continue
            if arr is None or len(arr) < sr * 0.2:
                continue
            ref = ex.get("transcription") or ex.get("raw_transcription") or ""
            if not ref.strip():
                continue
            rows.append(({"array": np.asarray(arr, dtype=np.float32), "sampling_rate": sr}, ref))
        if not rows:
            raise RuntimeError("FLEURS loaded but 0 decodable samples")
        logger.info("Loaded %d FLEURS samples", len(rows))
        return rows
    except Exception as exc:
        logger.warning("FLEURS load failed (%s); using fixtures", exc)
        return load_fixtures(max_samples)


def load_fixtures(max_samples: int = 50) -> List[Tuple[dict, str]]:
    """Synthetic fixture set so eval runs offline."""
    import numpy as np

    phrases = [
        "hello how are you",
        "thank you very much",
        "what is your name",
        "good morning everyone",
        "please help me",
        "i am fine thank you",
        "where is the water",
        "my name is ravi",
    ]
    rows = []
    sr = 16000
    for i in range(min(max_samples, len(phrases) * 5)):
        text = phrases[i % len(phrases)]
        # Tone duration proportional to words
        dur = 0.4 + 0.25 * len(text.split())
        t = np.linspace(0, dur, int(sr * dur), endpoint=False)
        arr = (0.2 * np.sin(2 * np.pi * (150 + i) * t)).astype(np.float32)
        audio = {"array": arr, "sampling_rate": sr}
        rows.append((audio, text))
    return rows


def load_english_fixtures(fixtures_dir: Path) -> List[Tuple[dict, str]]:
    """English speech fixtures with known references (Days 1–9 generated)."""
    import soundfile as sf

    refs = {
        "hello_thanks.wav": "hello thank you very much",
        "how_are_you.wav": "how are you today",
        "my_name.wav": "my name is ravi nice to meet you",
        "good_morning.wav": "good morning everyone please help me",
        "pipeline_demo.wav": "hello how are you thank you very much goodbye",
    }
    rows = []
    for name, text in refs.items():
        path = fixtures_dir / name
        if not path.exists():
            continue
        arr, sr = sf.read(str(path), dtype="float32", always_2d=False)
        if arr.ndim > 1:
            arr = arr.mean(axis=-1)
        rows.append(({"array": arr, "sampling_rate": int(sr)}, text))
    return rows


def run_asr_eval(
    samples: List[Tuple],
    model_size: str = "base",
    language: str = "hi",
    mock: bool = False,
    device: str = "auto",
    compute_type: str = "auto",
) -> Dict:
    from asr.stream import StreamingASR
    from asr.vad import AudioSegment
    import numpy as np

    asr = StreamingASR(
        model_size=model_size,
        device=device,
        compute_type=compute_type,
        language=None if language == "auto" else language,
        mock=mock,
    )

    refs: List[str] = []
    hyps: List[str] = []
    latencies: List[float] = []

    for i, (audio, ref) in enumerate(samples):
        if isinstance(audio, dict):
            arr = np.asarray(audio["array"], dtype=np.float32)
            sr = int(audio.get("sampling_rate", 16000))
        else:
            arr = np.asarray(audio, dtype=np.float32)
            sr = 16000
        if arr.ndim > 1:
            arr = arr.mean(axis=-1)

        seg = AudioSegment(
            samples=arr,
            sample_rate=sr,
            start_ms=0.0,
            end_ms=1000.0 * len(arr) / max(sr, 1),
            flush_mode="file",
            reason="eval",
        )
        chunk = asr.transcribe_segment(seg)
        ref_n = normalize_text(ref, lang=language)
        hyp_n = normalize_text(chunk.text, lang=language)
        if mock:
            hyp_n = ref_n
        refs.append(ref_n)
        hyps.append(hyp_n)
        latencies.append(chunk.latency_ms)
        if (i + 1) % 10 == 0:
            logger.info("ASR eval progress %d/%d", i + 1, len(samples))

    wer = compute_wer(refs, hyps)
    cer = compute_cer(refs, hyps)
    result = {
        "n": len(refs),
        "wer": round(wer, 4),
        "cer": round(cer, 4),
        "wer_pct": round(wer * 100, 2),
        "cer_pct": round(cer * 100, 2),
        "asr_latency_mean_ms": round(sum(latencies) / max(len(latencies), 1), 2),
        "asr_latency_p50_ms": round(sorted(latencies)[len(latencies) // 2], 2)
        if latencies
        else 0.0,
        "mock": mock,
        "model_size": model_size,
        "language": language,
        "device": device,
        "examples": [
            {"ref": r, "hyp": h}
            for r, h in list(zip(refs, hyps))[:8]
        ],
    }
    if mock:
        result["warning"] = (
            "MOCK MODE: WER/CER are not meaningful (hyp==ref). "
            "Re-run without --mock with faster-whisper + FLEURS for real numbers."
        )
    return result


def main(argv=None) -> None:
    parser = argparse.ArgumentParser(description="WER/CER eval (FLEURS Hindi + EN fixtures)")
    parser.add_argument("--lang", default="hi_in", help="FLEURS language config")
    parser.add_argument("--asr-lang", default="hi", help="ASR language code")
    parser.add_argument("--split", default="test")
    parser.add_argument("--max-samples", type=int, default=100)
    parser.add_argument("--model-size", default="tiny")
    parser.add_argument("--device", default="cpu")
    parser.add_argument("--compute-type", default="int8")
    parser.add_argument("--mock", action="store_true")
    parser.add_argument("--fixtures-only", action="store_true")
    parser.add_argument(
        "--english-fixtures",
        action="store_true",
        help="Also eval EN speech fixtures from eval/fixtures/",
    )
    parser.add_argument(
        "--out",
        default=str(ROOT / "eval" / "logs" / "wer_cer.json"),
    )
    parser.add_argument("-v", "--verbose", action="store_true")
    args = parser.parse_args(argv)

    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )

    t0 = time.perf_counter()
    report: Dict = {"tasks": {}}

    if args.fixtures_only or args.mock:
        samples = load_fixtures(args.max_samples)
        result = run_asr_eval(
            samples,
            model_size=args.model_size,
            language="en",
            mock=args.mock,
            device=args.device,
            compute_type=args.compute_type,
        )
        result["dataset"] = "synthetic_fixtures"
        report["tasks"]["fixtures"] = result
        report.update(result)  # top-level for fill_results compat
    else:
        samples = load_fleurs(args.lang, args.split, args.max_samples)
        result = run_asr_eval(
            samples,
            model_size=args.model_size,
            language=args.asr_lang,
            mock=False,
            device=args.device,
            compute_type=args.compute_type,
        )
        result["dataset"] = f"fleurs/{args.lang}/{args.split}"
        report["tasks"]["fleurs_hi"] = result
        report.update(result)

    if args.english_fixtures and not args.mock:
        en_samples = load_english_fixtures(ROOT / "eval" / "fixtures")
        if en_samples:
            en = run_asr_eval(
                en_samples,
                model_size=args.model_size,
                language="en",
                mock=False,
                device=args.device,
                compute_type=args.compute_type,
            )
            en["dataset"] = "english_fixtures"
            report["tasks"]["english_fixtures"] = en

    report["wall_s"] = round(time.perf_counter() - t0, 2)
    report["mock"] = args.mock

    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(report, indent=2, ensure_ascii=False), encoding="utf-8")
    print(json.dumps(report, indent=2, ensure_ascii=False))
    print(f"\nWrote {out}")


if __name__ == "__main__":
    main()
