"""Server-side ASR providers (infrastructure layer).

Design goals:
  * Zero hard dependency: importing this module never imports whisper/numpy.
  * ``faster-whisper`` is loaded lazily on first real use, off the event loop.
  * PCM16 mono bytes are converted to the float32 array the engine expects.
  * Without the dependency, :class:`ASRManager` degrades to a capability
    report and a clear error -- never a crash of the live translation path.
"""
from __future__ import annotations

import asyncio
import logging
import sys
from typing import Any

from aquila.domain.asr import BaseASR, Transcript
from aquila.domain.transcript_cleanup import cleanup_transcript

logger = logging.getLogger("aquila.asr")


def pcm16_to_float32(audio: bytes) -> Any:
    """Convert 16-bit little-endian mono PCM bytes to float32 in [-1, 1].

    Uses only the standard library ``array`` so the demo stays dependency-free.
    ``array('f')`` is accepted by faster-whisper (it converts internally) and
    is trivially convertible to numpy with ``np.frombuffer(out, dtype='f4')``
    if an engine insists on an ndarray.  Returns ``array('f')``.
    """
    import array

    raw = array.array("h")
    try:
        raw.frombytes(audio)
    except ValueError:
        # Odd-length trailing byte: keep only complete 16-bit samples.
        raw.frombytes(audio[: len(audio) - (len(audio) % 2)])
    if sys.byteorder != "little":
        raw.byteswap()
    return array.array("f", (max(-1.0, min(1.0, s / 32768.0)) for s in raw))


class NoopASR(BaseASR):
    """Explicitly-unavailable provider used when no engine is configured."""

    name = "none"

    def available(self) -> bool:
        return False

    async def transcribe(self, audio, *, language="auto", initial_prompt="") -> Transcript:
        raise RuntimeError(
            "No server-side ASR engine configured. Install faster-whisper or "
            "use client-side STT (Web Speech / device 'stt' frame)."
        )

    def capability(self) -> dict[str, Any]:
        return {
            "name": self.name,
            "available": False,
            "reason": "not configured",
            "fallback": "client-side STT",
        }


class FasterWhisperASR(BaseASR):
    """Local Whisper via faster-whisper; loads the model lazily in a thread."""

    name = "faster-whisper"

    def __init__(self, model_size: str = "base", device: str = "cpu"):
        self.model_size = model_size
        self.device = device
        self._model: Any | None = None
        self._load_error = ""

    def available(self) -> bool:
        try:
            import faster_whisper  # noqa: F401
            return True
        except Exception as exc:  # noqa: BLE001
            self._load_error = str(exc)
            return False

    def _load_blocking(self) -> Any:
        if self._model is not None:
            return self._model
        from faster_whisper import WhisperModel

        logger.info("Loading faster-whisper model=%s device=%s", self.model_size, self.device)
        self._model = WhisperModel(self.model_size, device=self.device, compute_type="int8")
        return self._model

    async def _ensure_model(self) -> Any:
        return await asyncio.to_thread(self._load_blocking)

    async def transcribe(
        self,
        audio: bytes,
        *,
        language: str = "auto",
        initial_prompt: str = "",
    ) -> Transcript:
        model = await self._ensure_model()
        samples = await asyncio.to_thread(pcm16_to_float32, audio)
        if len(samples) == 0:
            return Transcript(text="")
        # faster-whisper wants a numpy float32 ndarray. numpy is guaranteed
        # present here (faster-whisper depends on it); convert lazily.
        import numpy as np

        samples = np.frombuffer(samples, dtype=np.float32)

        def run() -> tuple[Any, Any]:
            segments, info = model.transcribe(
                samples,
                language=None if language in ("auto", "", "auto-detect") else language,
                initial_prompt=initial_prompt or None,
                vad_filter=True,
            )
            return list(segments), info

        segments, info = await asyncio.to_thread(run)
        texts = [getattr(s, "text", "") for s in segments]
        return Transcript(
            text="".join(texts).strip(),
            language=getattr(info, "language", "") or "",
            confidence=float(getattr(info, "language_probability", 0.0) or 0.0),
            duration_ms=float(getattr(info, "duration", 0.0) or 0.0) * 1000,
            segments=[
                {
                    "start": round(float(getattr(s, "start", 0)) * 1000, 1),
                    "end": round(float(getattr(s, "end", 0)) * 1000, 1),
                    "text": getattr(s, "text", "").strip(),
                }
                for s in segments
            ],
        )

    def capability(self) -> dict[str, Any]:
        cap = super().capability()
        cap.update({
            "model": self.model_size,
            "device": self.device,
            "model_loaded": self._model is not None,
            "note": "首次转录会下载模型；未安装依赖时回退客户端 STT。",
        })
        if self._load_error:
            cap["reason"] = self._load_error
        return cap


class ASRManager:
    """Selects an engine and exposes capability + graceful transcription."""

    def __init__(self, engine: str = "none", model_size: str = "base"):
        self.engine_name = engine
        self.provider: BaseASR = NoopASR()
        if engine == "faster-whisper":
            self.provider = FasterWhisperASR(model_size=model_size)
        elif engine and engine != "none":
            logger.warning("Unknown ASR engine %r; using none", engine)

    def capability(self) -> dict[str, Any]:
        cap = self.provider.capability()
        cap["configured"] = self.engine_name
        return cap

    async def transcribe(
        self,
        audio: bytes,
        *,
        language: str = "auto",
        initial_prompt: str = "",
    ) -> Transcript:
        if not self.provider.available():
            raise RuntimeError(
                f"ASR engine {self.engine_name!r} is not available: "
                f"{self.provider.capability().get('reason', 'dependency missing')}"
            )
        result = await self.provider.transcribe(
            audio, language=language, initial_prompt=initial_prompt
        )
        # Collapse looping hallucinations (e.g. "你好你好你好你好") on every
        # ASR output. Pure post-processing; the original text is preserved in
        # metadata so callers can still audit the raw engine output.
        if result.text:
            cleaned = cleanup_transcript(result.text)
            if cleaned.changed:
                result.segments.append({
                    "type": "loop_cleanup",
                    "original": result.text,
                    "removed_units": cleaned.removed_units,
                })
                result.text = cleaned.text
        return result
