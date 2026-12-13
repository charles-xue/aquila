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
import os
import sys
from pathlib import Path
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

    def __init__(
        self,
        model_size: str = "base",
        device: str = "cpu",
        beam_size: int | None = None,
        cpu_threads: int | None = None,
    ):
        self.model_size = model_size
        self.device = device
        self.beam_size = max(
            1,
            beam_size if beam_size is not None else int(os.environ.get("AQUILA_ASR_BEAM_SIZE", "1")),
        )
        default_threads = int(os.environ.get("AQUILA_ASR_CPU_THREADS", "0")) or min(
            8, os.cpu_count() or 4
        )
        self.cpu_threads = max(1, cpu_threads if cpu_threads is not None else default_threads)
        self._model: Any | None = None
        self._load_error = ""
        self._load_lock: asyncio.Lock | None = None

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

        logger.info(
            "Loading faster-whisper model=%s device=%s threads=%d beam=%d",
            self.model_size, self.device, self.cpu_threads, self.beam_size,
        )
        kwargs: dict[str, Any] = {"device": self.device, "compute_type": "int8"}
        if self.device == "cpu":
            kwargs["cpu_threads"] = self.cpu_threads
        self._model = WhisperModel(self.model_size, **kwargs)
        return self._model

    async def _ensure_model(self) -> Any:
        if self._model is not None:
            return self._model
        if self._load_lock is None:
            self._load_lock = asyncio.Lock()
        async with self._load_lock:
            if self._model is not None:
                return self._model
            return await asyncio.to_thread(self._load_blocking)

    async def preload(self) -> bool:
        """Preload the Whisper model in a worker thread to avoid first-call lag."""
        if not self.available():
            return False
        try:
            await self._ensure_model()
            return True
        except Exception as exc:  # noqa: BLE001
            self._load_error = str(exc)
            logger.warning("Failed to preload faster-whisper model: %s", exc)
            return False

    @staticmethod
    def _normalize_language(language: str) -> str | None:
        raw = (language or "").strip().lower()
        if raw in ("auto", "", "auto-detect", "autodetect"):
            return None
        return raw.split("-")[0]

    async def transcribe(
        self,
        audio: bytes,
        *,
        language: str = "auto",
        initial_prompt: str = "",
    ) -> Transcript:
        usable = len(audio) - (len(audio) % 2)
        if usable <= 0:
            return Transcript(text="")
        model = await self._ensure_model()
        # Vectorised PCM16 -> float32 conversion (numpy is guaranteed present
        # when faster-whisper is installed; avoids a slow pure-Python loop).
        import numpy as np

        samples = np.frombuffer(audio[:usable], dtype="<i2").astype(np.float32) * (1.0 / 32768.0)
        lang_code = self._normalize_language(language)

        def run() -> tuple[Any, Any]:
            segments, info = model.transcribe(
                samples,
                language=lang_code,
                initial_prompt=initial_prompt or None,
                beam_size=self.beam_size,
                best_of=1 if self.beam_size == 1 else 5,
                condition_on_previous_text=False,
                vad_filter=True,
                vad_parameters={"min_silence_duration_ms": 300},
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
            "beam_size": self.beam_size,
            "model_loaded": self._model is not None,
            "note": "服务启动后后台预加载模型；未安装依赖时回退客户端 STT。",
        })
        if self._load_error:
            cap["reason"] = self._load_error
        return cap


def _default_models_dir() -> Path:
    """Resolve `<workspace>/data/models` without importing apps/server."""
    env_dir = os.environ.get("AQUILA_MODELS_DIR", "").strip()
    if env_dir:
        return Path(env_dir)
    # packages/core/aquila/infrastructure/asr.py -> parents[4] is repo root
    return Path(__file__).resolve().parents[4] / "data" / "models"


class _SherpaStreamSession:
    """Stateful frame-by-frame streaming session backed by sherpa-onnx."""

    def __init__(self, recognizer: Any):
        self._rec = recognizer
        self._stream = recognizer.create_stream()

    def accept_pcm16(self, audio: bytes, sample_rate: int = 16000) -> tuple[str, bool]:
        usable = len(audio) - (len(audio) % 2)
        if usable <= 0:
            return "", False
        import numpy as np

        samples = np.frombuffer(audio[:usable], dtype="<i2").astype(np.float32) * (1.0 / 32768.0)
        self._stream.accept_waveform(sample_rate, samples)
        while self._rec.is_ready(self._stream):
            self._rec.decode_stream(self._stream)
        text = self._rec.get_result(self._stream).strip()
        is_ep = bool(self._rec.is_endpoint(self._stream))
        if is_ep:
            self._rec.reset(self._stream)
        return text, is_ep

    def commit(self) -> str:
        # Flush trailing frames with 0.3s of silence so final word is decoded.
        import numpy as np

        tail = np.zeros(int(16000 * 0.3), dtype=np.float32)
        self._stream.accept_waveform(16000, tail)
        while self._rec.is_ready(self._stream):
            self._rec.decode_stream(self._stream)
        text = self._rec.get_result(self._stream).strip()
        self._rec.reset(self._stream)
        return text

    def reset(self) -> None:
        self._rec.reset(self._stream)


