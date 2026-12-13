"""Generate English speech WAV fixtures for ASR/VAD/pipeline benches.

Uses edge-tts (neural) when available, else espeak-ng, else a voiced carrier.

Usage:
  python scripts/make_speech_fixture.py
  python scripts/make_speech_fixture.py --text "hello how are you" --out eval/fixtures/hello.wav
"""

from __future__ import annotations

import argparse
import asyncio
import logging
import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

logger = logging.getLogger("make_fixture")

DEFAULT_PHRASES = [
    ("hello_thanks.wav", "Hello. Thank you very much."),
    ("how_are_you.wav", "How are you today?"),
    ("my_name.wav", "My name is Ravi. Nice to meet you."),
    ("good_morning.wav", "Good morning everyone. Please help me."),
    ("pipeline_demo.wav", "Hello. How are you? Thank you very much. Goodbye."),
]


async def _edge_tts_to_wav(text: str, out_wav: Path, voice: str = "en-US-JennyNeural") -> bool:
    try:
        import edge_tts
        import soundfile as sf

        from tts.edge_tts_backend import decode_audio_file

        communicate = edge_tts.Communicate(text, voice)
        mp3_path = out_wav.with_suffix(".mp3")
        await communicate.save(str(mp3_path))
        data, sr = decode_audio_file(mp3_path, target_sr=16000)
        peak = np.max(np.abs(data)) + 1e-9
        data = (0.9 * data / peak).astype(np.float32)
        sf.write(str(out_wav), data, sr)
        mp3_path.unlink(missing_ok=True)
        return True
    except Exception as exc:
        logger.warning("edge-tts failed: %s", exc)
        return False


def _espeak_to_wav(text: str, out_wav: Path) -> bool:
    try:
        with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as tmp:
            tmp_path = Path(tmp.name)
        r = subprocess.run(
            ["espeak-ng", "-v", "en-us", "-s", "140", "-w", str(tmp_path), text],
            capture_output=True,
        )
        if r.returncode != 0:
            r = subprocess.run(
                ["espeak", "-v", "en-us", "-s", "140", "-w", str(tmp_path), text],
                capture_output=True,
            )
        if r.returncode != 0:
            return False
        import soundfile as sf

        data, sr = sf.read(str(tmp_path), dtype="float32", always_2d=False)
        tmp_path.unlink(missing_ok=True)
        if data.ndim > 1:
            data = data.mean(axis=-1)
        if sr != 16000:
            duration = len(data) / sr
            n = int(duration * 16000)
            x_old = np.linspace(0, 1, num=len(data), endpoint=False)
            x_new = np.linspace(0, 1, num=n, endpoint=False)
            data = np.interp(x_new, x_old, data).astype(np.float32)
        sf.write(str(out_wav), data.astype(np.float32), 16000)
        return True
    except Exception as exc:
        logger.warning("espeak failed: %s", exc)
        return False


def _formant_speech_like(text: str, out_wav: Path, sample_rate: int = 16000) -> None:
    """Last-resort voiced carrier with pauses at punctuation (VAD-friendly)."""
    import soundfile as sf

    words = text.replace("?", ".").replace("!", ".").split()
    chunks = []
    rng = np.random.default_rng(abs(hash(text)) % (2**31))
    for w in words:
        dur = max(0.18, min(0.55, 0.08 * len(w)))
        n = int(sample_rate * dur)
        t = np.arange(n) / sample_rate
        f0 = 110 + (hash(w) % 40)
        wave = (
            0.4 * np.sin(2 * np.pi * f0 * t)
            + 0.2 * np.sin(2 * np.pi * f0 * 2 * t)
            + 0.1 * np.sin(2 * np.pi * f0 * 3 * t)
        )
        # Amplitude modulation ~ syllables
        am = 0.55 + 0.45 * np.sin(2 * np.pi * (3.5 + len(w) % 3) * t)
        env = np.hanning(n)
        noise = 0.03 * rng.standard_normal(n)
        chunks.append((wave * am * env + noise).astype(np.float32))
        # inter-word silence
        gap = 0.35 if w.endswith(".") else 0.08
        chunks.append(np.zeros(int(sample_rate * gap), dtype=np.float32))
    audio = np.concatenate(chunks) if chunks else np.zeros(sample_rate, dtype=np.float32)
    peak = np.max(np.abs(audio)) + 1e-9
    audio = (0.85 * audio / peak).astype(np.float32)
    out_wav.parent.mkdir(parents=True, exist_ok=True)
    sf.write(str(out_wav), audio, sample_rate)
    logger.info("Wrote formant fixture %s (%.1fs)", out_wav, len(audio) / sample_rate)


async def synthesize(text: str, out_wav: Path) -> str:
    out_wav.parent.mkdir(parents=True, exist_ok=True)
    if await _edge_tts_to_wav(text, out_wav):
        return "edge-tts"
    if _espeak_to_wav(text, out_wav):
        return "espeak"
    _formant_speech_like(text, out_wav)
    return "formant"


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--text", default=None)
    parser.add_argument("--out", default=None)
    parser.add_argument("--all", action="store_true", help="Generate default phrase set")
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")

    async def run():
        if args.text and args.out:
            backend = await synthesize(args.text, Path(args.out))
            print(f"{args.out} via {backend}")
            return
        out_dir = ROOT / "eval" / "fixtures"
        for name, text in DEFAULT_PHRASES:
            path = out_dir / name
            backend = await synthesize(text, path)
            print(f"{path.name}: {backend} — {text!r}")

    asyncio.run(run())


if __name__ == "__main__":
    main()
