"""
TTS domain abstraction (port).

Concrete adapters live in aquila.infrastructure.tts. The domain layer must
stay free of upper-layer imports; providers only need to expose synthesize()
and get_voices() plus a content_type hint for the HTTP layer.
"""
from abc import ABC, abstractmethod


class BaseTTS(ABC):
    """TTS provider base class (domain port)."""

    # MIME type of the audio returned by synthesize(). Most providers emit
    # WAV; neural/MP3 engines (e.g. Edge) override this.
    content_type: str = "audio/wav"

    @abstractmethod
    async def synthesize(self, text: str, voice: str = "default") -> bytes:
        """Synthesize speech from text; returns audio bytes in content_type."""
        pass

    @abstractmethod
    async def get_voices(self) -> list:
        """List available voices as dicts with id / name / lang keys."""
        pass


def infer_lang_from_voice(voice: str, default: str = "zh-CN") -> str:
    """Derive an xml:lang-style tag from a neural voice id.

    e.g. "zh-CN-XiaoxiaoNeural" -> "zh-CN", "en-US-JennyNeural" -> "en-US".
    Keeps SSML templates from hard-coding zh-CN for every language.
    """
    parts = voice.split("-")
    if len(parts) >= 2 and len(parts[0]) == 2 and len(parts[1]) == 2:
        return f"{parts[0]}-{parts[1]}"
    return default


def escape_xml_text(text: str) -> str:
    """Escape the five XML predefined entities for safe SSML interpolation."""
    return (
        text.replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace("'", "&apos;")
        .replace('"', "&quot;")
    )
