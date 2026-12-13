"""Speech-to-text port (domain layer, no upper-layer or heavy deps).

The demo currently relies on client-side STT (browser Web Speech / the device
pushing an ``stt`` frame).  This port lets a *server-side* engine be plugged in
without forcing every consumer to depend on whisper or a network API.  A
provider either is ``available`` and returns a :class:`Transcript`, or reports
why it is not -- so callers degrade gracefully instead of failing hard.
"""
from __future__ import annotations

from abc import ABC, abstractmethod
from dataclasses import dataclass, field
from typing import Any


@dataclass
class Transcript:
    text: str
    language: str = ""
    confidence: float = 0.0
    duration_ms: float = 0.0
    segments: list[dict[str, Any]] = field(default_factory=list)

    def to_dict(self) -> dict[str, Any]:
        return {
            "text": self.text,
            "language": self.language,
            "confidence": round(self.confidence, 4),
            "duration_ms": round(self.duration_ms, 1),
            "segments": self.segments,
        }


class BaseASR(ABC):
    """A server-side speech recognizer."""

    @property
    @abstractmethod
    def name(self) -> str:
        ...

    @abstractmethod
    def available(self) -> bool:
        """Whether the engine can actually transcribe right now."""
        ...

    @abstractmethod
    async def transcribe(
        self,
        audio: bytes,
        *,
        language: str = "auto",
        initial_prompt: str = "",
    ) -> Transcript:
        """Transcribe PCM/WAV audio bytes into a transcript.

        Implementations should raise a clear error if not available; the
        manager below turns that into a graceful capability response.
        """
        ...

    def capability(self) -> dict[str, Any]:
        return {"name": self.name, "available": self.available()}