class SherpaOnnxStreamingASR(BaseASR):
    """True frame-by-frame streaming ASR via sherpa-onnx (Zipformer zh-en).

    Processes 128ms PCM16 chunks in ~5ms on CPU with built-in endpoint
    detection — no sliding-window Whisper recomputation.
    """

    name = "sherpa-onnx"
    DEFAULT_MODEL_NAME = "sherpa-onnx-streaming-zipformer-bilingual-zh-en-2023-02-20"

    def __init__(self, model_dir: str | Path | None = None, num_threads: int | None = None):
        env_dir = os.environ.get("AQUILA_SHERPA_ASR_DIR", "").strip()
        if model_dir:
            self.model_dir = Path(model_dir)
        elif env_dir:
            self.model_dir = Path(env_dir)
        else:
            self.model_dir = _default_models_dir() / self.DEFAULT_MODEL_NAME
        self.num_threads = max(
            1,
            num_threads if num_threads is not None else min(4, os.cpu_count() or 2),
        )
        self._recognizer: Any | None = None
        self._load_error = ""
        self._load_lock: asyncio.Lock | None = None

    def _find_files(self) -> tuple[Path, Path, Path, Path] | None:
        d = self.model_dir
        if not d.is_dir():
            return None
        tokens = d / "tokens.txt"
        if not tokens.is_file():
            return None

        def pick(prefix: str) -> Path | None:
            int8 = sorted(d.glob(f"{prefix}*.int8.onnx"))
            if int8:
                return int8[0]
            fp32 = sorted(d.glob(f"{prefix}*.onnx"))
            return fp32[0] if fp32 else None

        enc, dec, joiner = pick("encoder"), pick("decoder"), pick("joiner")
        if enc and dec and joiner:
            return enc, dec, joiner, tokens
        return None

    def available(self) -> bool:
        try:
            import sherpa_onnx  # noqa: F401
        except Exception as exc:  # noqa: BLE001
            self._load_error = f"sherpa-onnx not installed: {exc}"
            return False
        if self._find_files() is None:
            self._load_error = f"model files not found in {self.model_dir}"
            return False
        self._load_error = ""
        return True

    def _load_blocking(self) -> Any:
        if self._recognizer is not None:
            return self._recognizer
        import sherpa_onnx

        files = self._find_files()
        if files is None:
            raise RuntimeError(f"sherpa-onnx ASR model missing in {self.model_dir}")
        enc, dec, joiner, tokens = files
        logger.info("Loading sherpa-onnx streaming ASR from %s", self.model_dir)
        self._recognizer = sherpa_onnx.OnlineRecognizer.from_transducer(
            tokens=str(tokens),
            encoder=str(enc),
            decoder=str(dec),
            joiner=str(joiner),
            num_threads=self.num_threads,
            sample_rate=16000,
            feature_dim=80,
            decoding_method="greedy_search",
            enable_endpoint_detection=True,
            rule1_min_trailing_silence=2.0,
            rule2_min_trailing_silence=0.75,
            rule3_min_utterance_length=15.0,
        )
        return self._recognizer

    async def _ensure_model(self) -> Any:
        if self._recognizer is not None:
            return self._recognizer
        if self._load_lock is None:
            self._load_lock = asyncio.Lock()
        async with self._load_lock:
            if self._recognizer is not None:
                return self._recognizer
            return await asyncio.to_thread(self._load_blocking)

    async def preload(self) -> bool:
        if not self.available():
            return False
        try:
            rec = await self._ensure_model()
            # Run one tiny dummy frame so ONNX runtime JIT warms up at startup
            # rather than on the user's first spoken word.
            def warmup() -> None:
                sess = _SherpaStreamSession(rec)
                sess.accept_pcm16(b"\x00" * 4096)
                sess.reset()
            await asyncio.to_thread(warmup)
            return True
        except Exception as exc:  # noqa: BLE001
            self._load_error = str(exc)
            logger.warning("Failed to preload sherpa-onnx ASR: %s", exc)
            return False

    async def create_stream(self) -> _SherpaStreamSession:
        rec = await self._ensure_model()
        return _SherpaStreamSession(rec)

    async def transcribe(
        self,
        audio: bytes,
        *,
        language: str = "auto",
        initial_prompt: str = "",
    ) -> Transcript:
        usable = len(audio) - (len(audio) % 2)
        if usable <= 0:
            return Transcript(text="")
        rec = await self._ensure_model()

        def run() -> str:
            sess = _SherpaStreamSession(rec)
            sess.accept_pcm16(audio[:usable])
            return sess.commit()

        text = await asyncio.to_thread(run)
        return Transcript(
            text=text,
            language="zh" if language in ("auto", "") else language,
            confidence=0.95 if text else 0.0,
            duration_ms=(usable / 2 / 16000) * 1000,
        )

    def capability(self) -> dict[str, Any]:
        cap = super().capability()
        cap.update({
            "model": self.model_dir.name,
            "device": "cpu",
            "streaming": True,
            "supported_languages": ["auto", "zh", "en"],
            "model_loaded": self._recognizer is not None,
            "note": "本地帧级流式识别（<50ms，中英双语免网）",
        })
        if self._load_error:
            cap["reason"] = self._load_error
        return cap


class ASRManager:
    """Selects an engine and exposes capability + graceful transcription."""

    def __init__(self, engine: str = "none", model_size: str = "base"):
        self.engine_name = engine
        self.provider: BaseASR = NoopASR()
        if engine == "auto":
            sherpa = SherpaOnnxStreamingASR()
            if sherpa.available():
                self.provider = sherpa
            else:
                fw = FasterWhisperASR(model_size=model_size)
                self.provider = fw if fw.available() else sherpa
        elif engine == "sherpa-onnx":
            self.provider = SherpaOnnxStreamingASR()
        elif engine == "faster-whisper":
            self.provider = FasterWhisperASR(model_size=model_size)
        elif engine and engine != "none":
            logger.warning("Unknown ASR engine %r; using none", engine)

    def capability(self) -> dict[str, Any]:
        cap = self.provider.capability()
        cap["configured"] = self.engine_name
        return cap

    async def preload(self) -> bool:
        """Warm up the underlying ASR provider if it supports preloading."""
        preloader = getattr(self.provider, "preload", None)
        if callable(preloader):
            return bool(await preloader())
        return False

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
