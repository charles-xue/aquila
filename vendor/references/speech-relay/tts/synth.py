"""Coqui TTS (VITS / XTTS) synthesis baseline.

Produces waveform audio from translated text. Supports a mock synthesizer
that generates a simple tone envelope so the pipeline runs without model
downloads.
"""

from __future__ import annotations

import logging
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Optional, Union

import numpy as np

logger = logging.getLogger(__name__)


@dataclass
class SynthResult:
    text: str
    samples: np.ndarray  # float32 mono
    sample_rate: int
    latency_ms: float
    backend: str
    language: Optional[str] = None
    created_at: float = field(default_factory=time.perf_counter)

    @property
    def duration_ms(self) -> float:
        return 1000.0 * len(self.samples) / max(self.sample_rate, 1)

    def to_latency_row(self) -> dict:
        return {
            "hop": "tts",
            "latency_ms": round(self.latency_ms, 2),
            "audio_duration_ms": round(self.duration_ms, 2),
            "backend": self.backend,
            "text_len": len(self.text),
            "language": self.language or "",
        }

    def to_int16(self) -> np.ndarray:
        clipped = np.clip(self.samples, -1.0, 1.0)
        return (clipped * 32767.0).astype(np.int16)

    def save(self, path: Union[str, Path]) -> Path:
        import soundfile as sf

        path = Path(path)
        path.parent.mkdir(parents=True, exist_ok=True)
        sf.write(str(path), self.samples, self.sample_rate)
        return path


class MockTTS:
    """Tone-envelope synthesizer for offline pipeline tests."""

    def __init__(self, sample_rate: int = 22050) -> None:
        self.sample_rate = sample_rate

    def synthesize(self, text: str, language: Optional[str] = None) -> SynthResult:
        t0 = time.perf_counter()
        # ~80 ms per character, min 300 ms, max 5 s
        duration_s = min(5.0, max(0.3, 0.08 * max(len(text), 1)))
        n = int(self.sample_rate * duration_s)
        t = np.linspace(0, duration_s, n, endpoint=False)
        # Soft multi-tone "speech-like" buzz
        f0 = 140.0 + (hash(text) % 40)
        wave = (
            0.35 * np.sin(2 * np.pi * f0 * t)
            + 0.15 * np.sin(2 * np.pi * f0 * 2 * t)
            + 0.08 * np.sin(2 * np.pi * f0 * 3 * t)
        )
        # Syllable-ish amplitude modulation
        am = 0.5 + 0.5 * np.sin(2 * np.pi * 4.5 * t)
        env = np.hanning(n) if n > 1 else np.ones(1)
        samples = (wave * am * env).astype(np.float32)
        latency_ms = (time.perf_counter() - t0) * 1000
        return SynthResult(
            text=text,
            samples=samples,
            sample_rate=self.sample_rate,
            latency_ms=latency_ms,
            backend="mock",
            language=language,
        )


class CoquiTTS:
    """Coqui TTS wrapper (VITS / XTTS multilingual)."""

    def __init__(
        self,
        model_name: str = "tts_models/multilingual/multi-dataset/xtts_v2",
        device: str = "auto",
        speaker: Optional[str] = None,
        language: str = "hi",
        sample_rate: int = 22050,
        mock: bool = False,
    ) -> None:
        self.model_name = model_name
        self.speaker = speaker
        self.language = language
        self.sample_rate = sample_rate
        self.mock = mock or model_name in ("mock", "none", "")
        self._tts = None

        if self.mock:
            self._backend = MockTTS(sample_rate=sample_rate)
            logger.info("CoquiTTS running in mock mode")
            return

        self.device = self._resolve_device(device)
        self._load()

    @staticmethod
    def _resolve_device(device: str) -> str:
        if device != "auto":
            return device
        try:
            import torch

            return "cuda" if torch.cuda.is_available() else "cpu"
        except ImportError:
            return "cpu"

    def _load(self) -> None:
        try:
            from TTS.api import TTS

            logger.info("Loading Coqui TTS model=%s device=%s", self.model_name, self.device)
            t0 = time.perf_counter()
            # GPU if available
            use_gpu = self.device == "cuda"
            self._tts = TTS(model_name=self.model_name, progress_bar=False, gpu=use_gpu)
            # Infer sample rate from synthesizer if present
            try:
                sr = getattr(self._tts.synthesizer, "output_sample_rate", None)
                if sr:
                    self.sample_rate = int(sr)
            except Exception:
                pass
            logger.info("Coqui TTS loaded in %.1f ms (sr=%d)", (time.perf_counter() - t0) * 1000, self.sample_rate)
            self._backend = None
        except Exception as exc:
            logger.warning("Failed to load Coqui TTS (%s); using mock", exc)
            self.mock = True
            self._backend = MockTTS(sample_rate=self.sample_rate)

    def synthesize(
        self,
        text: str,
        language: Optional[str] = None,
        speaker: Optional[str] = None,
    ) -> SynthResult:
        text = (text or "").strip()
        lang = language or self.language
        spk = speaker if speaker is not None else self.speaker

        if not text:
            return SynthResult(
                text="",
                samples=np.zeros(0, dtype=np.float32),
                sample_rate=self.sample_rate,
                latency_ms=0.0,
                backend="empty",
                language=lang,
            )

        t0 = time.perf_counter()

        if self.mock or self._backend is not None:
            result = self._backend.synthesize(text, language=lang)
            result.latency_ms = (time.perf_counter() - t0) * 1000
            return result

        assert self._tts is not None
        kwargs = {"text": text}
        # Multilingual models need language; multi-speaker need speaker
        model_name_l = self.model_name.lower()
        if "xtts" in model_name_l or "multi" in model_name_l:
            kwargs["language"] = lang
        if spk:
            kwargs["speaker"] = spk
        elif "xtts" in model_name_l:
            # XTTS requires a speaker — pick first available if none set
            try:
                speakers = self._tts.speakers
                if speakers:
                    kwargs["speaker"] = speakers[0]
            except Exception:
                pass

        try:
            wav = self._tts.tts(**kwargs)
        except TypeError:
            # Older API / model without language/speaker kwargs
            wav = self._tts.tts(text=text)

        samples = np.asarray(wav, dtype=np.float32)
        if samples.ndim > 1:
            samples = samples.mean(axis=-1)
        # Normalize lightly
        peak = np.max(np.abs(samples)) + 1e-9
        if peak > 1.0:
            samples = samples / peak

        latency_ms = (time.perf_counter() - t0) * 1000
        return SynthResult(
            text=text,
            samples=samples,
            sample_rate=self.sample_rate,
            latency_ms=latency_ms,
            backend="coqui",
            language=lang,
        )


def create_tts(
    backend: str = "coqui",
    model_name: str = "tts_models/multilingual/multi-dataset/xtts_v2",
    **kwargs,
):
    """Factory for TTS backends: coqui | edge | matcha | mock."""
    backend = (backend or "coqui").lower()
    mock = bool(
        kwargs.pop("mock", False)
        or backend == "mock"
        or model_name in ("mock", "none", "")
    )
    if backend == "mock" or mock:
        kwargs.pop("model_name", None)
        return CoquiTTS(model_name="mock", mock=True, **kwargs)
    if backend in ("edge", "edge-tts"):
        from tts.edge_tts_backend import EdgeTTS

        return EdgeTTS(mock=False, **kwargs)
    if backend == "matcha":
        from tts.matcha import MatchaTTS

        return MatchaTTS(model_name=model_name, mock=False, **kwargs)
    return CoquiTTS(model_name=model_name, mock=False, **kwargs)
