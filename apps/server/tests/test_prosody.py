"""Unit tests for TTS prosody controls (rate/volume/pitch).

Pure-domain parsing plus an injected fake Communicate — no network/audio needed.
"""
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))

from aquila.domain.prosody import Prosody  # noqa: E402
from aquila.infrastructure.tts.edge import EdgeTTS  # noqa: E402
from aquila.infrastructure.tts import TTSManager  # noqa: E402


class ProsodyValueObjectTests(unittest.TestCase):
    def test_defaults_are_zero_and_flagged_default(self):
        p = Prosody.from_request(None)
        self.assertTrue(p.is_default)
        self.assertEqual(p.to_edge_kwargs(), {"rate": "+0%", "volume": "+0%", "pitch": "+0Hz"})

    def test_parses_signed_values_into_edge_format(self):
        p = Prosody.from_request({"rate": 25, "volume": -10, "pitch": -50})
        self.assertFalse(p.is_default)
        self.assertEqual(p.to_edge_kwargs(), {"rate": "+25%", "volume": "-10%", "pitch": "-50Hz"})

    def test_clamps_out_of_range(self):
        p = Prosody.from_request({"rate": 999, "volume": -999, "pitch": 9999})
        self.assertEqual(p.rate_pct, 100)
        self.assertEqual(p.volume_pct, -100)
        self.assertEqual(p.pitch_hz, 400)

    def test_ignores_garbage_and_bool(self):
        p = Prosody.from_request({"rate": "fast", "volume": True, "pitch": "12.7"})
        self.assertEqual(p.rate_pct, 0)
        self.assertEqual(p.volume_pct, 0)
        self.assertEqual(p.pitch_hz, 12)  # "12.7" -> float -> int

    def test_bad_container_type_is_default(self):
        for bad in ("x", 42, [], True):
            self.assertTrue(Prosody.from_request(bad).is_default)


class FakeCommunicate:
    last_kwargs = None

    def __init__(self, text, voice, **kwargs):
        FakeCommunicate.last_kwargs = kwargs
        self._text = text

    async def stream(self):
        yield {"type": "audio", "data": b"MP3"}


class EdgeProsodyWiringTests(unittest.TestCase):
    def test_edge_forwards_prosody_kwargs(self):
        edge = EdgeTTS()
        edge._communicate_cls = FakeCommunicate
        import asyncio
        audio = asyncio.run(edge.synthesize(
            "hi", "zh-CN-XiaoxiaoNeural",
            prosody=Prosody(rate_pct=30, volume_pct=0, pitch_hz=-20),
        ))
        self.assertEqual(audio, b"MP3")
        self.assertEqual(FakeCommunicate.last_kwargs, {"rate": "+30%", "volume": "+0%", "pitch": "-20Hz"})

    def test_edge_without_prosody_uses_defaults(self):
        edge = EdgeTTS()
        edge._communicate_cls = FakeCommunicate
        import asyncio
        asyncio.run(edge.synthesize("hi", "zh-CN-XiaoxiaoNeural"))
        self.assertEqual(FakeCommunicate.last_kwargs, {"rate": "+0%", "volume": "+0%", "pitch": "+0Hz"})


class ManagerCompatibilityTests(unittest.TestCase):
    def test_manager_forwards_prosody_to_edge_only(self):
        manager = TTSManager()
        captured = {}

        async def edge_synth(text, voice, prosody=None):
            captured["prosody"] = prosody
            return b"audio"

        # Replace the edge provider with a stub that accepts prosody.
        manager.providers["edge"] = _StubProsodyTTS(edge_synth)
        p = Prosody(rate_pct=10)
        import asyncio
        out = asyncio.run(manager.synthesize("hi", "voice", provider_name="edge", prosody=p))
        self.assertEqual(out, b"audio")
        self.assertIs(captured["prosody"], p)

    def test_manager_legacy_provider_without_prosody_still_works(self):
        manager = TTSManager()

        async def legacy_synth(text, voice):
            return b"legacy"

        manager.providers["edge"] = _StubLegacyTTS(legacy_synth)
        import asyncio
        out = asyncio.run(manager.synthesize(
            "hi", "voice", provider_name="edge",
            prosody=Prosody(rate_pct=10),  # must be ignored, not crash
        ))
        self.assertEqual(out, b"legacy")


class _StubProsodyTTS:
    content_type = "audio/mpeg"

    def __init__(self, fn):
        self._fn = fn

    async def synthesize(self, text, voice="default", prosody=None):
        return await self._fn(text, voice, prosody)

    async def get_voices(self):
        return []


class _StubLegacyTTS:
    content_type = "audio/mpeg"

    def __init__(self, fn):
        self._fn = fn

    async def synthesize(self, text, voice="default"):
        return await self._fn(text, voice)

    async def get_voices(self):
        return []


if __name__ == "__main__":
    unittest.main()
