"""Streaming utterance segmentation with VAD-style endpoint detection.

Reimplements the endpoint logic popularised by RealtimeSTT (which is kept under
``vendor/references``): a speech segment starts when frame energy crosses a
threshold, ends after ``post_speech_silence`` seconds of quiet, keeps a short
``pre_speech`` buffer so the first syllable is not clipped, and force-cuts a
segment once ``max_duration`` is reached.

Aquila's front-end currently relies on the browser Web Speech API for final
boundaries. This domain-level segmenter gives a backend-controlled, testable
alternative: feed it (timestamp, rms_energy, optional text) frames and it emits
complete utterances. It is pure Python with no audio/torch dependencies, so it
can run in the API process and in unit tests.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Iterable


@dataclass
class AudioFrame:
    """One analysis frame."""

    timestamp: float          # seconds, monotonic
    energy: float             # RMS / amplitude in [0, 1] (or any comparable scale)
    text: str = ""            # optional partial transcript attached to the frame


@dataclass
class Utterance:
    """A completed utterance emitted by the segmenter."""

    start: float
    end: float
    frames: int
    text: str
    force_cut: bool = False   # True when ended by max_duration, not by silence


@dataclass
class StreamSegmenter:
    """Stateful streaming endpoint detector.

    Parameters
    ----------
    energy_threshold:
        RMS at or above which a frame counts as speech.
    post_speech_silence:
        Seconds of continuous silence after speech that closes an utterance.
    pre_speech_buffer:
        Seconds of pre-roll frames kept before speech starts (avoids clipping
        the first syllable).
    min_duration:
        Utterances shorter than this are dropped (matches
        ``min_length_of_recording``).
    max_duration:
        Hard cap; utterances longer are force-cut.

    The instance is reusable: call :meth:`reset` to start a new stream.
    """

    energy_threshold: float = 0.15
    post_speech_silence: float = 0.6
    pre_speech_buffer: float = 0.3
    min_duration: float = 0.2
    max_duration: float = 15.0

    _pre_roll: list[AudioFrame] = field(default_factory=list, repr=False)
    _active: list[AudioFrame] = field(default_factory=list, repr=False)
    _start: float | None = field(default=None, repr=False)
    _last_speech: float | None = field(default=None, repr=False)
    _emitted: list[Utterance] = field(default_factory=list, repr=False)

    @property
    def speaking(self) -> bool:
        return self._start is not None

    def reset(self) -> None:
        self._pre_roll.clear()
        self._active.clear()
        self._start = None
        self._last_speech = None
        self._emitted.clear()

    def _flush(self, *, force: bool, end: float) -> Utterance | None:
        if self._start is None or not self._active:
            self._active.clear()
            self._start = None
            return None
        text = "".join(f.text for f in self._active if f.text)
        utt = Utterance(
            start=self._start,
            end=end,
            frames=len(self._active),
            text=text,
            force_cut=force,
        )
        duration = end - self._start
        if duration <= 0:
            # Single speech frame (no pre-roll, no second frame): approximate
            # one frame period so a one-syllable utterance isn't dropped.
            duration = 0.1
        self._active.clear()
        self._start = None
        self._last_speech = None
        if duration >= self.min_duration:
            self._emitted.append(utt)
            return utt
        return None

    def feed(self, frame: AudioFrame) -> Utterance | None:
        """Feed one frame; return a completed utterance only on a boundary."""
        is_speech = frame.energy >= self.energy_threshold

        if not is_speech:
            if self._start is None:
                # Keep a bounded pre-roll of quiet frames.
                self._pre_roll.append(frame)
                cutoff = frame.timestamp - self.pre_speech_buffer
                while self._pre_roll and self._pre_roll[0].timestamp < cutoff:
                    self._pre_roll.pop(0)
                return None
            # In speech, quiet frames accumulate into the current utterance.
            self._active.append(frame)
            last = self._last_speech if self._last_speech is not None else self._start
            if frame.timestamp - last >= self.post_speech_silence:
                return self._flush(force=False, end=last)
            if frame.timestamp - self._start >= self.max_duration:
                return self._flush(force=True, end=frame.timestamp)
            return None

        # Speech frame.
        if self._start is None:
            self._start = self._pre_roll[0].timestamp if self._pre_roll else frame.timestamp
            self._active = list(self._pre_roll)
            self._pre_roll.clear()
        self._active.append(frame)
        self._last_speech = frame.timestamp
        if frame.timestamp - self._start >= self.max_duration:
            return self._flush(force=True, end=frame.timestamp)
        return None

    def feed_all(self, frames: Iterable[AudioFrame]) -> list[Utterance]:
        """Feed many frames and collect every emitted utterance."""
        out: list[Utterance] = []
        for f in frames:
            utt = self.feed(f)
            if utt is not None:
                out.append(utt)
        return out

    def close(self) -> Utterance | None:
        """Flush any in-flight utterance at end-of-stream."""
        if self._start is None:
            return None
        end = self._last_speech if self._last_speech is not None else self._start
        return self._flush(force=False, end=end)

    def drain(self) -> list[Utterance]:
        """Return and clear all flushed utterances so far."""
        out = list(self._emitted)
        self._emitted.clear()
        return out


__all__ = ["AudioFrame", "Utterance", "StreamSegmenter"]
