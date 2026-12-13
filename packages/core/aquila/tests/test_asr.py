import asyncio
import struct
import unittest

from aquila.domain.asr import Transcript
from aquila.infrastructure.asr import (
    NoopASR, FasterWhisperASR, SherpaOnnxStreamingASR, ASRManager, pcm16_to_float32,
)


class TranscriptTests(unittest.TestCase):
    def test_to_dict(self):
        t = Transcript("hello", "en", 0.95, 120.0, [{"text": "hello"}])
        d = t.to_dict()
        self.assertEqual(d["text"], "hello")
        self.assertEqual(d["confidence"], 0.95)
        self.assertEqual(d["segments"][0]["text"], "hello")


class NoopAsrTests(unittest.TestCase):
    def test_not_available(self):
        a = NoopASR()
        self.assertFalse(a.available())
        self.assertFalse(a.capability()["available"])
        self.assertEqual(a.capability()["fallback"], "client-side STT")

    def test_transcribe_raises_clearly(self):
        async def run():
            with self.assertRaises(RuntimeError) as ctx:
                await NoopASR().transcribe(b"")
            self.assertIn("client-side STT", str(ctx.exception))
        asyncio.run(run())


class PcmConvertTests(unittest.TestCase):
    def test_silence_is_zero(self):
        audio = struct.pack("<10h", *([0] * 10))
        out = pcm16_to_float32(audio)
        self.assertEqual(len(out), 10)
        self.assertTrue(all(float(x) == 0.0 for x in out))

    def test_max_amplitude(self):
        audio = struct.pack("<2h", 32767, -32768)
        out = pcm16_to_float32(audio)
        self.assertAlmostEqual(float(out[0]), 32767 / 32768, places=4)
        self.assertAlmostEqual(float(out[1]), -1.0, places=4)

    def test_empty(self):
        self.assertEqual(len(pcm16_to_float32(b"")), 0)


class FasterWhisperTests(unittest.TestCase):
    def test_capability_without_dependency(self):
        # In the demo env faster-whisper is not installed; capability must
        # still be a clean dict rather than raising.
        a = FasterWhisperASR(model_size="small")
        cap = a.capability()
        self.assertEqual(cap["name"], "faster-whisper")
        self.assertEqual(cap["model"], "small")
        self.assertIsInstance(cap["available"], bool)

    def test_available_matches_import(self):
        a = FasterWhisperASR()
        self.assertEqual(a.available(), a.capability()["available"])

    def test_defaults_and_language_normalization(self):
        a = FasterWhisperASR(model_size="tiny")
        self.assertEqual(a.beam_size, 1)
        self.assertEqual(a.capability()["beam_size"], 1)
        self.assertIsNone(FasterWhisperASR._normalize_language("auto"))
        self.assertIsNone(FasterWhisperASR._normalize_language(""))
        self.assertEqual(FasterWhisperASR._normalize_language("th-TH"), "th")
        self.assertEqual(FasterWhisperASR._normalize_language("zh-CN"), "zh")


class AsrManagerTests(unittest.TestCase):
    def test_default_none(self):
        m = ASRManager()
        self.assertEqual(m.capability()["configured"], "none")
        self.assertFalse(m.capability()["available"])

    def test_faster_whisper_configured(self):
        m = ASRManager("faster-whisper", model_size="tiny")
        self.assertEqual(m.capability()["configured"], "faster-whisper")
        self.assertEqual(m.capability()["model"], "tiny")

    def test_unknown_engine_falls_back(self):
        m = ASRManager("bogus")
        self.assertEqual(m.capability()["configured"], "bogus")
        self.assertFalse(m.capability()["available"])
        self.assertIsInstance(m.provider, NoopASR)

    def test_transcribe_unavailable_raises(self):
        async def run():
            with self.assertRaises(RuntimeError):
                await ASRManager("none").transcribe(b"")
        asyncio.run(run())

    def test_sherpa_onnx_capability_shape(self):
        s = SherpaOnnxStreamingASR()
        cap = s.capability()
        self.assertEqual(cap["name"], "sherpa-onnx")
        self.assertTrue(cap["streaming"])
        self.assertIn("zh", cap["supported_languages"])
        self.assertIn("en", cap["supported_languages"])


if __name__ == "__main__":
    unittest.main()
