import asyncio
import unittest

from aquila.domain.fanout import (
    FanoutTarget, FanoutResult, fanout_translate,
    concurrency_stats, fanout_from_mapping,
)


def run(coro):
    return asyncio.run(coro)


class TargetTests(unittest.TestCase):
    def test_defaults_listener_id_to_lang(self):
        t = FanoutTarget("en")
        self.assertEqual(t.listener_id, "en")
        self.assertEqual(t.label, "")

    def test_explicit_id(self):
        t = FanoutTarget("zh", "listener-1", "张三")
        self.assertEqual(t.listener_id, "listener-1")

    def test_from_mapping(self):
        specs = [
            {"target_lang": "en", "id": "a", "label": "EN"},
            {"lang": "ja"},  # alternate key + default id
        ]
        targets = fanout_from_mapping(specs)
        self.assertEqual(targets[0].listener_id, "a")
        self.assertEqual(targets[1].target_lang, "ja")
        self.assertEqual(targets[1].listener_id, "ja")


class FanoutTests(unittest.TestCase):
    def test_sync_translate_all_ok(self):
        def translate(text, src, tgt):
            return f"[{tgt}]{text}"

        targets = [FanoutTarget("en"), FanoutTarget("ja"), FanoutTarget("fr")]
        results = run(fanout_translate("你好", targets, translate, "zh"))
        self.assertEqual(len(results), 3)
        self.assertTrue(all(r.ok for r in results))
        self.assertIn("[en]你好", [r.text for r in results])
        self.assertIn("[ja]你好", [r.text for r in results])

    def test_async_translate(self):
        async def translate(text, src, tgt):
            await asyncio.sleep(0)
            return tgt

        results = run(fanout_translate("hi", [FanoutTarget("de")], translate))
        self.assertEqual(results[0].text, "de")

    def test_failure_isolated(self):
        def translate(text, src, tgt):
            if tgt == "bad":
                raise RuntimeError("upstream down")
            return f"ok-{tgt}"

        targets = [FanoutTarget("en"), FanoutTarget("bad"), FanoutTarget("fr")]
        results = run(fanout_translate("x", targets, translate))
        by_id = {r.listener_id: r for r in results}
        self.assertTrue(by_id["en"].ok)
        self.assertFalse(by_id["bad"].ok)
        self.assertIn("RuntimeError", by_id["bad"].error)
        self.assertTrue(by_id["fr"].ok)

    def test_empty_targets(self):
        self.assertEqual(run(fanout_translate("x", [], lambda *a: "")), [])

    def test_clock_injection_for_latency(self):
        ticks = iter([0.0, 0.05, 1.0, 1.1])

        def translate(text, src, tgt):
            return tgt

        results = run(fanout_translate(
            "x", [FanoutTarget("en")], translate, clock=lambda: next(ticks)
        ))
        self.assertEqual(results[0].latency_ms, 50.0)


class StatsTests(unittest.TestCase):
    def test_parallel_efficiency(self):
        results = [
            FanoutResult("en", "en", "hi", latency_ms=100),
            FanoutResult("ja", "ja", "こんにちは", latency_ms=100),
        ]
        stats = concurrency_stats(results)
        self.assertEqual(stats["listener_count"], 2)
        self.assertEqual(stats["ok_count"], 2)
        self.assertEqual(stats["sum_listener_ms"], 200)
        self.assertEqual(stats["slowest_listener_ms"], 100)
        self.assertEqual(stats["parallel_efficiency"], 2.0)

    def test_failures_counted(self):
        results = [
            FanoutResult("en", "en", "hi"),
            FanoutResult("bad", "bad", error="boom"),
        ]
        stats = concurrency_stats(results)
        self.assertEqual(stats["ok_count"], 1)

    def test_empty(self):
        stats = concurrency_stats([])
        self.assertEqual(stats["parallel_efficiency"], 0.0)


if __name__ == "__main__":
    unittest.main()
