"""Local ultra-fast natural neural TTS via sherpa-onnx (Kokoro v1.1 int8).

Runs 100% locally on CPU with zero network latency and zero API keys.
Supports natural Chinese and English voices; for other languages (e.g. Thai,
Japanese, Korean) the frontend automatically routes to free Edge streaming TTS.
"""
from __future__ import annotations

import array
import asyncio
import io
import logging
import os
import sys
import wave
from pathlib import Path
from typing import Any, List

from aquila.domain import BaseTTS
from aquila.domain.prosody import DEFAULT_PROSODY, Prosody

logger = logging.getLogger("aquila.tts.local")

LOCAL_VOICES: List[dict[str, Any]] = [
    {"id": "zh_female_1", "sid": 45, "name": "清甜女声 · Kokoro 中文（本地极速）", "lang": "zh-CN"},
    {"id": "zh_female_2", "sid": 47, "name": "温柔女声 · Kokoro 中文（本地极速）", "lang": "zh-CN"},
    {"id": "zh_male_1", "sid": 95, "name": "沉稳男声 · Kokoro 中文（本地极速）", "lang": "zh-CN"},
    {"id": "en_female_1", "sid": 3, "name": "Heart · Kokoro 美式女声（本地极速）", "lang": "en-US"},
    {"id": "en_male_1", "sid": 18, "name": "Michael · Kokoro 美式男声（本地极速）", "lang": "en-US"},
]

_SID_BY_ID = {v["id"]: int(v["sid"]) for v in LOCAL_VOICES}


def _default_tts_model_dir() -> Path:
    env_dir = os.environ.get("AQUILA_SHERPA_TTS_DIR", "").strip()
    if env_dir:
        return Path(env_dir)
    models_root = os.environ.get("AQUILA_MODELS_DIR", "").strip()
    if models_root:
        return Path(models_root) / "kokoro-int8-multi-lang-v1_1"
    return Path(__file__).resolve().parents[5] / "data" / "models" / "kokoro-int8-multi-lang-v1_1"


def _float32_to_wav_bytes(samples: Any, sample_rate: int) -> bytes:
    """Encode float32 [-1, 1] mono samples to 16-bit PCM WAV using stdlib only."""
    pcm = array.array(
        "h",
        (int(max(-1.0, min(1.0, float(s))) * 32767.0) for s in samples),
    )
    if sys.byteorder != "little":
        pcm.byteswap()
    buf = io.BytesIO()
    with wave.open(buf, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(int(sample_rate))
        wf.writeframes(pcm.tobytes())
    return buf.getvalue()


class SherpaOnnxTTS(BaseTTS):
    """Local neural TTS backed by sherpa-onnx OfflineTts (Kokoro v1.1 int8)."""

    content_type = "audio/wav"

    def __init__(self, model_dir: str | Path | None = None, num_threads: int | None = None):
        self.model_dir = Path(model_dir) if model_dir else _default_tts_model_dir()
        self.num_threads = max(
            1,
            num_threads if num_threads is not None else min(4, os.cpu_count() or 2),
        )
        self._tts: Any | None = None
        self._load_error = ""
        self._load_lock: asyncio.Lock | None = None

    def _model_file(self) -> Path | None:
        if not self.model_dir.is_dir():
            return None
        for name in ("model.int8.onnx", "model.onnx"):
            cand = self.model_dir / name
            if cand.is_file():
                return cand
        return None

    def available(self) -> bool:
        try:
            import sherpa_onnx  # noqa: F401
        except Exception as exc:  # noqa: BLE001
            self._load_error = f"sherpa-onnx not installed: {exc}"
            return False
        if self._model_file() is None or not (self.model_dir / "voices.bin").is_file():
            self._load_error = f"Kokoro TTS model not found in {self.model_dir}"
            return False
        self._load_error = ""
        return True

    def _load_blocking(self) -> Any:
        if self._tts is not None:
            return self._tts
        import sherpa_onnx

        model_path = self._model_file()
        if model_path is None:
            raise RuntimeError(f"Kokoro model missing in {self.model_dir}")

        d = self.model_dir
        lexicons = [
            str(p) for p in (d / "lexicon-us-en.txt", d / "lexicon-zh.txt") if p.is_file()
        ]
        fsts = [
            str(p) for p in (d / "phone-zh.fst", d / "date-zh.fst", d / "number-zh.fst")
            if p.is_file()
        ]
        data_dir = d / "espeak-ng-data"
        dict_dir = d / "dict"

        kokoro_kwargs: dict[str, Any] = {
            "model": str(model_path),
            "voices": str(d / "voices.bin"),
            "tokens": str(d / "tokens.txt"),
            "data_dir": str(data_dir) if data_dir.is_dir() else "",
            "lexicon": ",".join(lexicons),
        }
        if dict_dir.is_dir():
            kokoro_kwargs["dict_dir"] = str(dict_dir)

        logger.info("Loading local Kokoro TTS from %s (threads=%d)", d, self.num_threads)
        kokoro_cfg = sherpa_onnx.OfflineTtsKokoroModelConfig(**kokoro_kwargs)
        model_cfg = sherpa_onnx.OfflineTtsModelConfig(
            kokoro=kokoro_cfg,
            num_threads=self.num_threads,
            provider="cpu",
        )
        tts_cfg = sherpa_onnx.OfflineTtsConfig(
            model=model_cfg,
            rule_fsts=",".join(fsts),
        )
        self._tts = sherpa_onnx.OfflineTts(tts_cfg)
        return self._tts

    async def _ensure_model(self) -> Any:
        if self._tts is not None:
            return self._tts
        if self._load_lock is None:
            self._load_lock = asyncio.Lock()
        async with self._load_lock:
            if self._tts is not None:
                return self._tts
            return await asyncio.to_thread(self._load_blocking)

    async def preload(self) -> bool:
        if not self.available():
            return False
        try:
            await self._ensure_model()
            return True
        except Exception as exc:  # noqa: BLE001
            self._load_error = str(exc)
            logger.warning("Failed to preload local Kokoro TTS: %s", exc)
            return False

    async def synthesize(
        self,
        text: str,
        voice: str = "default",
        prosody: Prosody | None = None,
    ) -> bytes:
        if not text or not text.strip():
            return b""
        if not self.available():
            return b""
        tts = await self._ensure_model()
        sid = _SID_BY_ID.get(voice, _SID_BY_ID["zh_female_1"])
        num_speakers = getattr(tts, "num_speakers", 1) or 1
        sid = max(0, min(sid, num_speakers - 1))

        active_prosody = prosody or DEFAULT_PROSODY
        speed = max(0.5, min(2.0, 1.0 + (active_prosody.rate_pct / 100.0)))

        def run() -> bytes:
            audio = tts.generate(text, sid=sid, speed=speed)
            if not audio or not len(audio.samples):
                return b""
            return _float32_to_wav_bytes(audio.samples, audio.sample_rate)

        return await asyncio.to_thread(run)

    async def get_voices(self) -> list:
        return [
            {"id": v["id"], "name": v["name"], "lang": v["lang"]}
            for v in LOCAL_VOICES
        ]
