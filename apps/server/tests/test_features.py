"""Tests for Aquila's glossary, history, conferences and new REST endpoints.

Uses only the standard library (unittest) plus httpx, no pytest required.
"""
import asyncio
import os
import sys
import tempfile
import unittest
from pathlib import Path

# Make both the core library and the app package importable.
ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))
sys.path.insert(0, str(ROOT / "apps" / "server"))

from aquila.infrastructure.storage import SQLiteGlossaryStore, SQLiteHistoryStore  # noqa: E402


class GlossaryStoreTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        self.store = SQLiteGlossaryStore(Path(self.tmp.name) / "g.sqlite3")

    def tearDown(self):
        self.store.close()
        self.tmp.cleanup()

    def test_add_and_dedupe(self):
        a = self.store.add("模型", "Model", "zh", "en")
        b = self.store.add("模型", "Model", "zh", "en")
        self.assertEqual(a["id"], b["id"])
        self.assertEqual(len(self.store.list()), 1)

    def test_mask_and_restore_roundtrip(self):
        self.store.add("模型", "Model", "zh", "en")
        self.store.add("显卡", "GPU", "zh", "en")
        text = "这个模型和显卡都要"
        masked, keys = self.store.apply(text, "zh", "en")
        self.assertEqual(len(keys), 2)
        self.assertNotIn("模型", masked)
        self.assertNotIn("显卡", masked)
        # Pretend the engine echoed the masked text unchanged.
        restored = self.store.restore(masked, keys)
        self.assertIn("Model", restored)
        self.assertIn("GPU", restored)

    def test_apply_only_matching_language_pair(self):
        self.store.add("模型", "Model", "zh", "en")
        masked, keys = self.store.apply("模型", "zh", "ja")
        self.assertEqual(keys, [])
        self.assertEqual(masked, "模型")

    def test_delete(self):
        row = self.store.add("A", "B", "en", "zh")
        self.assertTrue(self.store.delete(row["id"]))
        self.assertFalse(self.store.delete(row["id"]))
        self.assertEqual(self.store.list(), [])


class HistoryStoreTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        self.store = SQLiteHistoryStore(Path(self.tmp.name) / "h.sqlite3")

    def tearDown(self):
        self.store.close()
        self.tmp.cleanup()

    def test_add_and_order(self):
        self.store.add("en", "zh", "hello", "你好", "cloud")
        self.store.add("zh", "en", "你好", "hello", "offline", "mymemory")
        items = self.store.list()
        self.assertEqual(len(items), 2)
        # Newest first
        self.assertEqual(items[0]["mode"], "offline")
        self.assertEqual(items[0]["provider"], "mymemory")

    def test_pagination_and_clear(self):
        for i in range(5):
            self.store.add("en", "zh", f"t{i}", f"译{i}", "cloud")
        self.assertEqual(len(self.store.list(limit=2)), 2)
        self.assertEqual(len(self.store.list(limit=2, offset=2)), 2)
        self.assertEqual(self.store.clear(), 5)
        self.assertEqual(self.store.list(), [])


class FakeWebSocket:
    def __init__(self):
        self.sent = []

    async def send_json(self, payload):
        self.sent.append(payload)


class RoomManagerTests(unittest.TestCase):
    def test_broadcast_translates_for_each_receiver_language(self):
        from aquila_api.rooms import Participant, Room, RoomManager

        calls = []

        async def fake_translate(text, src, dst, mode):
            calls.append((text, src, dst))
            return f"{dst}:{text}"

        mgr = RoomManager(fake_translate)
        room = Room(room_id="r")
        a_ws, b_ws = FakeWebSocket(), FakeWebSocket()
        a = Participant(ws=a_ws, name="A", source_lang="zh", target_lang="en")
        b = Participant(ws=b_ws, name="B", source_lang="en", target_lang="zh")
        asyncio.run(mgr.join(room, a))
        asyncio.run(mgr.join(room, b))
        asyncio.run(mgr.broadcast_text(room, a, "你好"))

        interps = [m for m in b_ws.sent if m["type"] == "interpretation"]
        self.assertEqual(len(interps), 1)
        interp = interps[0]
        self.assertEqual(interp["from"], "A")
        self.assertEqual(interp["target_lang"], "zh")
        self.assertEqual(interp["translated"], "zh:你好")
        # Sender does not receive their own message as an interpretation.
        self.assertFalse(any(m["type"] == "interpretation" for m in a_ws.sent))
        self.assertIn(("你好", "zh", "zh"), calls)
        self.assertEqual(room.transcript[0]["speaker"], "A")


class ApiTests(unittest.TestCase):
    """Exercise REST endpoints via an async ASGI client, wrapped in asyncio.run."""

    @classmethod
    def setUpClass(cls):
        import httpx
        from aquila_api import app as app_module

        cls.httpx = httpx
        cls.app_module = app_module
        cls.tmp = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        cls.app_module.history_store = SQLiteHistoryStore(Path(cls.tmp.name) / "h.sqlite3")
        cls.app_module.glossary_store = SQLiteGlossaryStore(Path(cls.tmp.name) / "g.sqlite3")

        async def fake_translate(text, src, dst):
            return f"[{src}->{dst}] {text}"
        cls.app_module.cloud_translator.translate = fake_translate

        cls.client = httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app_module.app),
            base_url="http://test",
            timeout=20.0,
        )

    @classmethod
    def tearDownClass(cls):
        asyncio.run(cls.client.aclose())
        cls.app_module.history_store.close()
        cls.app_module.glossary_store.close()

    def _req(self, method, url, **kwargs):
        return asyncio.run(self.client.request(method, url, **kwargs))

    def test_translate_records_history(self):
        self.app_module.history_store.clear()
        r = self._req("POST", "/translate", json={
            "text": "hello", "source_lang": "en", "target_lang": "zh", "mode": "cloud"
        })
        self.assertEqual(r.status_code, 200)
        self.assertIn("[en->zh] hello", r.json()["translated"])
        hist = self._req("GET", "/history").json()["items"]
        self.assertEqual(hist[0]["original"], "hello")

    def test_glossary_api_and_effect(self):
        self.app_module.history_store.clear()
        r = self._req("POST", "/glossary", json={
            "source": "模型", "target": "MODEL", "source_lang": "zh", "target_lang": "en"
        })
        self.assertEqual(r.status_code, 200)
        terms = self._req("GET", "/glossary?source_lang=zh&target_lang=en").json()["items"]
        term_id = [t["id"] for t in terms if t["source"] == "模型"][0]
        r = self._req("POST", "/translate", json={
            "text": "模型", "source_lang": "zh", "target_lang": "en", "mode": "cloud"
        })
        translated = r.json()["translated"]
        self.assertIn("MODEL", translated)
        self.assertNotIn("AQTRM", translated)
        self.assertEqual(self._req("DELETE", f"/glossary/{term_id}").status_code, 200)
        self.assertEqual(self._req("DELETE", f"/glossary/{term_id}").status_code, 404)

    def test_history_clear(self):
        self._req("POST", "/translate", json={"text": "x", "source_lang": "en", "target_lang": "zh"})
        self.assertGreater(len(self._req("GET", "/history").json()["items"]), 0)
        r = self._req("DELETE", "/history")
        self.assertGreaterEqual(r.json()["deleted"], 1)
        self.assertEqual(self._req("GET", "/history").json()["items"], [])


if __name__ == "__main__":
    unittest.main()
