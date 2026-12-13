"""Silero-VAD segmentation with fixed-window and VAD-triggered flush modes.

Compares two flush strategies used by the streaming ASR pipeline:
  - fixed: emit every `fixed_window_ms` of audio regardless of speech
  - vad:   emit when Silero detects end-of-speech (silence after speech)

Outputs AudioSegment objects ready for faster-whisper chunked inference.
"""

from __future__ import annotations

import logging
import time
from dataclasses import dataclass, field
from enum import Enum
from typing import Iterator, List, Optional

import numpy as np

logger = logging.getLogger(__name__)


class FlushMode(str, Enum):
    VAD = "vad"
    FIXED = "fixed"


@dataclass
class AudioSegment:
    """A contiguous audio segment ready for ASR."""

    samples: np.ndarray  # float32 mono, sample_rate Hz
    sample_rate: int
    start_ms: float
    end_ms: float
    flush_mode: str
    reason: str  # "vad_silence" | "fixed_window" | "max_speech" | "eos"
    created_at: float = field(default_factory=time.perf_counter)

    @property
    def duration_ms(self) -> float:
        return self.end_ms - self.start_ms

    @property
    def num_samples(self) -> int:
        return int(self.samples.shape[0])


class SileroVAD:
    """Wrapper around Silero VAD (loaded via torch.hub).

    Falls back to energy-based VAD if torch/silero is unavailable so the
    rest of the pipeline remains testable offline.
    """

    def __init__(
        self,
        sample_rate: int = 16000,
        threshold: float = 0.5,
        min_speech_ms: int = 250,
        min_silence_ms: int = 300,
        speech_pad_ms: int = 100,
        max_speech_ms: int = 15000,
        device: str = "cpu",
    ) -> None:
        self.sample_rate = sample_rate
        self.threshold = threshold
        self.min_speech_samples = int(sample_rate * min_speech_ms / 1000)
        self.min_silence_samples = int(sample_rate * min_silence_ms / 1000)
        self.speech_pad_samples = int(sample_rate * speech_pad_ms / 1000)
        self.max_speech_samples = int(sample_rate * max_speech_ms / 1000)
        self.device = device
        # Silero streaming windows: 512 @ 16 kHz, 256 @ 8 kHz
        self.window_samples = 512 if sample_rate >= 16000 else 256
        self._model = None
        self._use_energy_fallback = False
        self._load_model()

    def _load_model(self) -> None:
        try:
            import torch

            # Prefer torch JIT; fall back to ONNX bundle if torchaudio missing
            last_err: Exception | None = None
            for use_onnx in (False, True):
                try:
                    model, utils = torch.hub.load(
                        repo_or_dir="snakers4/silero-vad",
                        model="silero_vad",
                        force_reload=False,
                        onnx=use_onnx,
                        trust_repo=True,
                    )
                    if not use_onnx:
                        model.eval()
                        if self.device != "cpu":
                            model = model.to(self.device)
                    self._model = model
                    self._get_speech_timestamps = utils[0]
                    logger.info(
                        "Silero VAD loaded (device=%s onnx=%s)", self.device, use_onnx
                    )
                    return
                except Exception as exc:  # try next backend
                    last_err = exc
                    continue
            raise last_err or RuntimeError("Silero VAD load failed")
        except Exception as exc:  # pragma: no cover - offline/dev path
            logger.warning(
                "Silero VAD unavailable (%s); using energy-based fallback", exc
            )
            self._use_energy_fallback = True

    def _prepare_window(self, chunk: np.ndarray) -> np.ndarray:
        """Pad/trim to Silero window size (512 @ 16 kHz)."""
        if chunk.dtype != np.float32:
            chunk = chunk.astype(np.float32)
        n = self.window_samples
        if len(chunk) == n:
            return chunk
        if len(chunk) > n:
            return chunk[:n]
        out = np.zeros(n, dtype=np.float32)
        out[: len(chunk)] = chunk
        return out

    def _energy_prob(self, chunk: np.ndarray) -> float:
        rms = float(np.sqrt(np.mean(chunk.astype(np.float32) ** 2) + 1e-12))
        return min(1.0, rms / 0.05)

    def is_speech(self, chunk: np.ndarray) -> bool:
        """Return True if the chunk contains speech."""
        return self.speech_prob(chunk) >= self.threshold

    def speech_prob(self, chunk: np.ndarray) -> float:
        if chunk.dtype != np.float32:
            chunk = chunk.astype(np.float32)
        if self._use_energy_fallback or self._model is None:
            return self._energy_prob(chunk)

        import torch

        window = self._prepare_window(chunk)
        try:
            tensor = torch.from_numpy(window)
            if self.device != "cpu" and hasattr(tensor, "to"):
                try:
                    tensor = tensor.to(self.device)
                except Exception:
                    pass
            with torch.no_grad():
                out = self._model(tensor, self.sample_rate)
                if hasattr(out, "item"):
                    return float(out.item())
                return float(out)
        except Exception as exc:
            logger.debug("Silero forward failed (%s); energy fallback for frame", exc)
            return self._energy_prob(chunk)


