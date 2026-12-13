"""Unit tests for the pluggable Opus codec port and PyAV adapter."""
import sys
import unittest
from array import array
from pathlib import Path

ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / "packages" / "core"))

from aquila.domain.opus import BaseOpusCodec  # noqa: E402
from aquila.infrastructure.opus import (  # noqa: E402
    NoopOpusCodec, OpusManager, PyAvOpusCodec,
)


class OpusTests(unittest.TestCase):
    def test_noop_codec_is_explicitly_unavailable(self):
        codec = NoopOpusCodec()
        self.assertFalse(codec.available())
        cap = codec.capability()
        self.assertFalse(cap["available"])
        self.assertEqual(cap["fallback"], "pcm16")
        with self.assertRaises(RuntimeError):
            codec.decode(b"anything")
        with self.assertRaises(RuntimeError):
            codec.encode(b"anything")

    def test_pyav_roundtrip_at_16k(self):
        codec = PyAvOpusCodec()
        if not codec.available():
            self.skipTest("PyAV opus not installed in this environment")
        pcm = array("h", [3000] * 320).tobytes()  # 20 ms @16 kHz
        packet = codec.encode(pcm, sample_rate=16000)
        self.assertTrue(packet)
        self.assertLess(len(packet), len(pcm), "Opus should compress PCM16")
        decoded = codec.decode(packet, sample_rate=16000)
        self.assertLessEqual(abs(len(decoded) - len(pcm)), 32)
        cap = codec.capability()
        self.assertTrue(cap["available"])
        self.assertEqual(cap["internal_rate"], 48000)

    def test_pyav_encode_decode_empty(self):
        codec = PyAvOpusCodec()
        if not codec.available():
            self.skipTest("PyAV opus not installed")
        self.assertEqual(codec.encode(b"", sample_rate=16000), b"")
        self.assertEqual(codec.decode(b"", sample_rate=16000), b"")

    def test_manager_auto_selects_available_engine(self):
        manager = OpusManager("auto")
        cap = manager.capability()
        self.assertIn("configured", cap)
        self.assertEqual(cap["configured"], "auto")
        # Either a working PyAV engine or an explicit none -- never a crash.
        self.assertIsInstance(manager.provider, BaseOpusCodec)

    def test_manager_unknown_engine_falls_back_to_noop(self):
        manager = OpusManager("bogus")
        self.assertFalse(manager.available)
        self.assertEqual(manager.provider.name, "none")


if __name__ == "__main__":
    unittest.main()
