"""Streaming TTS adapter built on edge-tts (keyless neural voices).

``edge_tts.Communicate.stream()`` already yields audio chunks over a WebSocket;
the non-streaming :class:`EdgeTTS` simply aggregates them.  This adapter exposes
those chunks directly so the voice channel can push the first audible bytes to
a device before the whole sentence is synthesised.  The heavy import is lazy,
so a missing optional dependency is a clean capability report, never a crash.
"""
from __future__ import annotations

from typing import Any, AsyncIterator

from aquila.domain.prosody import DEFAULT_PROSODY, Prosody
from aquila.domain.stream_tts import BaseStreamTTS

from .edge import EDGE_VOICES, _DEFAULT_VOICE


class EdgeStreamTTS(BaseStreamTTS):
    """Yield MP3 chunks from the Edge read-aloud service as they arrive."""

    name = "edge-stream"

    def __init__(self, prosody: Prosody | None = None):
        self._prosody = prosody or DEFAULT_PROSODY
        self._communicate_cls: Any | None = None
        self._load_error = ""

    def _load(self):
        if self._communicate_cls is not None:
            return self._communicate_cls
        try:
            import edge_tts

            self._communicate_cls = edge_tts.Communicate
            return self._communicate_cls
        except Exception as exc:  # noqa: BLE001
            self._load_error = str(exc)
            raise RuntimeError(f"Streaming TTS unavailable: {exc}") from exc

    def available(self) -> bool:
        if self._communicate_cls is not None:
            return True
        try:
            self._load()
            return True
        except Exception:  # noqa: BLE001
            return False

    async def stream(
        self,
        text: str,
        voice: str = "default",
        *,
        language: str = "",
        prosody: Prosody | None = None,
    ) -> AsyncIterator[bytes]:
        if not text or not text.strip():
            return
        if not voice or voice == "default":
            voice = _DEFAULT_VOICE
        Communicate = self._load()
        active_prosody = prosody or self._prosody
        comm = Communicate(text, voice, **active_prosody.to_edge_kwargs())
        async for chunk in comm.stream():
            if chunk.get("type") == "audio" and chunk.get("data"):
                yield bytes(chunk["data"])

    def capability(self) -> dict[str, Any]:
        cap = super().capability()
        cap.update({
            "content_type": "audio/mpeg",
            "voices": len(EDGE_VOICES),
        })
        if self._load_error:
            cap["reason"] = self._load_error
        return cap
