"""Fan-out: one ASR stream → N concurrent translation + TTS listeners.

Proves concurrent session handling matching multi-user fan-out JDs:
  - Single VAD + ASR (shared cost)
  - Per-listener MT model / target language + independent TTS
  - asyncio consumers with isolated queues
  - Concurrent vs sequential wall-time comparison

Run:
  python -m fanout.multi_listener --config configs/cpu.yaml --file eval/fixtures/hello_thanks.wav --save-audio
  python -m fanout.multi_listener --config configs/cpu.yaml --bench
  python -m fanout.multi_listener --mock --file sample.wav
"""

from __future__ import annotations

import argparse
import asyncio
import json
import logging
import sys
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, List, Optional, Sequence

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from asr.stream import StreamingASR, TranscriptChunk
from asr.vad import FlushMode, Segmenter
from pipeline.relay import LatencyLogger, PipelineEvent, load_config
from translate.indictrans2 import IndicTrans2
from tts.synth import create_tts

logger = logging.getLogger("fanout")


@dataclass
class ListenerConfig:
    listener_id: str
    tgt_lang: str
    tts_lang: str
    label: str = ""
    mt_model: Optional[str] = None


@dataclass
class ListenerResult:
    listener_id: str
    label: str
    tgt_lang: str
    events: List[PipelineEvent] = field(default_factory=list)

    def summary(self) -> dict:
        if not self.events:
            return {"n": 0}
        return {
            "n": len(self.events),
            "mt_mean_ms": round(
                sum(e.mt_latency_ms for e in self.events) / len(self.events), 2
            ),
            "tts_mean_ms": round(
                sum(e.tts_latency_ms for e in self.events) / len(self.events), 2
            ),
            "e2e_mean_ms": round(
                sum(e.e2e_latency_ms for e in self.events) / len(self.events), 2
            ),
            "examples": [
                {
                    "src": e.transcript.text,
                    "tgt": e.translation.translated_text,
                    "asr_ms": round(e.asr_latency_ms, 1),
                    "mt_ms": round(e.mt_latency_ms, 1),
                    "tts_ms": round(e.tts_latency_ms, 1),
                    "e2e_ms": round(e.e2e_latency_ms, 1),
                }
                for e in self.events[:5]
            ],
        }


class ListenerWorker:
    """Independent MT+TTS consumer fed transcripts from the shared ASR."""

    def __init__(
        self,
        config: ListenerConfig,
        mt: IndicTrans2,
        tts,
        src_lang: str = "eng_Latn",
        latency_logger: Optional[LatencyLogger] = None,
    ) -> None:
        self.config = config
        self.mt = mt
        self.tts = tts
        self.src_lang = src_lang
        self.latency_logger = latency_logger
        self.queue: asyncio.Queue = asyncio.Queue()
        self.events: List[PipelineEvent] = []
        self._task: Optional[asyncio.Task] = None
        # Per-listener timing for concurrency proof
        self.active_ms: float = 0.0
        self.started_at: Optional[float] = None
        self.finished_at: Optional[float] = None

    async def start(self) -> None:
        self._task = asyncio.create_task(
            self._run(), name=f"listener-{self.config.listener_id}"
        )

    async def stop(self) -> None:
        await self.queue.put(None)
        if self._task:
            await self._task

    async def submit(self, transcript: TranscriptChunk) -> None:
        await self.queue.put(transcript)

    async def _run(self) -> None:
        self.started_at = time.perf_counter()
        while True:
            item = await self.queue.get()
            if item is None:
                break
            t0 = time.perf_counter()
            event = await self._process(item)
            self.active_ms += (time.perf_counter() - t0) * 1000
            if event is not None:
                self.events.append(event)
        self.finished_at = time.perf_counter()

    async def _process(self, transcript: TranscriptChunk) -> Optional[PipelineEvent]:
        t0 = time.perf_counter()
        if not transcript.text.strip():
            return None

        translation = await asyncio.to_thread(
            self.mt.translate,
            transcript.text,
            self.src_lang,
            self.config.tgt_lang,
        )
        synthesis = await asyncio.to_thread(
            self.tts.synthesize,
            translation.translated_text,
            self.config.tts_lang,
        )
        e2e = (time.perf_counter() - t0) * 1000 + transcript.latency_ms
        event = PipelineEvent(
            transcript=transcript,
            translation=translation,
            synthesis=synthesis,
            e2e_latency_ms=e2e,
            asr_latency_ms=transcript.latency_ms,
            mt_latency_ms=translation.latency_ms,
            tts_latency_ms=synthesis.latency_ms,
            target_lang=self.config.tgt_lang,
            listener_id=self.config.listener_id,
        )
        if self.latency_logger:
            await asyncio.to_thread(self.latency_logger.log_event, event)

        logger.info(
            "[fanout:%s/%s] e2e=%.0fms mt=%.0f tts=%.0f | %r → %r",
            self.config.listener_id,
            self.config.label or self.config.tgt_lang,
            e2e,
            translation.latency_ms,
            synthesis.latency_ms,
            transcript.text[:50],
            translation.translated_text[:50],
        )
        return event


