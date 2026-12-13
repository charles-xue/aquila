"""Prometheus exposition format tests."""
import os
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))

from aquila.infrastructure.metrics import MetricsCollector  # noqa: E402


class PrometheusTests(unittest.TestCase):
    def test_contains_core_metrics_with_types(self):
        m = MetricsCollector()
        m.record_call("edge", 12.0, True, chars_in=8, kind="tts")
        m.record_cache(True)
        text = m.prometheus()
        self.assertIn("# HELP aquila_requests_total", text)
        self.assertIn("# TYPE aquila_requests_total counter", text)
        self.assertIn("aquila_requests_total 1", text)
        self.assertIn("aquila_cache_hits_total 1", text)
        self.assertIn('aquila_provider_calls_total{provider="edge"} 1', text)
        self.assertIn("aquila_estimated_cost_cny 0.0", text)
        self.assertTrue(text.endswith("\n"))

    def test_label_escaping(self):
        m = MetricsCollector()
        m.record_call('prov"\\x', 1.0, True)
        text = m.prometheus()
        self.assertIn('provider="prov\\"\\\\x"', text)

    def test_priced_provider_cost_is_emitted(self):
        prev = os.environ.get("AQUILA_PRICING_JSON")
        os.environ["AQUILA_PRICING_JSON"] = '{"doubao":{"input":1.0,"output":2.0}}'
        try:
            m = MetricsCollector()
            m.record_call("doubao", 1.0, True, chars_in=1_000_000, chars_out=0)
            self.assertIn("aquila_provider_cost_cny{provider=\"doubao\"} 1.0", m.prometheus())
        finally:
            if prev is None:
                os.environ.pop("AQUILA_PRICING_JSON", None)
            else:
                os.environ["AQUILA_PRICING_JSON"] = prev


if __name__ == "__main__":
    unittest.main()