class Segmenter:
    """Streaming segmenter: feeds audio frames, yields AudioSegments on flush.

    Supports both VAD-triggered and fixed-window flush modes so you can
    A/B latency and WER in eval/latency_bench.py.
    """

    def __init__(
        self,
        sample_rate: int = 16000,
        chunk_ms: int = 32,
        fixed_window_ms: int = 1000,
        mode: str | FlushMode = FlushMode.VAD,
        vad: Optional[SileroVAD] = None,
        **vad_kwargs,
    ) -> None:
        self.sample_rate = sample_rate
        self.chunk_samples = int(sample_rate * chunk_ms / 1000)
        self.fixed_window_samples = int(sample_rate * fixed_window_ms / 1000)
        self.mode = FlushMode(mode) if isinstance(mode, str) else mode
        self.vad = vad or SileroVAD(sample_rate=sample_rate, **vad_kwargs)

        self._buffer: List[np.ndarray] = []
        self._buffer_samples = 0
        self._stream_offset_samples = 0
        self._segment_start_samples: Optional[int] = None
        self._in_speech = False
        self._silence_samples = 0
        self._speech_samples = 0

    def reset(self) -> None:
        self._buffer.clear()
        self._buffer_samples = 0
        self._segment_start_samples = None
        self._in_speech = False
        self._silence_samples = 0
        self._speech_samples = 0

    def _current_audio(self) -> np.ndarray:
        if not self._buffer:
            return np.zeros(0, dtype=np.float32)
        return np.concatenate(self._buffer)

    def _emit(self, reason: str) -> Optional[AudioSegment]:
        if self._buffer_samples == 0:
            return None
        audio = self._current_audio()
        # Pad with small silence for ASR stability
        pad = self.vad.speech_pad_samples
        if pad > 0:
            audio = np.concatenate(
                [np.zeros(pad, dtype=np.float32), audio, np.zeros(pad, dtype=np.float32)]
            )

        start = self._segment_start_samples
        if start is None:
            start = self._stream_offset_samples - self._buffer_samples
        end = self._stream_offset_samples
        start_ms = 1000.0 * start / self.sample_rate
        end_ms = 1000.0 * end / self.sample_rate

        seg = AudioSegment(
            samples=audio.astype(np.float32),
            sample_rate=self.sample_rate,
            start_ms=start_ms,
            end_ms=end_ms,
            flush_mode=self.mode.value,
            reason=reason,
        )
        logger.debug(
            "Flush segment reason=%s duration=%.0fms samples=%d",
            reason,
            seg.duration_ms,
            seg.num_samples,
        )
        self._buffer.clear()
        self._buffer_samples = 0
        self._segment_start_samples = None
        self._in_speech = False
        self._silence_samples = 0
        self._speech_samples = 0
        return seg

    def push(self, frame: np.ndarray) -> List[AudioSegment]:
        """Push one audio frame; return zero or more flushed segments."""
        if frame.ndim > 1:
            frame = frame.mean(axis=-1)
        if frame.dtype != np.float32:
            # Assume int16 PCM if integer
            if np.issubdtype(frame.dtype, np.integer):
                frame = frame.astype(np.float32) / 32768.0
            else:
                frame = frame.astype(np.float32)

        emitted: List[AudioSegment] = []
        n = len(frame)

        if self.mode == FlushMode.FIXED:
            self._buffer.append(frame)
            self._buffer_samples += n
            self._stream_offset_samples += n
            if self._segment_start_samples is None:
                self._segment_start_samples = self._stream_offset_samples - self._buffer_samples
            if self._buffer_samples >= self.fixed_window_samples:
                seg = self._emit("fixed_window")
                if seg is not None:
                    emitted.append(seg)
            return emitted

        # --- VAD mode ---
        is_speech = self.vad.is_speech(frame)

        if is_speech:
            if not self._in_speech:
                self._in_speech = True
                self._segment_start_samples = self._stream_offset_samples
            self._silence_samples = 0
            self._speech_samples += n
            self._buffer.append(frame)
            self._buffer_samples += n
        else:
            if self._in_speech:
                self._silence_samples += n
                self._buffer.append(frame)
                self._buffer_samples += n
                if self._silence_samples >= self.vad.min_silence_samples:
                    if self._speech_samples >= self.vad.min_speech_samples:
                        seg = self._emit("vad_silence")
                        if seg is not None:
                            emitted.append(seg)
                    else:
                        # Drop short noise blip
                        self._buffer.clear()
                        self._buffer_samples = 0
                        self._segment_start_samples = None
                        self._in_speech = False
                        self._silence_samples = 0
                        self._speech_samples = 0

        self._stream_offset_samples += n

        # Force flush very long utterances
        if self._in_speech and self._speech_samples >= self.vad.max_speech_samples:
            seg = self._emit("max_speech")
            if seg is not None:
                emitted.append(seg)

        return emitted

    def flush(self) -> Optional[AudioSegment]:
        """Force-emit remaining buffered audio (end of stream)."""
        if self._buffer_samples == 0:
            return None
        if self.mode == FlushMode.VAD and self._speech_samples < self.vad.min_speech_samples:
            self.reset()
            return None
        return self._emit("eos")

    def process_stream(
        self, frames: Iterator[np.ndarray]
    ) -> Iterator[AudioSegment]:
        """Convenience generator over an iterator of frames."""
        for frame in frames:
            for seg in self.push(frame):
                yield seg
        final = self.flush()
        if final is not None:
            yield final