class FanoutRelay:
    """One ASR stream fan-out to N listener workers."""

    def __init__(
        self,
        asr: StreamingASR,
        segmenter: Segmenter,
        listeners: Sequence[ListenerWorker],
    ) -> None:
        self.asr = asr
        self.segmenter = segmenter
        self.listeners = list(listeners)
        self.asr_transcripts: List[TranscriptChunk] = []
        self.asr_wall_ms: float = 0.0

    async def start(self) -> None:
        for lis in self.listeners:
            await lis.start()

    async def stop(self) -> None:
        for lis in self.listeners:
            await lis.stop()

    async def _broadcast(self, transcript: TranscriptChunk) -> None:
        # Concurrent submit — workers process in parallel via asyncio tasks
        await asyncio.gather(*[lis.submit(transcript) for lis in self.listeners])

    async def push_audio(self, frame: np.ndarray) -> List[TranscriptChunk]:
        segments = self.segmenter.push(frame)
        transcripts: List[TranscriptChunk] = []
        for seg in segments:
            t0 = time.perf_counter()
            tr = await asyncio.to_thread(self.asr.transcribe_segment, seg)
            self.asr_wall_ms += (time.perf_counter() - t0) * 1000
            if tr.text.strip():
                transcripts.append(tr)
                self.asr_transcripts.append(tr)
                await self._broadcast(tr)
        return transcripts

    async def flush(self) -> Optional[TranscriptChunk]:
        seg = self.segmenter.flush()
        if seg is None:
            return None
        t0 = time.perf_counter()
        tr = await asyncio.to_thread(self.asr.transcribe_segment, seg)
        self.asr_wall_ms += (time.perf_counter() - t0) * 1000
        if tr.text.strip():
            self.asr_transcripts.append(tr)
            await self._broadcast(tr)
            return tr
        return None

    async def process_file(self, path: str | Path) -> Dict[str, ListenerResult]:
        import soundfile as sf

        audio, sr = sf.read(str(path), dtype="float32", always_2d=False)
        if audio.ndim > 1:
            audio = audio.mean(axis=-1)
        if sr != self.segmenter.sample_rate:
            duration = len(audio) / sr
            n_out = int(duration * self.segmenter.sample_rate)
            x_old = np.linspace(0, 1, num=len(audio), endpoint=False)
            x_new = np.linspace(0, 1, num=n_out, endpoint=False)
            audio = np.interp(x_new, x_old, audio).astype(np.float32)

        self.segmenter.reset()
        self.asr_transcripts.clear()
        self.asr_wall_ms = 0.0
        for lis in self.listeners:
            lis.events.clear()
            lis.active_ms = 0.0

        await self.start()
        chunk = self.segmenter.chunk_samples
        for i in range(0, len(audio), chunk):
            frame = audio[i : i + chunk]
            if len(frame) < chunk:
                frame = np.pad(frame, (0, chunk - len(frame)))
            await self.push_audio(frame)
        await self.flush()
        # Drain workers (MT+TTS may still be running)
        for _ in range(200):
            if all(lis.queue.empty() for lis in self.listeners):
                break
            await asyncio.sleep(0.05)
        await asyncio.sleep(0.1)
        await self.stop()

        return {
            lis.config.listener_id: ListenerResult(
                listener_id=lis.config.listener_id,
                label=lis.config.label,
                tgt_lang=lis.config.tgt_lang,
                events=list(lis.events),
            )
            for lis in self.listeners
        }

    async def process_mic(self, duration_s: float = 30.0) -> Dict[str, ListenerResult]:
        from asr.stream import mic_frames

        await self.start()
        t_end = time.time() + duration_s
        try:
            for frame in mic_frames(
                sample_rate=self.segmenter.sample_rate,
                chunk_ms=int(
                    1000 * self.segmenter.chunk_samples / self.segmenter.sample_rate
                ),
            ):
                await self.push_audio(frame)
                if time.time() >= t_end:
                    break
                await asyncio.sleep(0)
        finally:
            await self.flush()
            await asyncio.sleep(0.2)
            await self.stop()

        return {
            lis.config.listener_id: ListenerResult(
                listener_id=lis.config.listener_id,
                label=lis.config.label,
                tgt_lang=lis.config.tgt_lang,
                events=list(lis.events),
            )
            for lis in self.listeners
        }

    def concurrency_stats(self) -> dict:
        """Compare sum of per-listener active time vs wall overlap (parallelism)."""
        active = {lis.config.listener_id: round(lis.active_ms, 1) for lis in self.listeners}
        sum_active = sum(lis.active_ms for lis in self.listeners)
        # Overlap window from first start to last finish
        starts = [lis.started_at for lis in self.listeners if lis.started_at]
        ends = [lis.finished_at for lis in self.listeners if lis.finished_at]
        wall = 0.0
        if starts and ends:
            wall = (max(ends) - min(starts)) * 1000
        speedup = (sum_active / wall) if wall > 0 else 0.0
        return {
            "listener_active_ms": active,
            "sum_listener_active_ms": round(sum_active, 1),
            "listener_span_wall_ms": round(wall, 1),
            "parallel_efficiency": round(speedup, 3),
            "note": (
                "parallel_efficiency ≈ sum(listener work) / wall span; "
                ">1.0 means concurrent overlap across listeners"
            ),
            "asr_wall_ms": round(self.asr_wall_ms, 1),
            "n_asr_segments": len(self.asr_transcripts),
        }


