"""TTS audio cache tests — no network, fake provider injected into the manager."""
import asyncio
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))

from aquila.domain.prosody import Prosody  # noqa: E402
from aquila.infrastructure.tts import TTSManager  # noqa: E402
from aquila.infrastructure.tts.cache import AudioCache  # noqa: E402


class FakeTTS:
    content_type = "audio/mpeg"

    def __init__(self):
        self.calls = 0

    async def synthesize(self, text, voice="default", prosody=None):
        self.calls += 1
        return f"audio:{text}:{voice}".encode()

    async def get_voices(self):
        return []


def run(coro):
    return asyncio.run(coro)


class AudioCacheTests(unittest.TestCase):
    def test_key_varies_with_all_factors(self):
        base = AudioCache.make_key("edge", "v1", "hello", Prosody())
        self.assertNotEqual(base, AudioCache.make_key("azure", "v1", "hello", Prosody()))
        self.assertNotEqual(base, AudioCache.make_key("edge", "v2", "hello", Prosody()))
        self.assertNotEqual(base, AudioCache.make_key("edge", "v1", "hi", Prosody()))
        self.assertNotEqual(
            base, AudioCache.make_key("edge", "v1", "hello", Prosody(rate_pct=10))
        )
        # Credentials affect the key but the secret is never stored in it.
        cred_key = AudioCache.make_key(
            "edge", "v1", "hello", Prosody(), {"api_key": "s3cr3t"}
        )
        self.assertNotEqual(base, cred_key)
        self.assertNotIn("s3cr3t", cred_key)

    def test_lru_and_stats(self):
        cache = AudioCache(capacity=2, ttl_seconds=0)

        async def scenario():
            await cache.set("a", b"A")
            await cache.set("b", b"B")
            self.assertEqual(await cache.get("a"), b"A")  # promote a
            await cache.set("c", b"C")  # evicts b
            return await cache.get("b")

        self.assertIsNone(run(scenario()))
        s = cache.stats()
        self.assertEqual(s["size"], 2)
        self.assertEqual(s["hits"], 1)
        self.assertEqual(s["misses"], 1)
        self.assertAlmostEqual(s["hit_rate"], 0.5, places=3)

    def test_ttl_expiry(self):
        # ttl=0 means "never expire"; use a real TTL and backdate the timestamp.
        import time
        cache = AudioCache(capacity=4, ttl_seconds=60)

        async def scenario():
            await cache.set("a", b"A")
            stored_at, audio = cache._data["a"]
            cache._data["a"] = (stored_at - 120, audio)  # older than TTL
            return await cache.get("a")

        self.assertIsNone(run(scenario()))

    def test_empty_audio_not_cached(self):
        cache = AudioCache()
        run(cache.set("a", b""))
        self.assertEqual(len(cache), 0)

    def test_clear_resets(self):
        cache = AudioCache()

        async def scenario():
            await cache.set("a", b"A")
            await cache.get("a")
            await cache.clear()
            self.assertEqual(len(cache), 0)
            self.assertEqual(cache.stats()["hits"], 0)

        run(scenario())


class TTSManagerCacheTests(unittest.TestCase):
    def setUp(self):
        self.manager = TTSManager(cache=AudioCache())
        self.fake = FakeTTS()
        self.manager.providers["edge"] = self.fake

    def test_second_call_is_cache_hit(self):
        async def scenario():
            a, s1 = await self.manager.synthesize_with_status("你好", "v1", provider_name="edge")
            b, s2 = await self.manager.synthesize_with_status("你好", "v1", provider_name="edge")
            return a, s1, b, s2

        a, s1, b, s2 = run(scenario())
        self.assertEqual(s1, "miss")
        self.assertEqual(s2, "hit")
        self.assertEqual(a, b)
        self.assertEqual(self.fake.calls, 1)

    def test_prosody_changes_cache_key(self):
        async def scenario():
            await self.manager.synthesize_with_status(
                "你好", "v1", provider_name="edge", prosody=Prosody(rate_pct=10)
            )
            await self.manager.synthesize_with_status(
                "你好", "v1", provider_name="edge", prosody=Prosody(rate_pct=-10)
            )

        run(scenario())
        self.assertEqual(self.fake.calls, 2)

    def test_webspeech_bypasses_cache(self):
        async def scenario():
            return await self.manager.synthesize_with_status("你好", provider_name="webspeech")

        audio, status = run(scenario())
        self.assertEqual(audio, b"")
        self.assertEqual(status, "bypass")
        self.assertEqual(len(self.manager.cache), 0)

    def test_synthesize_backward_compatible(self):
        audio = run(self.manager.synthesize("你好", provider_name="edge"))
        self.assertTrue(audio)

    def test_disabled_cache(self):
        manager = TTSManager(cache=None)
        fake = FakeTTS()
        manager.providers["edge"] = fake

        async def scenario():
            await manager.synthesize_with_status("x", provider_name="edge")
            return await manager.synthesize_with_status("x", provider_name="edge")

        status = run(scenario())[1]
        self.assertEqual(status, "miss")
        self.assertEqual(fake.calls, 2)


if __name__ == "__main__":
    unittest.main()
