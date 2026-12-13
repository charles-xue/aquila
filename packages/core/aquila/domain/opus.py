"""Opus codec port (domain layer, no heavy dependencies).

The voice channel normally carries raw PCM16 frames.  Opus is an optional
wire format that cuts bandwidth on weak links; a device negotiates it in the
``hello`` handshake.  This port keeps the domain independent of PyAV/opuslib:
a provider either reports :meth:`available` and converts packets to PCM16, or
says why it cannot -- callers degrade to the explicit PCM16 path instead of
crashing.
"""
from __future__ import annotations

from abc import ABC, abstractmethod
from typing import Any


class BaseOpusCodec(ABC):
    """Convert encoded Opus packets to/from PCM16 mono frames."""

    @property
    @abstractmethod
    def name(self) -> str:
        ...

    @abstractmethod
    def available(self) -> bool:
        """Whether an Opus engine can be used right now."""

    @abstractmethod
    def decode(self, packet: bytes, *, sample_rate: int = 16000) -> bytes:
        """Decode one Opus packet into PCM16 mono bytes at ``sample_rate``."""

    @abstractmethod
    def encode(self, pcm16: bytes, *, sample_rate: int = 16000) -> bytes:
        """Encode PCM16 mono bytes into one Opus packet."""

    def capability(self) -> dict[str, Any]:
        return {"name": self.name, "available": self.available()}
