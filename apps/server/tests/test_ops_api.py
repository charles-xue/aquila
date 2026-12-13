"""Smoke tests for translation-operations REST endpoints (httpx, no network)."""
import asyncio
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))
sys.path.insert(0, str(ROOT / "apps" / "server"))

import httpx  # noqa: E402

from aquila_api.app import app  # noqa: E402


class OpsApiTests(unittest.TestCase):
    def setUp(self):
        self.client = httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="http://test"
        )

    def tearDown(self):
        asyncio.run(self.client.aclose())

    def _post(self, path, body):
        return asyncio.run(self.client.post(path, json=body))

    def test_ops_page(self):
        res = asyncio.run(self.client.get("/ops"))
        self.assertEqual(res.status_code, 200)
        self.assertIn("翻译运营", res.text)

    def test_baseline_and_regression(self):
        base = self._post_result("/ops/baseline", {"scores": {"c1": 0.8}})
        self.assertEqual(base["case_count"], 1)
        res = self._post("/ops/regression", {"baseline": base, "current": {"c1": 0.7}})
        self.assertEqual(res.status_code, 200)
        self.assertFalse(res.json()["healthy"])
        self.assertEqual(res.json()["regressions"][0]["case_id"], "c1")

    def _post_result(self, path, body):
        return asyncio.run(self.client.post(path, json=body)).json()

    def test_export_conversation(self):
        res = self._post("/ops/export-conversation", {
            "turns": [{"speaker": "A", "source": "你好", "translation": "Hello"}]
        })
        self.assertEqual(res.status_code, 200)
        self.assertEqual(res.json()["count"], 1)
        self.assertIn("Hello", res.json()["csv"])

    def test_transition_legal_and_illegal(self):
        ok = self._post("/ops/transition", {"current": "open", "action": "in_progress"})
        self.assertEqual(ok.status_code, 200)
        self.assertEqual(ok.json()["status"], "in_progress")
        bad = self._post("/ops/transition", {"current": "open", "action": "done"})
        self.assertEqual(bad.status_code, 400)

    def test_board_and_alignment(self):
        board = self._post("/ops/board", {"items": [{"id": "t1", "status": "done"}]})
        self.assertEqual(len(board.json()["board"]["done"]), 1)
        align = self._post("/ops/alignment", {
            "segments": [{"source": "你好", "translations": {"en": "Hi"}}],
            "languages": ["en", "ja"],
        })
        self.assertEqual(align.status_code, 200)
        self.assertEqual(align.json()["coverage"]["ja"], 0.0)


if __name__ == "__main__":
    unittest.main()
