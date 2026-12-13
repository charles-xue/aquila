"""
TTS domain abstraction
"""
from abc import ABC, abstractmethod


class BaseTTS(ABC):
    """TTS provider base class (domain port)"""

    @abstractmethod
    async def synthesize(self, text: str, voice: str = "default") -> bytes:
        """Synthesize speech from text, returns WAV audio bytes."""
        pass

    @abstractmethod
    async def get_voices(self) -> list:
        """List available voices."""
        pass
