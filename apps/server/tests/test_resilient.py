"""Tests for the resilient translation decorator (no network)."""
import asyncio
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))

from aquila.domain.translator import BaseTranslator  # noqa: E402
from aquila.infrastructure.translators.resilient import (  # noqa: E402
    ResilientTranslator, TranslationCache,
)


class FakeTranslator(BaseTranslator):
    def __init__(self, fail_times: int = 0):
        self.calls = 0
        self.fail_times = fail_times

    async def translate(self, text, source_lang, target_lang):
        self.calls += 1
        if self.calls <= self.fail_times:
            raise RuntimeError("transient")
        return f"T({text})"

    async def translate_stream(self, text_stream, source_lang, target_lang):
        async for c in text_stream:
            yield await self.translate(c, source_lang, target_lang)

    async def get_languages(self):
        return []


class CacheTests(unittest.TestCase):
    def test_ttl_expiry(self):
        async def run():
            c = TranslationCache(ttl_seconds=0.01)
            await c.set("k", "v")
            self.assertEqual(await c.get("k"), "v")
            await asyncio.sleep(0.03)
            self.assertIsNone(await c.get("k"))
        asyncio.run(run())

    def test_lru_eviction(self):
        async def run():
            c = TranslationCache(capacity=2, ttl_seconds=0)
            await c.set("a", "1")
            await c.set("b", "2")
            await c.get("a")          # promote a, b is now LRU
            await c.set("c", "3")     # evicts b
            self.assertIsNone(await c.get("b"))
            self.assertEqual(await c.get("a"), "1")
            self.assertEqual(await c.get("c"), "3")
        asyncio.run(run())

    def test_key_is_lang_and_salt_aware(self):
        a = TranslationCache.make_key("hi", "en", "zh", "A")
        b = TranslationCache.make_key("hi", "en", "zh", "B")
        c = TranslationCache.make_key("hi", "en", "ja", "A")
        self.assertEqual(len({a, b, c}), 3)


class ResilientTests(unittest.TestCase):
    def test_cache_avoids_second_call(self):
        async def run():
            fake = FakeTranslator()
            r = ResilientTranslator(fake)
            self.assertEqual(await r.translate("hello", "en", "zh"), "T(hello)")
            self.assertEqual(await r.translate("hello", "en", "zh"), "T(hello)")
            self.assertEqual(fake.calls, 1)
        asyncio.run(run())

    def test_retry_then_success(self):
        async def run():
            fake = FakeTranslator(fail_times=2)
            r = ResilientTranslator(fake, retries=3)
            self.assertEqual(await r.translate("x", "en", "zh"), "T(x)")
            self.assertEqual(fake.calls, 3)
        asyncio.run(run())

    def test_graceful_degrade_echoes_input(self):
        async def run():
            fake = FakeTranslator(fail_times=99)
            r = ResilientTranslator(fake, retries=1)
            self.assertEqual(await r.translate("fallback", "en", "zh"), "fallback")
        asyncio.run(run())

    def test_empty_input_short_circuits(self):
        async def run():
            fake = FakeTranslator()
            r = ResilientTranslator(fake)
            self.assertEqual(await r.translate("  ", "en", "zh"), "")
            self.assertEqual(fake.calls, 0)
        asyncio.run(run())

    def test_concurrency_cap(self):
        async def run():
            class Slow(FakeTranslator):
                def __init__(self):
                    super().__init__()
                    self.active = 0
                    self.peak = 0

                async def translate(self, text, s, t):
                    self.active += 1
                    self.peak = max(self.peak, self.active)
                    await asyncio.sleep(0.02)
                    self.active -= 1
                    return "ok"

            slow = Slow()
            r = ResilientTranslator(slow, max_concurrency=2, cache=TranslationCache(ttl_seconds=0))
            await asyncio.gather(*[
                r.translate(f"t{i}", "en", "zh") for i in range(6)
            ])
            self.assertLessEqual(slow.peak, 2)
        asyncio.run(run())


if __name__ == "__main__":
    unittest.main(verbosity=2)
