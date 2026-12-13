"""False-interruption recovery for low-latency voice agents.

Inspired by ``speech-to-speech`` (huggingface, 2026, vendor/references), whose
``false_interruption.py`` suspends a reply on barge-in and resumes it when the
interruptor turns out to be noise (a cough, a keyboard clatter, background
speech). A plain "abort on any speech" policy is cheap but restarty in noisy
rooms; this module adds a *pure-logic* decision layer that a device can adopt
without pulling in models or audio dependencies.

Design (device-agnostic, no numpy / no I/O):

1. A reply is ``suspended`` the moment barge-in is detected. Playback stops at
   once (the user must not hear the old reply over their own voice).
2. The interrupting turn's transcript arrives shortly after. We count spoken
   words across whitespace and CJK scripts.
   - enough words  -> the interruption is real: ``discard`` the old reply.
   - too few words -> it was noise: ``resume`` the remaining reply.
3. If the transcript never arrives (muted mid-noise, ASR failure) or the
   suspension outlives a deadline, fall back to ``discard`` so a reply is never
   held forever.

The default policy keeps Aquila's existing behaviour (abort immediately):
``min_interruption_words = 0`` means every barge-in is a real interruption.
Callers opt in by raising the threshold.
"""
from __future__ import annotations

import re
import time
from dataclasses import dataclass, field
from enum import Enum

# CJK ideographs (incl. extension A + compatibility) count as one word each;
# space-delimited scripts count a "word" as a run of letters/digits with
# internal apostrophes/hyphens (so "don't" and "x-y" stay one token).
_WORD_RE = re.compile(r"[\u3040-\u30ff\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff]|[^\W_]+(?:['’-][^\W_]+)*")

DEFAULT_MIN_WORDS = 0
DEFAULT_TIMEOUT_S = 3.0


class InterruptionDecision(str, Enum):
    """Outcome after an interrupting turn has been classified."""

    DISCARD = "discard"   # real interruption: drop the suspended reply
    RESUME = "resume"     # false alarm: continue the suspended reply
    SUSPENDED = "suspended"  # no transcript yet, still inside the deadline


def count_interruption_words(text: str) -> int:
    """Count spoken words in a transcript across CJK and space-delimited scripts.

    >>> count_interruption_words("hello world")
    2
    >>> count_interruption_words("你好世界")
    4
    >>> count_interruption_words("  ")
    0
    """
    return len(_WORD_RE.findall(text)) if text else 0


@dataclass
class SuspendedReply:
    """A reply held back while an interrupting turn is being classified."""

    turn_id: str
    remaining_text: str = ""
    started_at: float = field(default_factory=time.monotonic)


class FalseInterruptionGuard:
    """Decide whether a barge-in was real using its transcript's word count.

    One guard instance tracks at most one suspended reply at a time (a device
    only ever speaks one reply). A newer barge-in replaces the older suspension.

    Parameters
    ----------
    min_words:
        Minimum spoken words for the interruption to stand. ``0`` keeps the
        legacy behaviour: any barge-in discards the reply immediately.
    timeout_s:
        Wall-clock budget for the interrupting transcript to arrive. Once
        exceeded, :meth:`expire` resolves the suspension to ``DISCARD``.
    """

    def __init__(self, min_words: int = DEFAULT_MIN_WORDS, timeout_s: float = DEFAULT_TIMEOUT_S) -> None:
        self.min_words = max(0, int(min_words))
        self.timeout_s = max(0.0, float(timeout_s))
        self._suspended: SuspendedReply | None = None

    @property
    def suspended(self) -> SuspendedReply | None:
        return self._suspended

    def suspend(self, turn_id: str, remaining_text: str = "", *, now: float | None = None) -> InterruptionDecision:
        """Hold a reply on barge-in.

        With ``min_words == 0`` the legacy fast path applies: no suspension is
        created and the caller should abort right away (``DISCARD``).
        """
        if self.min_words == 0:
            self._suspended = None
            return InterruptionDecision.DISCARD
        stamp = now if now is not None else time.monotonic()
        self._suspended = SuspendedReply(turn_id=str(turn_id), remaining_text=remaining_text, started_at=stamp)
        return InterruptionDecision.SUSPENDED

    def resolve(self, turn_id: str, transcript: str) -> InterruptionDecision:
        """Classify the interrupting turn by its word count.

        A transcript for a *different* turn is ignored (late ASR result from a
        cancelled turn must never settle a newer suspension).
        """
        if self._suspended is None:
            return InterruptionDecision.DISCARD
        if self._suspended.turn_id != str(turn_id):
            return InterruptionDecision.SUSPENDED
        words = count_interruption_words(transcript)
        decision = (
            InterruptionDecision.RESUME if words < self.min_words
            else InterruptionDecision.DISCARD
        )
        self._suspended = None
        return decision

    def expire(self, *, now: float | None = None) -> InterruptionDecision:
        """Give up on a suspension whose transcript never arrived."""
        if self._suspended is None:
            return InterruptionDecision.DISCARD
        stamp = now if now is not None else time.monotonic()
        if stamp - self._suspended.started_at < self.timeout_s:
            return InterruptionDecision.SUSPENDED
        self._suspended = None
        return InterruptionDecision.DISCARD

    def clear(self) -> None:
        """Forget any suspension (e.g. when the session ends)."""
        self._suspended = None


__all__ = [
    "InterruptionDecision", "SuspendedReply", "FalseInterruptionGuard",
    "count_interruption_words", "DEFAULT_MIN_WORDS", "DEFAULT_TIMEOUT_S",
]
