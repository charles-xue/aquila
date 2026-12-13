"""Async ASR → MT → TTS pipeline with hop-by-hop latency logging.

This is the core speech-relay orchestration used by:
  - transport/webrtc_server.py (live mic)
  - fanout/multi_listener.py (one ASR → N languages)
  - eval/latency_bench.py (benchmarks)
"""

from __future__ import annotations

import asyncio
import csv
import logging
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, AsyncIterator, Callable, Dict, List, Optional, Sequence

import numpy as np

from asr.stream import StreamingASR, TranscriptChunk
from asr.vad import AudioSegment, Segmenter
from translate.indictrans2 import IndicTrans2, TranslationResult
from tts.synth import CoquiTTS, SynthResult, create_tts

logger = logging.getLogger(__name__)


@dataclass
class PipelineEvent:
    """One completed utterance through the full cascade."""

    transcript: TranscriptChunk
    translation: TranslationResult
    synthesis: SynthResult
    e2e_latency_ms: float
    asr_latency_ms: float
    mt_latency_ms: float
    tts_latency_ms: float
    target_lang: str
    listener_id: str = "default"
    created_at: float = field(default_factory=time.perf_counter)

    def to_latency_rows(self) -> List[dict]:
        base = {
            "listener_id": self.listener_id,
            "target_lang": self.target_lang,
            "e2e_latency_ms": round(self.e2e_latency_ms, 2),
            "text_src": self.transcript.text[:80],
            "text_tgt": self.translation.translated_text[:80],
        }
        rows = []
        for hop, ms in (
            ("asr", self.asr_latency_ms),
            ("mt", self.mt_latency_ms),
            ("tts", self.tts_latency_ms),
            ("e2e", self.e2e_latency_ms),
        ):
            rows.append({**base, "hop": hop, "latency_ms": round(ms, 2)})
        return rows


class LatencyLogger:
    """Append hop latency rows to a CSV (eval seed data)."""

    FIELDNAMES = [
        "ts",
        "hop",
        "latency_ms",
        "listener_id",
        "target_lang",
        "e2e_latency_ms",
        "text_src",
        "text_tgt",
        "flush_mode",
        "flush_reason",
        "segment_duration_ms",
        "extra",
    ]

    def __init__(self, path: str | Path = "eval/logs/latency.csv") -> None:
        self.path = Path(path)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self._lock = asyncio.Lock()
        if not self.path.exists():
            with self.path.open("w", newline="", encoding="utf-8") as f:
                csv.DictWriter(f, fieldnames=self.FIELDNAMES).writeheader()

    def log_sync(self, row: dict) -> None:
        out = {k: row.get(k, "") for k in self.FIELDNAMES}
        out["ts"] = row.get("ts", time.time())
        with self.path.open("a", newline="", encoding="utf-8") as f:
            csv.DictWriter(f, fieldnames=self.FIELDNAMES).writerow(out)

    async def log(self, row: dict) -> None:
        async with self._lock:
            await asyncio.to_thread(self.log_sync, row)

    def log_event(self, event: PipelineEvent) -> None:
        for row in event.to_latency_rows():
            row["flush_mode"] = event.transcript.flush_mode
            row["flush_reason"] = event.transcript.flush_reason
            row["segment_duration_ms"] = event.transcript.segment_duration_ms
            self.log_sync(row)


class SpeechRelayPipeline:
    """Single-target ASR → MT → TTS pipeline."""

    def __init__(
        self,
        asr: StreamingASR,
        mt: IndicTrans2,
        tts: CoquiTTS,
        segmenter: Segmenter,
        src_lang: str = "eng_Latn",
        tgt_lang: str = "hin_Deva",
        tts_lang: str = "hi",
        latency_logger: Optional[LatencyLogger] = None,
        listener_id: str = "default",
        mt_streaming: bool = False,
    ) -> None:
        self.asr = asr
        self.mt = mt
        self.tts = tts
        self.segmenter = segmenter
        self.src_lang = src_lang
        self.tgt_lang = tgt_lang
        self.tts_lang = tts_lang
        self.latency_logger = latency_logger
        self.listener_id = listener_id
        self.mt_streaming = mt_streaming
        self._on_event: List[Callable[[PipelineEvent], Any]] = []

    def on_event(self, callback: Callable[[PipelineEvent], Any]) -> None:
        self._on_event.append(callback)

    async def process_segment(self, segment: AudioSegment) -> Optional[PipelineEvent]:
        """Run full cascade on one VAD/fixed segment."""
        t_start = time.perf_counter()

        transcript = await asyncio.to_thread(self.asr.transcribe_segment, segment)
        if not transcript.text or not transcript.text.strip():
            return None

        if self.mt_streaming:
            translation = await asyncio.to_thread(
                self.mt.translate_partial,
                transcript.text,
                self.listener_id,
                self.src_lang,
                self.tgt_lang,
            )
        else:
            translation = await asyncio.to_thread(
                self.mt.translate,
                transcript.text,
                self.src_lang,
                self.tgt_lang,
            )

        if not translation.translated_text.strip():
            return None

        synthesis = await asyncio.to_thread(
            self.tts.synthesize,
            translation.translated_text,
            self.tts_lang,
        )

        e2e = (time.perf_counter() - t_start) * 1000
        event = PipelineEvent(
            transcript=transcript,
            translation=translation,
            synthesis=synthesis,
            e2e_latency_ms=e2e,
            asr_latency_ms=transcript.latency_ms,
            mt_latency_ms=translation.latency_ms,
            tts_latency_ms=synthesis.latency_ms,
            target_lang=self.tgt_lang,
            listener_id=self.listener_id,
        )

        if self.latency_logger:
            await asyncio.to_thread(self.latency_logger.log_event, event)

        for cb in self._on_event:
            result = cb(event)
            if asyncio.iscoroutine(result):
                await result

        logger.info(
            "[%s] e2e=%.0fms asr=%.0f mt=%.0f tts=%.0f | %r → %r",
            self.listener_id,
            e2e,
            transcript.latency_ms,
            translation.latency_ms,
            synthesis.latency_ms,
            transcript.text[:60],
            translation.translated_text[:60],
        )
        return event

    async def push_audio(self, frame: np.ndarray) -> List[PipelineEvent]:
        """Push a mic/WebRTC frame; process any flushed segments."""
        segments = self.segmenter.push(frame)
        events: List[PipelineEvent] = []
        for seg in segments:
            ev = await self.process_segment(seg)
            if ev is not None:
                events.append(ev)
        return events

    async def flush(self) -> Optional[PipelineEvent]:
        seg = self.segmenter.flush()
        if seg is None:
            return None
        return await self.process_segment(seg)

    async def process_file(self, path: str | Path) -> List[PipelineEvent]:
        """Offline file path for demos and eval."""
        import soundfile as sf

        audio, sr = sf.read(str(path), dtype="float32", always_2d=False)
        if audio.ndim > 1:
            audio = audio.mean(axis=-1)
        if sr != self.segmenter.sample_rate:
            # crude resample
            duration = len(audio) / sr
            n_out = int(duration * self.segmenter.sample_rate)
            x_old = np.linspace(0, 1, num=len(audio), endpoint=False)
            x_new = np.linspace(0, 1, num=n_out, endpoint=False)
            audio = np.interp(x_new, x_old, audio).astype(np.float32)

        chunk = self.segmenter.chunk_samples
        events: List[PipelineEvent] = []
        for i in range(0, len(audio), chunk):
            frame = audio[i : i + chunk]
            if len(frame) < chunk:
                frame = np.pad(frame, (0, chunk - len(frame)))
            events.extend(await self.push_audio(frame))
        final = await self.flush()
        if final is not None:
            events.append(final)
        return events


