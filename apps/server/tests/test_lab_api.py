"""Smoke tests for the interpretation lab REST endpoints (httpx, no network)."""
import asyncio
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))
sys.path.insert(0, str(ROOT / "apps" / "server"))

import httpx  # noqa: E402

from aquila_api import app as app_module  # noqa: E402


class LabApiTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.client = httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app_module.app),
            base_url="http://test",
        )

    @classmethod
    def tearDownClass(cls):
        asyncio.run(cls.client.aclose())

    def req(self, method, url, **kwargs):
        return asyncio.run(self.client.request(method, url, **kwargs))

    def test_all_endpoints(self):
        cases = [
            ("/lab/tm", {"source": "请签署这份新合同", "memory": [
                {"source": "请签署这份合同", "target": "Please sign this contract"}]}, "hits"),
            ("/lab/roundtrip", {"source": "你好", "translated": "hello", "back_translated": "你好"}, "score"),
            ("/lab/batch-plan", {"files": ["a.wav", "b.wav", "c.wav"], "concurrency": 2}, "waves"),
            ("/lab/voice-print", {"speakers": ["张三", "李四"]}, "bindings"),
            ("/lab/minutes", {"turns": [{"speaker": "A", "text": "我们决定采用方案一"},
                                         {"speaker": "B", "text": "请张三下周提交报告"}]}, "actions"),
            ("/lab/latency", {"stages": {"asr": 100, "translate": 200, "tts": 50}}, "bottleneck"),
            ("/lab/offline-asr", {"installed": True, "model": "small"}, "ready"),
        ]
        for path, body, key in cases:
            res = self.req("POST", path, json=body)
            self.assertEqual(res.status_code, 200, f"{path}: {res.text}")
            self.assertIn(key, res.json(), f"{path}: {res.text}")

    def test_domain_packs(self):
        res = self.req("GET", "/lab/domain-packs")
        self.assertEqual(res.status_code, 200)
        self.assertGreaterEqual(len(res.json()["packs"]), 4)
        res = self.req("GET", "/lab/domain-pack/medical")
        self.assertEqual(res.status_code, 200)
        self.assertIn("glossary", res.json())


if __name__ == "__main__":
    unittest.main()
