"""Streaming TTS port (domain layer, no heavy dependencies).

The default device-local TTS path sends only a synthesis *instruction* to the
device, which keeps server bandwidth at zero.  A streaming provider instead
yields MP3 chunks as they are produced, so a device (or phone app) can start
playing the first chunk before the whole sentence is synthesised.  This is the
prerequisite for low-latency server-side audio on the headset route.
"""
from __future__ import annotations

from abc import ABC, abstractmethod
from typing import Any, AsyncIterator


class BaseStreamTTS(ABC):
    """Yield audio bytes incrementally for one utterance."""

    @property
    @abstractmethod
    def name(self) -> str:
        ...

    @abstractmethod
    def available(self) -> bool:
        """Whether streaming synthesis can actually run right now."""

    @abstractmethod
    async def stream(
        self, text: str, voice: str = "default", *, language: str = ""
    ) -> AsyncIterator[bytes]:
        """Yield successive audio chunks; an empty iterator means no audio."""

    def capability(self) -> dict[str, Any]:
        return {"name": self.name, "available": self.available()}