def build_fanout_from_config(cfg: dict, mock: bool = False) -> FanoutRelay:
    audio = cfg.get("audio", {})
    asr_cfg = cfg.get("asr", {})
    vad_cfg = cfg.get("vad", {})
    mt_cfg = cfg.get("mt", {})
    tts_cfg = cfg.get("tts", {})
    fan_cfg = cfg.get("fanout", {})
    eval_cfg = cfg.get("eval", {})

    sample_rate = int(audio.get("sample_rate", 16000))
    segmenter = Segmenter(
        sample_rate=sample_rate,
        chunk_ms=int(audio.get("chunk_ms", 32)),
        fixed_window_ms=int(audio.get("fixed_window_ms", 1000)),
        mode=vad_cfg.get("mode", "vad"),
        threshold=float(vad_cfg.get("threshold", 0.5)),
        min_speech_ms=int(vad_cfg.get("min_speech_ms", 250)),
        min_silence_ms=int(vad_cfg.get("min_silence_ms", 300)),
        speech_pad_ms=int(vad_cfg.get("speech_pad_ms", 100)),
        max_speech_ms=int(vad_cfg.get("max_speech_ms", 15000)),
    )

    asr = StreamingASR(
        model_size=asr_cfg.get("model_size", "tiny"),
        device=asr_cfg.get("device", "auto"),
        compute_type=asr_cfg.get("compute_type", "auto"),
        language=asr_cfg.get("language", "en"),
        beam_size=int(asr_cfg.get("beam_size", 1)),
        mock=mock,
    )

    latency_logger = LatencyLogger(eval_cfg.get("latency_csv", "eval/logs/latency.csv"))
    src_lang = mt_cfg.get("src_lang", "eng_Latn")
    default_mt = (
        "mock"
        if mock
        else mt_cfg.get("model_name", "Helsinki-NLP/opus-mt-en-hi")
    )

    targets = fan_cfg.get("targets") or [
        {
            "lang": "hin_Deva",
            "tts_lang": "hi",
            "label": "Hindi",
            "mt_model": "Helsinki-NLP/opus-mt-en-hi",
        },
        {
            "lang": "spa_Latn",
            "tts_lang": "es",
            "label": "Spanish",
            "mt_model": "Helsinki-NLP/opus-mt-en-es",
        },
    ]

    # Cache MT engines by model name (share weights when same model)
    mt_cache: Dict[str, IndicTrans2] = {}
    # Shared TTS engine (language selected per synthesize call)
    tts = create_tts(
        backend="mock" if mock else tts_cfg.get("backend", "edge"),
        model_name="mock" if mock else tts_cfg.get("model_name", "edge"),
        device=tts_cfg.get("device", "auto"),
        language=tts_cfg.get("language", "hi"),
        sample_rate=int(tts_cfg.get("sample_rate", 24000)),
        mock=mock,
    )

    workers: List[ListenerWorker] = []
    for i, t in enumerate(targets):
        model_name = t.get("mt_model") or default_mt
        if mock:
            model_name = "mock"
        if model_name not in mt_cache:
            mt_cache[model_name] = IndicTrans2(
                model_name=model_name,
                device=mt_cfg.get("device", "auto"),
                src_lang=src_lang,
                tgt_lang=t["lang"],
                max_length=int(mt_cfg.get("max_length", 128)),
                mock=mock or model_name == "mock",
            )
        cfg_l = ListenerConfig(
            listener_id=f"L{i}",
            tgt_lang=t["lang"],
            tts_lang=t.get("tts_lang", "hi"),
            label=t.get("label", t["lang"]),
            mt_model=model_name,
        )
        workers.append(
            ListenerWorker(
                config=cfg_l,
                mt=mt_cache[model_name],
                tts=tts,
                src_lang=src_lang,
                latency_logger=latency_logger,
            )
        )
        logger.info(
            "Listener %s → %s via %s tts=%s",
            cfg_l.listener_id,
            cfg_l.label,
            model_name,
            cfg_l.tts_lang,
        )

    return FanoutRelay(asr=asr, segmenter=segmenter, listeners=workers)


