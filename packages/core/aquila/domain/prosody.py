"""TTS prosody controls — rate, volume, pitch (domain value object).

Competitors (Timekettle, iFlytek, Edge read-aloud) all let the user change
speech rate. edge-tts supports ``rate`` / ``volume`` / ``pitch`` overrides, but
Aquila used to always synthesize at the engine defaults. This module is a pure,
dependency-free value object: it parses untrusted request values into safe,
clamped strings in the exact format edge-tts expects, and is fully unit-testable
without audio or network.

Format expected by edge_tts.Communicate:
  rate   -> "+10%" / "-25%" / "+0%"   (percent, -100..100)
  volume -> "+0%" .. "+100%"          (percent, -100..100)
  pitch  -> "+5Hz" / "-30Hz"          (hertz, -400..400)
"""
from __future__ import annotations

from dataclasses import dataclass


@dataclass(frozen=True)
class Prosody:
    """Speech prosody overrides. All values are clamped to engine-safe ranges."""

    rate_pct: int = 0      # speech speed, -100 (slowest) .. +100 (fastest)
    volume_pct: int = 0    # loudness, -100 .. +100
    pitch_hz: int = 0      # pitch shift, -400 .. +400

    # Hard limits accepted by the Edge engine; clamp rather than reject so a
    # slightly out-of-range UI slider never breaks synthesis.
    RATE_RANGE = (-100, 100)
    VOLUME_RANGE = (-100, 100)
    PITCH_RANGE = (-400, 400)

    @classmethod
    def from_request(cls, data: dict | None) -> "Prosody":
        """Build from an untrusted request dict, ignoring/clamping bad values."""
        if not isinstance(data, dict):
            return cls()
        return cls(
            rate_pct=cls._clamp(_as_int(data.get("rate")), *cls.RATE_RANGE),
            volume_pct=cls._clamp(_as_int(data.get("volume")), *cls.VOLUME_RANGE),
            pitch_hz=cls._clamp(_as_int(data.get("pitch")), *cls.PITCH_RANGE),
        )

    @staticmethod
    def _clamp(value: int, low: int, high: int) -> int:
        return max(low, min(high, value))

    @property
    def is_default(self) -> bool:
        return self.rate_pct == 0 and self.volume_pct == 0 and self.pitch_hz == 0

    def to_edge_kwargs(self) -> dict:
        """Return kwargs accepted by ``edge_tts.Communicate``."""
        return {
            "rate": f"{self.rate_pct:+d}%",
            "volume": f"{self.volume_pct:+d}%",
            "pitch": f"{self.pitch_hz:+d}Hz",
        }


def _as_int(value) -> int:
    """Coerce a request value to int; non-numeric / bool -> 0."""
    if isinstance(value, bool) or value is None:
        return 0
    try:
        return int(value)
    except (TypeError, ValueError):
        try:
            return int(float(value))
        except (TypeError, ValueError):
            return 0


DEFAULT_PROSODY = Prosody()

__all__ = ["Prosody", "DEFAULT_PROSODY"]