def build_pipeline_from_config(
    cfg: dict,
    mock: bool = False,
    listener_id: str = "default",
    tgt_lang: Optional[str] = None,
    tts_lang: Optional[str] = None,
) -> SpeechRelayPipeline:
    """Construct a pipeline from configs/default.yaml dict."""
    audio = cfg.get("audio", {})
    asr_cfg = cfg.get("asr", {})
    vad_cfg = cfg.get("vad", {})
    mt_cfg = cfg.get("mt", {})
    tts_cfg = cfg.get("tts", {})
    eval_cfg = cfg.get("eval", {})

    sample_rate = int(audio.get("sample_rate", 16000))
    mode = vad_cfg.get("mode", "vad")

    segmenter = Segmenter(
        sample_rate=sample_rate,
        chunk_ms=int(audio.get("chunk_ms", 30)),
        fixed_window_ms=int(audio.get("fixed_window_ms", 1000)),
        mode=mode,
        threshold=float(vad_cfg.get("threshold", 0.5)),
        min_speech_ms=int(vad_cfg.get("min_speech_ms", 250)),
        min_silence_ms=int(vad_cfg.get("min_silence_ms", 300)),
        speech_pad_ms=int(vad_cfg.get("speech_pad_ms", 100)),
        max_speech_ms=int(vad_cfg.get("max_speech_ms", 15000)),
    )

    asr = StreamingASR(
        model_size=asr_cfg.get("model_size", "base"),
        device=asr_cfg.get("device", "auto"),
        compute_type=asr_cfg.get("compute_type", "auto"),
        language=asr_cfg.get("language", "en"),
        beam_size=int(asr_cfg.get("beam_size", 1)),
        mock=mock,
    )

    mt = IndicTrans2(
        model_name=mt_cfg.get("model_name", "mock") if mock else mt_cfg.get(
            "model_name", "ai4bharat/indictrans2-en-indic-1B"
        ),
        device=mt_cfg.get("device", "auto"),
        src_lang=mt_cfg.get("src_lang", "eng_Latn"),
        tgt_lang=tgt_lang or mt_cfg.get("tgt_lang", "hin_Deva"),
        max_length=int(mt_cfg.get("max_length", 256)),
        mock=mock or mt_cfg.get("model_name") == "mock",
    )

    tts = create_tts(
        backend="mock" if mock else tts_cfg.get("backend", "coqui"),
        model_name=(
            "mock"
            if mock
            else tts_cfg.get(
                "model_name", "tts_models/multilingual/multi-dataset/xtts_v2"
            )
        ),
        device=tts_cfg.get("device", "auto"),
        speaker=tts_cfg.get("speaker"),
        language=tts_lang or tts_cfg.get("language", "hi"),
        sample_rate=int(tts_cfg.get("sample_rate", 22050)),
        mock=mock,
    )

    latency_path = eval_cfg.get("latency_csv", "eval/logs/latency.csv")
    logger_ = LatencyLogger(latency_path)

    return SpeechRelayPipeline(
        asr=asr,
        mt=mt,
        tts=tts,
        segmenter=segmenter,
        src_lang=mt_cfg.get("src_lang", "eng_Latn"),
        tgt_lang=tgt_lang or mt_cfg.get("tgt_lang", "hin_Deva"),
        tts_lang=tts_lang or tts_cfg.get("language", "hi"),
        latency_logger=logger_,
        listener_id=listener_id,
        mt_streaming=bool(mt_cfg.get("streaming", False)),
    )


def load_config(path: str | Path = "configs/default.yaml") -> dict:
    import yaml

    with open(path, "r", encoding="utf-8") as f:
        return yaml.safe_load(f)
