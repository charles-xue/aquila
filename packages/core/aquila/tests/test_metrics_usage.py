"""Usage accounting and configurable cost estimation tests."""
import os
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))

from aquila.infrastructure.metrics import MetricsCollector  # noqa: E402


class UsageTests(unittest.TestCase):
    def test_records_chars_and_kinds(self):
        m = MetricsCollector()
        m.record_call("mymemory", 12.0, True, chars_in=10, chars_out=8, kind="translate")
        m.record_call("edge", 30.0, True, chars_in=8, kind="tts")
        s = m.snapshot()
        self.assertEqual(s["usage"]["chars_in"], 18)
        self.assertEqual(s["usage"]["chars_out"], 8)
        self.assertEqual(s["usage"]["chars_total"], 26)
        self.assertEqual(s["providers"]["mymemory"]["kinds"], {"translate": 1})
        self.assertEqual(s["providers"]["edge"]["kinds"], {"tts": 1})

    def test_unknown_provider_is_free(self):
        m = MetricsCollector()
        m.record_call("mymemory", 1.0, True, chars_in=1_000_000, chars_out=1_000_000)
        s = m.snapshot()
        self.assertEqual(s["usage"]["estimated_cost_cny"], 0.0)
        self.assertFalse(s["usage"]["pricing_configured"])
        self.assertFalse(s["providers"]["mymemory"]["priced"])

    def test_cost_with_configured_pricing(self):
        prev = os.environ.get("AQUILA_PRICING_JSON")
        os.environ["AQUILA_PRICING_JSON"] = (
            '{"doubao": {"input": 2.0, "output": 5.0}}'
        )
        try:
            m = MetricsCollector()
            m.record_call("doubao", 1.0, True, chars_in=1_000_000, chars_out=500_000)
            s = m.snapshot()
            # 1M*2 + 0.5M*5 = 4.5 CNY
            self.assertAlmostEqual(s["usage"]["estimated_cost_cny"], 4.5, places=5)
            self.assertTrue(s["usage"]["pricing_configured"])
            self.assertTrue(s["providers"]["doubao"]["priced"])
        finally:
            if prev is None:
                os.environ.pop("AQUILA_PRICING_JSON", None)
            else:
                os.environ["AQUILA_PRICING_JSON"] = prev

    def test_invalid_pricing_json_is_ignored(self):
        prev = os.environ.get("AQUILA_PRICING_JSON")
        os.environ["AQUILA_PRICING_JSON"] = "not-json"
        try:
            m = MetricsCollector()
            m.record_call("x", 1.0, True, chars_in=10)
            self.assertFalse(m.snapshot()["usage"]["pricing_configured"])
        finally:
            if prev is None:
                os.environ.pop("AQUILA_PRICING_JSON", None)
            else:
                os.environ["AQUILA_PRICING_JSON"] = prev

    def test_backward_compatible_snapshot(self):
        m = MetricsCollector()
        m.record_call("x", 5.0, True)
        s = m.snapshot()
        for key in ("requests", "failures", "failure_rate", "avg_latency_ms", "cache", "providers"):
            self.assertIn(key, s)


if __name__ == "__main__":
    unittest.main()
