"""Bounded PCM16 audio input with server-side energy VAD.

This is deliberately dependency-free and intended for the first hardware/audio
reference client.  It does not pretend to be a neural VAD or an ASR engine: it
only turns little-endian signed PCM16 mono packets into timestamped utterances
and retains their PCM bytes for a future streaming-ASR adapter.
"""
from __future__ import annotations

import math
import sys
from array import array
from dataclasses import dataclass, field

from .stream_segmenter import AudioFrame, StreamSegmenter, Utterance


@dataclass
class BufferedUtterance:
    start: float
    end: float
    audio: bytes = field(repr=False)
    force_cut: bool = False

    @property
    def duration(self) -> float:
        return max(0.0, self.end - self.start)

    @property
    def audio_bytes(self) -> int:
        return len(self.audio)


@dataclass
class Pcm16Feed:
    timestamp: float
    energy: float
    speaking: bool
    utterance: BufferedUtterance | None = None


@dataclass
class Pcm16VAD:
    sample_rate: int = 16000
    energy_threshold: float = 0.15
    post_speech_silence: float = 0.5
    pre_speech_buffer: float = 0.3
    max_duration: float = 15.0
    max_packet_bytes: int = 65536
    _segmenter: StreamSegmenter = field(init=False, repr=False)
    _buffer: bytearray = field(default_factory=bytearray, init=False, repr=False)
    _elapsed: float = field(default=0.0, init=False, repr=False)

    def __post_init__(self) -> None:
        if not 8000 <= self.sample_rate <= 48000:
            raise ValueError("sample_rate must be between 8000 and 48000")
        if self.max_packet_bytes < 2 or self.max_packet_bytes % 2:
            raise ValueError("max_packet_bytes must be a positive even number")
        self._segmenter = StreamSegmenter(
            energy_threshold=self.energy_threshold,
            post_speech_silence=self.post_speech_silence,
            pre_speech_buffer=self.pre_speech_buffer,
            max_duration=self.max_duration,
        )

    @property
    def speaking(self) -> bool:
        return self._segmenter.speaking

    @property
    def buffered_bytes(self) -> int:
        return len(self._buffer)

    def _wrap(self, utterance: Utterance) -> BufferedUtterance:
        wrapped = BufferedUtterance(
            start=utterance.start,
            end=utterance.end,
            audio=bytes(self._buffer),
            force_cut=utterance.force_cut,
        )
        self._buffer.clear()
        return wrapped

    def feed(self, packet: bytes) -> Pcm16Feed:
        packet = bytes(packet)
        if not packet:
            raise ValueError("PCM packet must not be empty")
        if len(packet) % 2:
            raise ValueError("PCM16 packet must contain whole 16-bit samples")
        if len(packet) > self.max_packet_bytes:
            raise ValueError("PCM packet exceeds max_packet_bytes")

        samples = array("h")
        samples.frombytes(packet)
        if sys.byteorder != "little":
            samples.byteswap()
        energy = math.sqrt(sum(sample * sample for sample in samples) / len(samples)) / 32768.0

        timestamp = self._elapsed
        self._elapsed += len(samples) / self.sample_rate
        was_speaking = self._segmenter.speaking
        self._buffer.extend(packet)
        utterance = self._segmenter.feed(AudioFrame(timestamp=timestamp, energy=energy))
        if utterance is not None:
            wrapped = self._wrap(utterance)
        else:
            wrapped = None
            if not was_speaking and not self._segmenter.speaking:
                # Idle input retains only pre-roll; silence can never grow RAM.
                keep = int(self.pre_speech_buffer * self.sample_rate) * 2
                if len(self._buffer) > keep:
                    del self._buffer[:-keep]

        return Pcm16Feed(
            timestamp=timestamp,
            energy=energy,
            speaking=self._segmenter.speaking,
            utterance=wrapped,
        )

    def close(self) -> BufferedUtterance | None:
        utterance = self._segmenter.close()
        if utterance is None:
            self._buffer.clear()
            return None
        return self._wrap(utterance)

    def reset(self) -> None:
        self._segmenter.reset()
        self._buffer.clear()
        self._elapsed = 0.0


__all__ = ["BufferedUtterance", "Pcm16Feed", "Pcm16VAD"]
