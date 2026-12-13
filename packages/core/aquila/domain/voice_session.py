"""Device-independent voice-turn state machine.

The generation counter is the important part: starting a new listening turn or
aborting playback invalidates every in-flight ASR/LLM/translation/TTS result
from an older turn.  This keeps late network responses from being spoken after
a user has interrupted the device.
"""
from __future__ import annotations

from dataclasses import dataclass
from enum import Enum


class VoiceState(str, Enum):
    IDLE = "idle"
    LISTENING = "listening"
    THINKING = "thinking"
    SPEAKING = "speaking"
    CLOSED = "closed"


@dataclass
class VoiceSession:
    session_id: str
    state: VoiceState = VoiceState.IDLE
    generation: int = 0

    def _ensure_open(self) -> None:
        if self.state is VoiceState.CLOSED:
            raise RuntimeError("voice session is closed")

    @property
    def closed(self) -> bool:
        return self.state is VoiceState.CLOSED

    def is_current(self, generation: int) -> bool:
        return not self.closed and generation == self.generation

    def start_listening(self) -> int:
        """Start a new turn and invalidate all older asynchronous work."""
        self._ensure_open()
        self.generation += 1
        self.state = VoiceState.LISTENING
        return self.generation

    def stop_listening(self) -> bool:
        self._ensure_open()
        if self.state is not VoiceState.LISTENING:
            return False
        self.state = VoiceState.IDLE
        return True

    def begin_processing(self) -> int | None:
        """Move an idle/listening turn into processing without changing its id."""
        self._ensure_open()
        if self.state not in (VoiceState.IDLE, VoiceState.LISTENING):
            return None
        self.state = VoiceState.THINKING
        return self.generation

    def start_speaking(self, generation: int) -> bool:
        if not self.is_current(generation) or self.state is not VoiceState.THINKING:
            return False
        self.state = VoiceState.SPEAKING
        return True

    def finish(self, generation: int) -> bool:
        """Finish either a failed processing turn or a completed speaking turn."""
        if not self.is_current(generation) or self.state not in (
            VoiceState.THINKING, VoiceState.SPEAKING,
        ):
            return False
        self.state = VoiceState.IDLE
        return True

    def abort(self) -> int:
        """Return to idle and make every previously issued generation stale."""
        self._ensure_open()
        self.generation += 1
        self.state = VoiceState.IDLE
        return self.generation

    def close(self) -> None:
        if not self.closed:
            self.generation += 1
            self.state = VoiceState.CLOSED


__all__ = ["VoiceSession", "VoiceState"]
