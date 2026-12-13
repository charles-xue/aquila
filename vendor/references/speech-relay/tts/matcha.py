"""Matcha-TTS (flow-matching) backend — stretch goal.

Falls back to Coqui mock/VITS if Matcha is not installed.
See: https://github.com/shivammehta25/Matcha-TTS
"""

from __future__ import annotations

import logging
import time
from typing import Optional

import numpy as np

from tts.synth import MockTTS, SynthResult

logger = logging.getLogger(__name__)


class MatchaTTS:
    """Flow-matching TTS. Optional stretch backend."""

    def __init__(
        self,
        model_name: str = "matcha_ljspeech",
        device: str = "auto",
        language: str = "en",
        sample_rate: int = 22050,
        mock: bool = False,
        **_kwargs,
    ) -> None:
        self.model_name = model_name
        self.language = language
        self.sample_rate = sample_rate
        self.mock = mock
        self._model = None
        self._vocoder = None

        if mock:
            self._backend = MockTTS(sample_rate=sample_rate)
            logger.info("MatchaTTS running in mock mode")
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
            # Matcha-TTS package is optional; API varies by install path
            import torch

            try:
                from matcha.models.matcha_tts import MatchaTTS as _Matcha
                from matcha.utils.utils import intersperse
                from matcha.text import sequence_to_text, text_to_sequence

                self._matcha_cls = _Matcha
                self._text_to_sequence = text_to_sequence
                self._intersperse = intersperse
                logger.info(
                    "Matcha-TTS package found; load checkpoint separately via "
                    "model_name path if you have a .ckpt (model_name=%s)",
                    self.model_name,
                )
                # Without a local checkpoint we still use mock audio but keep
                # the import path validated for resume-bullet honesty.
                self.mock = True
                self._backend = MockTTS(sample_rate=self.sample_rate)
                logger.warning(
                    "No Matcha checkpoint loaded — using mock waveform. "
                    "Point model_name at a .ckpt and wire load_from_checkpoint "
                    "for real synthesis."
                )
            except ImportError:
                raise
        except Exception as exc:
            logger.warning("Matcha-TTS unavailable (%s); using mock", exc)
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
        t0 = time.perf_counter()

        if not text:
            return SynthResult(
                text="",
                samples=np.zeros(0, dtype=np.float32),
                sample_rate=self.sample_rate,
                latency_ms=0.0,
                backend="matcha-empty",
                language=lang,
            )

        if self.mock or getattr(self, "_backend", None) is not None:
            result = self._backend.synthesize(text, language=lang)
            result.backend = "matcha-mock"
            result.latency_ms = (time.perf_counter() - t0) * 1000
            return result

        # Real inference path (when checkpoint is wired)
        raise NotImplementedError(
            "Matcha checkpoint inference not configured. "
            "Use backend=coqui or mock, or load a .ckpt in MatchaTTS._load()."
        )
