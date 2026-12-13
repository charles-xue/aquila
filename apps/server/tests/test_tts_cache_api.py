"""API tests for TTS audio caching: X-TTS-Cache header + cache stats/clear.

Uses the real aquila_api.app with its module-level tts_manager temporarily
swapped for one backed by a fake provider, so no network / audio is involved
and the parallel session's data files are never touched.
"""
import asyncio
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))
sys.path.insert(0, str(ROOT / "apps" / "server"))

import httpx  # noqa: E402

from aquila.infrastructure.tts import TTSManager  # noqa: E402
from aquila.infrastructure.tts.cache import AudioCache  # noqa: E402
from aquila_api import app as real_app  # noqa: E402


class FakeTTS:
    content_type = "audio/mpeg"

    async def synthesize(self, text, voice="default", prosody=None):
        return b"ID3-fake-audio"

    async def get_voices(self):
        return []


class TTSCacheApiTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.original = real_app.tts_manager
        cls.test_manager = TTSManager(cache=AudioCache())
        cls.test_manager.providers["edge"] = FakeTTS()
        real_app.tts_manager = cls.test_manager

    @classmethod
    def tearDownClass(cls):
        real_app.tts_manager = cls.original

    def setUp(self):
        async def clear():
            await self.test_manager.cache.clear()
        asyncio.run(clear())

    def call(self, method, path, *, json_body=None):
        async def run():
            transport = httpx.ASGITransport(app=real_app.app)
            async with httpx.AsyncClient(transport=transport, base_url="http://t") as c:
                return await c.request(method, path, json=json_body)
        return asyncio.run(run())

    def test_tts_cache_hit_header(self):
        body = {"text": "你好", "provider": "edge", "voice": "v1"}
        r1 = self.call("POST", "/tts", json_body=body)
        self.assertEqual(r1.status_code, 200)
        self.assertEqual(r1.headers.get("X-TTS-Cache"), "miss")
        r2 = self.call("POST", "/tts", json_body=body)
        self.assertEqual(r2.status_code, 200)
        self.assertEqual(r2.headers.get("X-TTS-Cache"), "hit")

    def test_cache_stats_includes_tts(self):
        self.call("POST", "/tts", json_body={"text": "x", "provider": "edge"})
        stats = self.call("GET", "/cache/stats").json()
        self.assertIn("tts", stats)
        self.assertGreaterEqual(stats["tts"]["size"], 1)

    def test_cache_clear_clears_tts(self):
        self.call("POST", "/tts", json_body={"text": "x", "provider": "edge"})
        self.assertGreaterEqual(self.call("GET", "/cache/stats").json()["tts"]["size"], 1)
        self.call("POST", "/cache/clear")
        self.assertEqual(self.call("GET", "/cache/stats").json()["tts"]["size"], 0)


if __name__ == "__main__":
    unittest.main()
