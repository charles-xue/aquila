"""Offline smoke tests — no model downloads required."""

from __future__ import annotations

import asyncio
import sys
from pathlib import Path

import numpy as np
import pytest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))


def test_vad_fixed_window_emits():
    from asr.vad import Segmenter

    seg = Segmenter(sample_rate=16000, chunk_ms=30, fixed_window_ms=90, mode="fixed")
    frame = np.zeros(int(16000 * 0.03), dtype=np.float32)
    out = []
    for _ in range(5):
        out.extend(seg.push(frame))
    assert len(out) >= 1
    assert out[0].flush_mode == "fixed"


def test_vad_speech_flush():
    from asr.vad import Segmenter

    frame_n = 512  # Silero window @ 16 kHz
    seg = Segmenter(
        sample_rate=16000,
        chunk_ms=32,
        mode="vad",
        min_speech_ms=60,
        min_silence_ms=90,
        threshold=0.5,
    )
    speech = (0.3 * np.sin(2 * np.pi * 200 * np.arange(frame_n) / 16000)).astype(
        np.float32
    )
    silence = np.zeros(frame_n, dtype=np.float32)
    out = []
    for _ in range(10):
        out.extend(seg.push(speech))
    for _ in range(20):
        out.extend(seg.push(silence))
    final = seg.flush()
    # Must not crash; either VAD flushed or eos retained speech
    assert isinstance(out, list)
    assert final is None or final.num_samples > 0


def test_mock_asr_mt_tts_pipeline():
    from asr.stream import StreamingASR
    from asr.vad import AudioSegment
    from translate.indictrans2 import IndicTrans2
    from tts.synth import create_tts

    asr = StreamingASR(mock=True)
    mt = IndicTrans2(mock=True, tgt_lang="hin_Deva")
    tts = create_tts(backend="mock")

    audio = (0.2 * np.sin(2 * np.pi * 180 * np.arange(16000) / 16000)).astype(np.float32)
    seg = AudioSegment(
        samples=audio,
        sample_rate=16000,
        start_ms=0,
        end_ms=1000,
        flush_mode="vad",
        reason="test",
    )
    tr = asr.transcribe_segment(seg)
    assert tr.text
    assert tr.latency_ms >= 0

    translation = mt.translate("hello thank you")
    assert translation.translated_text
    assert "नमस्ते" in translation.translated_text or "hin_Deva" in translation.translated_text

    synth = tts.synthesize(translation.translated_text, language="hi")
    assert synth.samples.size > 0
    assert synth.sample_rate > 0


def test_async_pipeline_mock():
    from pipeline.relay import build_pipeline_from_config, load_config

    cfg = load_config(ROOT / "configs" / "default.yaml")
    pipe = build_pipeline_from_config(cfg, mock=True, listener_id="test")

    async def run():
        frame_n = 512
        t = np.arange(int(16000 * 0.5)) / 16000
        burst = (0.25 * np.sin(2 * np.pi * 160 * t)).astype(np.float32)
        events = []
        for i in range(0, len(burst), frame_n):
            frame = burst[i : i + frame_n]
            if len(frame) < frame_n:
                frame = np.pad(frame, (0, frame_n - len(frame)))
            events.extend(await pipe.push_audio(frame))
        silence = np.zeros(frame_n, dtype=np.float32)
        for _ in range(30):
            events.extend(await pipe.push_audio(silence))
        final = await pipe.flush()
        if final:
            events.append(final)
        return events

    events = asyncio.run(run())
    # With mock ASR, any flushed segment with energy should produce text
    assert isinstance(events, list)


def test_fanout_two_listeners():
    from fanout.multi_listener import build_fanout_from_config
    from pipeline.relay import load_config

    cfg = load_config(ROOT / "configs" / "default.yaml")
    fan = build_fanout_from_config(cfg, mock=True)
    assert len(fan.listeners) >= 2

    # short tone file
    import soundfile as sf

    path = ROOT / "eval" / "fixtures" / "smoke.wav"
    path.parent.mkdir(parents=True, exist_ok=True)
    sr = 16000
    t = np.linspace(0, 1.5, int(sr * 1.5), endpoint=False)
    audio = (0.2 * np.sin(2 * np.pi * 170 * t)).astype(np.float32)
    audio[int(0.7 * sr) : int(0.95 * sr)] = 0
    sf.write(str(path), audio, sr)

    results = asyncio.run(fan.process_file(path))
    assert len(results) >= 2
    langs = {r.tgt_lang for r in results.values()}
    assert "hin_Deva" in langs


def test_wer_helpers():
    from eval.wer_cer import compute_cer, compute_wer, normalize_text

    assert normalize_text("Hello, World!") == "hello world"
    assert compute_wer(["hello world"], ["hello world"]) == 0.0
    assert compute_cer(["abc"], ["abc"]) == 0.0
    assert compute_wer(["a b c"], ["a x c"]) > 0


def test_onnx_export_smoke(tmp_path):
    pytest.importorskip("torch")
    pytest.importorskip("onnx")
    pytest.importorskip("onnxruntime")
    from serving.export_onnx import run_export

    report = run_export(
        tmp_path,
        models=["asr"],
        quantize="int8",
        try_real=False,
        size="small",
        stage_triton_repo=False,
    )
    assert "asr" in report["variants"]
    assert "fp32" in report["variants"]["asr"]["bench"]