async def run_bench(cfg: dict, mock: bool, files: List[Path], save_audio: bool) -> dict:
    fanout = build_fanout_from_config(cfg, mock=mock)
    all_results: Dict[str, list] = {lis.config.listener_id: [] for lis in fanout.listeners}
    wall_times = []
    concurrency = []

    for path in files:
        logger.info("Fan-out bench file=%s", path.name)
        t0 = time.perf_counter()
        results = await fanout.process_file(path)
        wall_ms = (time.perf_counter() - t0) * 1000
        wall_times.append(wall_ms)
        stats = fanout.concurrency_stats()
        concurrency.append(stats)
        for lid, res in results.items():
            all_results[lid].append({"file": path.name, **res.summary()})
            if save_audio:
                out_dir = ROOT / "eval" / "logs" / "fanout_audio"
                out_dir.mkdir(parents=True, exist_ok=True)
                for i, ev in enumerate(res.events):
                    if ev.synthesis.samples.size:
                        p = out_dir / f"{path.stem}_{lid}_{i}.wav"
                        ev.synthesis.save(p)

    report = {
        "mock": mock,
        "n_files": len(files),
        "files": [f.name for f in files],
        "listeners": [
            {
                "id": lis.config.listener_id,
                "label": lis.config.label,
                "tgt_lang": lis.config.tgt_lang,
                "tts_lang": lis.config.tts_lang,
                "mt_model": lis.config.mt_model,
            }
            for lis in fanout.listeners
        ],
        "wall_ms_per_file": [round(w, 1) for w in wall_times],
        "wall_ms_mean": round(sum(wall_times) / max(len(wall_times), 1), 1),
        "concurrency": concurrency,
        "per_listener": all_results,
        "shared_asr": True,
        "architecture": "1 ASR stream → N asyncio MT+TTS consumers",
    }
    out = ROOT / "eval" / "logs" / "fanout_bench.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(report, indent=2, ensure_ascii=False), encoding="utf-8")
    print(json.dumps(report, indent=2, ensure_ascii=False))
    print(f"\nWrote {out}")
    return report


