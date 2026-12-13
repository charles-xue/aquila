"""Opus codec adapters (infrastructure layer).

PyAV ships with libopus on most wheels, so :class:`PyAvOpusCodec` is a real,
working adapter with no extra install in the current environment.  Importing
this module never imports ``av`` -- the dependency is loaded lazily and a
missing/broken install degrades to an explicit capability report, never a
process crash on the live audio path.
"""
from __future__ import annotations

import logging
from fractions import Fraction
from typing import Any

from aquila.domain.opus import BaseOpusCodec

logger = logging.getLogger("aquila.opus")

# Opus is specified at 48 kHz internally; input is resampled to/from the
# device's declared rate (typically 16 kHz) at the boundary.
_OPUS_RATE = 48000


class NoopOpusCodec(BaseOpusCodec):
    """Explicitly-unavailable codec used when PyAV is missing."""

    name = "none"

    def available(self) -> bool:
        return False

    def decode(self, packet: bytes, *, sample_rate: int = 16000) -> bytes:
        raise RuntimeError("No Opus engine available; install PyAV (av) or use PCM16")

    def encode(self, pcm16: bytes, *, sample_rate: int = 16000) -> bytes:
        raise RuntimeError("No Opus engine available; install PyAV (av) or use PCM16")

    def capability(self) -> dict[str, Any]:
        return {
            "name": self.name,
            "available": False,
            "reason": "PyAV (av) not installed",
            "fallback": "pcm16",
        }


class PyAvOpusCodec(BaseOpusCodec):
    """Opus encode/decode via PyAV's bundled libopus, lazily imported."""

    name = "pyav"

    def __init__(self) -> None:
        self._av: Any | None = None
        self._np: Any | None = None
        self._load_error = ""

    def _load(self):
        if self._av is not None:
            return self._av, self._np
        try:
            import av
            import numpy as np

            if "opus" not in av.codecs_available:
                raise RuntimeError("PyAV build has no opus encoder")
            self._av, self._np = av, np
            return av, np
        except Exception as exc:  # noqa: BLE001
            self._load_error = str(exc)
            raise RuntimeError(f"Opus engine unavailable: {exc}") from exc

    def available(self) -> bool:
        if self._av is not None:
            return True
        try:
            self._load()
            return True
        except Exception:  # noqa: BLE001
            return False

    @staticmethod
    def _pcm_to_frame(av, np, pcm16: bytes, sample_rate: int):
        usable = len(pcm16) - (len(pcm16) % 2)
        samples = np.frombuffer(pcm16[:usable], dtype=np.int16)
        frame = av.AudioFrame.from_ndarray(samples.reshape(1, -1), format="s16", layout="mono")
        frame.sample_rate = sample_rate
        frame.pts = 0
        return frame

    def encode(self, pcm16: bytes, *, sample_rate: int = 16000) -> bytes:
        av, np = self._load()
        if not pcm16:
            return b""
        ctx = av.CodecContext.create("opus", "w")
        ctx.sample_rate = _OPUS_RATE
        ctx.layout = "mono"
        ctx.format = "s16"
        ctx.time_base = Fraction(1, _OPUS_RATE)
        frame = self._pcm_to_frame(av, np, pcm16, sample_rate)
        # PyAV encodes at the frame's own rate; Opus always runs at 48 kHz.
        frame.sample_rate = _OPUS_RATE
        packets = ctx.encode(frame)
        packets += ctx.encode(None)
        return b"".join(bytes(p) for p in packets)

    def decode(self, packet: bytes, *, sample_rate: int = 16000) -> bytes:
        av, np = self._load()
        if not packet:
            return b""
        ctx = av.CodecContext.create("opus", "r")
        ctx.sample_rate = _OPUS_RATE
        ctx.layout = "mono"
        ctx.format = "s16"
        frames = ctx.decode(av.Packet(packet))
        if sample_rate == _OPUS_RATE:
            return b"".join(f.to_ndarray().tobytes() for f in frames)
        resampler = av.AudioResampler(format="s16", layout="mono", rate=sample_rate)
        out: list[bytes] = []
        for frame in frames:
            out += [f.to_ndarray().tobytes() for f in resampler.resample(frame)]
        out += [f.to_ndarray().tobytes() for f in resampler.resample(None)]
        return b"".join(out)

    def capability(self) -> dict[str, Any]:
        cap = super().capability()
        cap.update({
            "internal_rate": _OPUS_RATE,
            "model": "libopus via PyAV",
        })
        if self._load_error:
            cap["reason"] = self._load_error
        return cap


class OpusManager:
    """Selects an Opus engine and exposes capability + graceful fallback."""

    def __init__(self, engine: str = "auto") -> None:
        self.engine_name = engine
        self.provider: BaseOpusCodec = NoopOpusCodec()
        if engine in ("auto", "pyav"):
            candidate = PyAvOpusCodec()
            if candidate.available():
                self.provider = candidate
            else:
                logger.info("PyAV Opus unavailable; Opus frames will be rejected")

    def capability(self) -> dict[str, Any]:
        cap = self.provider.capability()
        cap["configured"] = self.engine_name
        return cap

    @property
    def available(self) -> bool:
        try:
            return self.provider.available()
        except Exception:  # noqa: BLE001
            return False

    def decode(self, packet: bytes, *, sample_rate: int = 16000) -> bytes:
        return self.provider.decode(packet, sample_rate=sample_rate)

    def encode(self, pcm16: bytes, *, sample_rate: int = 16000) -> bytes:
        return self.provider.encode(pcm16, sample_rate=sample_rate)
