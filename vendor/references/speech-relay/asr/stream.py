"""Streaming ASR with faster-whisper + chunked inference.

Consumes AudioSegment objects from the VAD segmenter and yields partial /
final transcripts with per-chunk latency measurements.
"""

from __future__ import annotations

import logging
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Iterator, List, Optional, Union

import numpy as np

from asr.vad import AudioSegment, Segmenter

logger = logging.getLogger(__name__)


@dataclass
class TranscriptChunk:
    """One ASR result for a flushed audio segment."""

    text: str
    language: Optional[str]
    language_probability: float
    start_ms: float
    end_ms: float
    is_final: bool
    latency_ms: float  # wall-clock ASR inference time
    segment_duration_ms: float
    flush_reason: str
    flush_mode: str
    created_at: float = field(default_factory=time.perf_counter)

    def to_latency_row(self) -> dict:
        return {
            "hop": "asr",
            "latency_ms": round(self.latency_ms, 2),
            "segment_duration_ms": round(self.segment_duration_ms, 2),
            "flush_mode": self.flush_mode,
            "flush_reason": self.flush_reason,
            "text_len": len(self.text),
            "language": self.language or "",
        }


class StreamingASR:
    """faster-whisper wrapper optimized for low-latency chunked inference."""

    def __init__(
        self,
        model_size: str = "base",
        device: str = "auto",
        compute_type: str = "auto",
        language: Optional[str] = "en",
        beam_size: int = 1,
        download_root: Optional[str] = None,
        mock: bool = False,
    ) -> None:
        self.model_size = model_size
        self.language = language
        self.beam_size = beam_size
        self.mock = mock
        self._model = None

        if mock:
            logger.info("StreamingASR running in mock mode (no model load)")
            return

        resolved_device, resolved_compute = self._resolve_device(device, compute_type)
        self.device = resolved_device
        self.compute_type = resolved_compute
        self._load_model(download_root)

    @staticmethod
    def _resolve_device(device: str, compute_type: str) -> tuple[str, str]:
        if device == "auto":
            try:
                import torch

                device = "cuda" if torch.cuda.is_available() else "cpu"
            except ImportError:
                device = "cpu"
        if compute_type == "auto":
            compute_type = "float16" if device == "cuda" else "int8"
        return device, compute_type

    def _load_model(self, download_root: Optional[str]) -> None:
        from faster_whisper import WhisperModel

        kwargs = {
            "device": self.device,
            "compute_type": self.compute_type,
        }
        if download_root:
            kwargs["download_root"] = download_root
        logger.info(
            "Loading faster-whisper model=%s device=%s compute=%s",
            self.model_size,
            self.device,
            self.compute_type,
        )
        t0 = time.perf_counter()
        self._model = WhisperModel(self.model_size, **kwargs)
        logger.info("Model loaded in %.1f ms", (time.perf_counter() - t0) * 1000)

    def transcribe_segment(self, segment: AudioSegment) -> TranscriptChunk:
        """Run ASR on a single VAD/fixed-window segment."""
        t0 = time.perf_counter()

        if self.mock or self._model is None:
            # Deterministic mock for offline pipeline tests
            duration_s = segment.duration_ms / 1000.0
            text = f"[mock transcript {duration_s:.2f}s audio]"
            latency_ms = (time.perf_counter() - t0) * 1000
            return TranscriptChunk(
                text=text,
                language=self.language or "en",
                language_probability=1.0,
                start_ms=segment.start_ms,
                end_ms=segment.end_ms,
                is_final=True,
                latency_ms=latency_ms,
                segment_duration_ms=segment.duration_ms,
                flush_reason=segment.reason,
                flush_mode=segment.flush_mode,
            )

        audio = segment.samples
        if segment.sample_rate != 16000:
            audio = self._resample(audio, segment.sample_rate, 16000)

        segments_iter, info = self._model.transcribe(
            audio,
            language=self.language,
            beam_size=self.beam_size,
            vad_filter=False,  # external Silero VAD owns segmentation
            without_timestamps=True,
            condition_on_previous_text=False,
        )
        texts = [s.text.strip() for s in segments_iter if s.text.strip()]
        text = " ".join(texts).strip()
        latency_ms = (time.perf_counter() - t0) * 1000

        return TranscriptChunk(
            text=text,
            language=getattr(info, "language", self.language),
            language_probability=float(getattr(info, "language_probability", 1.0)),
            start_ms=segment.start_ms,
            end_ms=segment.end_ms,
            is_final=True,
            latency_ms=latency_ms,
            segment_duration_ms=segment.duration_ms,
            flush_reason=segment.reason,
            flush_mode=segment.flush_mode,
        )

    @staticmethod
    def _resample(audio: np.ndarray, src_sr: int, dst_sr: int) -> np.ndarray:
        if src_sr == dst_sr:
            return audio
        try:
            import librosa

            return librosa.resample(audio, orig_sr=src_sr, target_sr=dst_sr).astype(
                np.float32
            )
        except ImportError:
            # Linear resample fallback
            duration = len(audio) / src_sr
            n_out = int(duration * dst_sr)
            x_old = np.linspace(0, 1, num=len(audio), endpoint=False)
            x_new = np.linspace(0, 1, num=n_out, endpoint=False)
            return np.interp(x_new, x_old, audio).astype(np.float32)

    def transcribe_file(
        self, path: Union[str, Path], segmenter: Optional[Segmenter] = None
    ) -> List[TranscriptChunk]:
        """Transcribe a WAV/FLAC file with optional VAD segmentation."""
        import soundfile as sf

        path = Path(path)
        audio, sr = sf.read(str(path), dtype="float32", always_2d=False)
        if audio.ndim > 1:
            audio = audio.mean(axis=-1)

        if segmenter is None:
            # Single-shot whole-file
            seg = AudioSegment(
                samples=audio.astype(np.float32),
                sample_rate=sr,
                start_ms=0.0,
                end_ms=1000.0 * len(audio) / sr,
                flush_mode="file",
                reason="file",
            )
            return [self.transcribe_segment(seg)]

        # Chunk into frames for the segmenter
        chunk = segmenter.chunk_samples
        results: List[TranscriptChunk] = []
        for i in range(0, len(audio), chunk):
            frame = audio[i : i + chunk]
            if len(frame) < chunk:
                frame = np.pad(frame, (0, chunk - len(frame)))
            for seg in segmenter.push(frame):
                results.append(self.transcribe_segment(seg))
        final = segmenter.flush()
        if final is not None:
            results.append(self.transcribe_segment(final))
        return results

    def stream(
        self,
        frames: Iterator[np.ndarray],
        segmenter: Segmenter,
    ) -> Iterator[TranscriptChunk]:
        """End-to-end streaming: frames → VAD → ASR → transcripts."""
        for seg in segmenter.process_stream(frames):
            chunk = self.transcribe_segment(seg)
            if chunk.text:
                yield chunk


def mic_frames(
    sample_rate: int = 16000,
    chunk_ms: int = 32,
    device: Optional[int] = None,
) -> Iterator[np.ndarray]:
    """Yield float32 mono frames from the default microphone."""
    import sounddevice as sd

    chunk = int(sample_rate * chunk_ms / 1000)
    logger.info(
        "Opening mic sample_rate=%d chunk=%d device=%s",
        sample_rate,
        chunk,
        device,
    )
    with sd.InputStream(
        samplerate=sample_rate,
        channels=1,
        dtype="float32",
        blocksize=chunk,
        device=device,
    ) as stream:
        while True:
            data, overflowed = stream.read(chunk)
            if overflowed:
                logger.warning("Mic buffer overflow")
            yield data[:, 0].copy()
