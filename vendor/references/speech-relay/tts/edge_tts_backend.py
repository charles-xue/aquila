"""Edge TTS (Microsoft neural voices) — practical Hindi/Tamil on CPU.

No heavy Coqui weights required. Needs network for synthesis.
"""

from __future__ import annotations

import asyncio
import logging
import tempfile
import time
from pathlib import Path
from typing import Optional

import numpy as np

from tts.synth import MockTTS, SynthResult

logger = logging.getLogger(__name__)

# Map short language codes → Edge neural voices
VOICE_MAP = {
    "hi": "hi-IN-SwaraNeural",
    "en": "en-US-JennyNeural",
    "es": "es-ES-ElviraNeural",
    "fr": "fr-FR-DeniseNeural",
    "de": "de-DE-KatjaNeural",
    "ta": "ta-IN-PallaviNeural",
    "bn": "bn-IN-TanishaaNeural",
    "te": "te-IN-ShrutiNeural",
    "mr": "mr-IN-AarohiNeural",
    "gu": "gu-IN-DhwaniNeural",
    "kn": "kn-IN-SapnaNeural",
    "ml": "ml-IN-SobhanaNeural",
}


class EdgeTTS:
    """Async edge-tts wrapped for the sync SynthResult interface."""

    def __init__(
        self,
        language: str = "hi",
        sample_rate: int = 24000,
        voice: Optional[str] = None,
        mock: bool = False,
        **_kwargs,
    ) -> None:
        self.language = language
        self.sample_rate = sample_rate
        self.voice = voice or VOICE_MAP.get(language, VOICE_MAP["hi"])
        self.mock = mock
        if mock:
            self._fallback = MockTTS(sample_rate=sample_rate)
            logger.info("EdgeTTS running in mock mode")
            return
        try:
            import edge_tts  # noqa: F401

            self._available = True
            logger.info("EdgeTTS ready voice=%s", self.voice)
        except ImportError:
            logger.warning("edge-tts not installed; using mock tones")
            self.mock = True
            self._available = False
            self._fallback = MockTTS(sample_rate=sample_rate)

    def synthesize(
        self,
        text: str,
        language: Optional[str] = None,
        speaker: Optional[str] = None,
    ) -> SynthResult:
        text = (text or "").strip()
        lang = language or self.language
        voice = speaker or VOICE_MAP.get(lang, self.voice)
        t0 = time.perf_counter()

        if not text:
            return SynthResult(
                text="",
                samples=np.zeros(0, dtype=np.float32),
                sample_rate=self.sample_rate,
                latency_ms=0.0,
                backend="edge-empty",
                language=lang,
            )

        if self.mock:
            r = self._fallback.synthesize(text, language=lang)
            r.backend = "edge-mock"
            r.latency_ms = (time.perf_counter() - t0) * 1000
            return r

        try:
            samples, sr = asyncio.run(self._async_synth(text, voice))
        except RuntimeError:
            # Nested event loop (e.g. already inside asyncio)
            samples, sr = self._sync_synth_via_thread(text, voice)
        except Exception as exc:
            logger.warning("EdgeTTS failed (%s); mock fallback", exc)
            r = MockTTS(sample_rate=self.sample_rate).synthesize(text, language=lang)
            r.backend = "edge-fallback-mock"
            r.latency_ms = (time.perf_counter() - t0) * 1000
            return r

        latency_ms = (time.perf_counter() - t0) * 1000
        return SynthResult(
            text=text,
            samples=samples,
            sample_rate=sr,
            latency_ms=latency_ms,
            backend="edge",
            language=lang,
        )

    def _sync_synth_via_thread(self, text: str, voice: str):
        import concurrent.futures

        with concurrent.futures.ThreadPoolExecutor(max_workers=1) as pool:
            fut = pool.submit(lambda: asyncio.run(self._async_synth(text, voice)))
            return fut.result(timeout=60)

    async def _async_synth(self, text: str, voice: str):
        import edge_tts
        import soundfile as sf

        communicate = edge_tts.Communicate(text, voice)
        with tempfile.NamedTemporaryFile(suffix=".mp3", delete=False) as tmp:
            mp3_path = Path(tmp.name)
        try:
            await communicate.save(str(mp3_path))
            data, sr = self._read_audio(mp3_path)
            return data, sr
        finally:
            mp3_path.unlink(missing_ok=True)

    def _read_audio(self, path: Path):
        data, sr = decode_audio_file(path, target_sr=self.sample_rate or 24000)
        peak = float(np.max(np.abs(data)) + 1e-9)
        if peak > 1.0:
            data = data / peak
        self.sample_rate = int(sr)
        return data.astype(np.float32), int(sr)


def decode_audio_file(path: Path, target_sr: int = 16000):
    """Decode wav/mp3 via soundfile or PyAV (no system ffmpeg required)."""
    path = Path(path)
    try:
        import soundfile as sf

        data, sr = sf.read(str(path), dtype="float32", always_2d=False)
        if data.ndim > 1:
            data = data.mean(axis=-1)
    except Exception:
        import av

        container = av.open(str(path))
        chunks = []
        sr = None
        for frame in container.decode(audio=0):
            arr = frame.to_ndarray()
            if arr.ndim == 2:
                # (channels, samples) or (samples, channels)
                if arr.shape[0] <= 8:
                    arr = arr.mean(axis=0)
                else:
                    arr = arr.mean(axis=1)
            sr = frame.sample_rate
            chunks.append(arr.astype(np.float32))
        container.close()
        if not chunks:
            raise RuntimeError(f"No audio decoded from {path}")
        data = np.concatenate(chunks)
        # av may return int16 range
        if data.dtype != np.float32:
            data = data.astype(np.float32)
        peak = float(np.max(np.abs(data)) + 1e-9)
        if peak > 1.5:
            data = data / 32768.0
        sr = int(sr or target_sr)

    if sr != target_sr and len(data) > 0:
        duration = len(data) / float(sr)
        n_out = max(int(duration * target_sr), 1)
        x_old = np.linspace(0, 1, num=len(data), endpoint=False)
        x_new = np.linspace(0, 1, num=n_out, endpoint=False)
        data = np.interp(x_new, x_old, data).astype(np.float32)
        sr = target_sr
    return data.astype(np.float32), int(sr)