async def _amain(args) -> None:
    cfg = load_config(args.config)

    if args.bench:
        fixtures = sorted((ROOT / "eval" / "fixtures").glob("*.wav"))
        fixtures = [
            f
            for f in fixtures
            if f.name not in ("demo_tone.wav", "smoke.wav")
        ]
        if args.file:
            fixtures = [Path(args.file)]
        if not fixtures:
            raise SystemExit("No fixtures. Run: python scripts/make_speech_fixture.py")
        await run_bench(cfg, mock=args.mock, files=fixtures, save_audio=args.save_audio)
        return

    fanout = build_fanout_from_config(cfg, mock=args.mock)

    if args.file:
        path = Path(args.file)
    elif args.mic:
        path = None
    else:
        path = ROOT / "eval" / "fixtures" / "hello_thanks.wav"
        if not path.exists():
            path = ROOT / "eval" / "fixtures" / "pipeline_demo.wav"
        if not path.exists():
            path = ROOT / "eval" / "fixtures" / "demo_tone.wav"
            if not path.exists():
                raise SystemExit("No fixtures found")
            fanout.segmenter.mode = FlushMode.FIXED
            logger.info("Using fixed-window for tone fixture")

    t0 = time.perf_counter()
    if args.mic:
        results = await fanout.process_mic(duration_s=args.duration)
    else:
        results = await fanout.process_file(path)
    elapsed = (time.perf_counter() - t0) * 1000
    stats = fanout.concurrency_stats()

    print("\n=== Fan-out results ===")
    print(f"Wall time: {elapsed:.0f} ms | listeners: {len(results)}")
    print(f"Concurrency: {json.dumps(stats, indent=2)}")
    for lid, res in results.items():
        print(f"\n[{lid}] {res.label} ({res.tgt_lang}) — {len(res.events)} events")
        for i, ev in enumerate(res.events):
            print(
                f"  asr={ev.asr_latency_ms:.0f}ms mt={ev.mt_latency_ms:.0f}ms "
                f"tts={ev.tts_latency_ms:.0f}ms e2e={ev.e2e_latency_ms:.0f}ms"
            )
            print(f"  src: {ev.transcript.text}")
            print(f"  tgt: {ev.translation.translated_text}")
            if args.save_audio and ev.synthesis.samples.size:
                out = ROOT / "eval" / "logs" / "fanout_audio" / f"{lid}_{i}.wav"
                out.parent.mkdir(parents=True, exist_ok=True)
                ev.synthesis.save(out)
                print(f"  audio → {out}")

    # Persist single-run summary
    summary = {
        "wall_ms": round(elapsed, 1),
        "concurrency": stats,
        "listeners": {lid: res.summary() for lid, res in results.items()},
    }
    out = ROOT / "eval" / "logs" / "fanout_last.json"
    out.write_text(json.dumps(summary, indent=2, ensure_ascii=False), encoding="utf-8")
    print(f"\nWrote {out}")


def main(argv=None) -> None:
    parser = argparse.ArgumentParser(description="speech-relay fan-out demo")
    parser.add_argument("--config", default=str(ROOT / "configs" / "cpu.yaml"))
    parser.add_argument("--mock", action="store_true", help="Mock ASR/MT/TTS")
    parser.add_argument("--file", default=None, help="Input WAV path")
    parser.add_argument("--mic", action="store_true", help="Use microphone")
    parser.add_argument("--duration", type=float, default=15.0, help="Mic duration seconds")
    parser.add_argument("--bench", action="store_true", help="All fixtures + JSON report")
    parser.add_argument("--save-audio", action="store_true")
    parser.add_argument("-v", "--verbose", action="store_true")
    args = parser.parse_args(argv)

    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )
    asyncio.run(_amain(args))


if __name__ == "__main__":
    main()
