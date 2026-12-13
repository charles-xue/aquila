"""Round-2 features: bilingual SRT, speaker diarisation, A/B compare, device channel."""

import asyncio
import os
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))
sys.path.insert(0, str(ROOT / "apps" / "server"))

from aquila.domain.ab_compare import compare_translations  # noqa: E402
from aquila.domain.subtitle import (  # noqa: E402
    build_bilingual_srt,
    infer_speakers,
    transcript_from_room,
)


class SubtitleTests(unittest.TestCase):
    def test_srt_two_lines_and_timestamps(self):
        rows = [
            {"at": 100.0, "speaker": "A", "original": "hello", "translated": "你好"},
            {"at": 102.5, "speaker": "B", "original": "hi", "translated": "嗨"},
        ]
        srt = build_bilingual_srt(rows, target_lang="zh")
        self.assertIn("1\n00:00:00,000 --> 00:00:02,500", srt)
        self.assertIn("[zh] 你好", srt)
        self.assertIn("<A>", srt)
        self.assertIn("[zh] 嗨", srt)
        self.assertIn("<B>", srt)

    def test_infer_speakers_on_pause(self):
        rows = [
            {"at": 0.0, "speaker": "Alice", "text": "a", "duration": 1.0},
            {"at": 0.5, "text": "a2", "duration": 0.5},
            {"at": 5.0, "text": "b", "duration": 1.0},
        ]
        out = infer_speakers(rows, pause_threshold=1.2)
        self.assertEqual(out[0]["speaker"], "Alice")
        self.assertEqual(out[1]["speaker"], "Alice")
        self.assertEqual(out[2]["speaker"], "说话人2")

    def test_room_record_flatten(self):
        rec = {"transcript": [{"at": 1.0, "speaker": "A", "original": "x"}]}
        rows = transcript_from_room(rec)
        self.assertEqual(rows[0]["original"], "x")
        self.assertEqual(build_bilingual_srt([]), "")


class ABTests(unittest.TestCase):
    def test_compare_ranks_and_terms(self):
        out = compare_translations(
            "the model runs",
            {"a": "模型运行", "b": "模型跑"},
            {"a": 100.0, "b": 250.0},
            terms=["模型"],
        )
        self.assertEqual(len(out["candidates"]), 2)
        self.assertIn(out["best"], ("a", "b"))
        self.assertEqual(out["fastest"], "a")
        self.assertEqual(out["span_ms"], 150.0)
        for c in out["candidates"]:
            self.assertEqual(c["missing_terms"], [])
            self.assertEqual(c["term_coverage"], 1.0)

    def test_missing_term_detected(self):
        out = compare_translations("x", {"a": "wrong"}, terms=["required"])
        self.assertEqual(out["candidates"][0]["missing_terms"], ["required"])
        self.assertLess(out["candidates"][0]["term_coverage"], 1.0)


class DeviceTests(unittest.TestCase):
    def test_registry_routes_by_room(self):
        from aquila_api.device import Device, DeviceRegistry

        class WS:
            def __init__(self):
                self.sent = []

            async def send_json(self, payload):
                self.sent.append(payload)

        reg = DeviceRegistry()
        a = Device(ws=WS(), device_id="earbud-1", room_id="r1", role="earbud", target_lang="zh")
        b = Device(ws=WS(), device_id="phone-1", room_id="r1", role="phone", target_lang="en")
        c = Device(ws=WS(), device_id="other", room_id="r2")
        reg.register(a)
        reg.register(b)
        reg.register(c)
        peers = reg.peers(a)
        self.assertEqual([p.device_id for p in peers], ["phone-1"])
        asyncio.run(reg.send(peers[0], {"type": "interpretation", "translated": "hi"}))
        self.assertEqual(b.ws.sent[-1]["translated"], "hi")
        self.assertEqual(reg.peers(c), [], "different rooms must be isolated")
        reg.unregister(a.ws)
        self.assertEqual(reg.peers(b), [], "unregistered device must stop routing")


class ApiTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        import httpx

        from aquila_api import app as m

        cls.m = m
        cls.tmp = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        cls.client = httpx.AsyncClient(
            transport=httpx.ASGITransport(app=m.app), base_url="http://test"
        )
        cls.old_stores = (m.history_store, m.glossary_store)
        from aquila.infrastructure.storage import SQLiteGlossaryStore, SQLiteHistoryStore

        m.history_store = SQLiteHistoryStore(Path(cls.tmp.name) / "h.sqlite3")
        m.glossary_store = SQLiteGlossaryStore(Path(cls.tmp.name) / "g.sqlite3")

    @classmethod
    def tearDownClass(cls):
        asyncio.run(cls.client.aclose())
        cls.m.history_store.close()
        cls.m.glossary_store.close()
        cls.m.history_store, cls.m.glossary_store = cls.old_stores
        cls.tmp.cleanup()

    def test_srt_endpoint_404_and_200(self):
        async def run():
            room = self.m.room_manager._get_room("test-room")
            room.transcript.append({
                "at": 100.0, "speaker": "A", "original": "hello", "translated": "你好"
            })
            r = await self.client.get("/conference/missing-room/srt")
            self.assertEqual(r.status_code, 404)
            r = await self.client.get("/conference/test-room/srt?target_lang=zh")
            self.assertEqual(r.status_code, 200)
            self.assertIn("[zh] 你好", r.text)
            self.assertIn("attachment", r.headers["content-disposition"])
            r = await self.client.get("/conference/test-room/transcript")
            self.assertEqual(r.json()["room"], "test-room")

        asyncio.run(run())

    def test_ab_endpoint(self):
        async def run():
            async def fake(text, src, dst):
                return "模型" if src == "zh" else "model"

            import aquila.infrastructure.translators.cloud_providers as cp

            old = dict(cp.PROVIDERS)
            cp.PROVIDERS.clear()
            cp.PROVIDERS.update({"x": fake, "y": fake})
            try:
                r = await self.client.post("/ab/compare", json={
                    "text": "模型", "source_lang": "zh", "target_lang": "en",
                    "providers": ["x", "y"], "terms": ["模型"],
                })
                self.assertEqual(r.status_code, 200)
                out = r.json()
                self.assertEqual(len(out["candidates"]), 2)
                self.assertEqual(out["candidates"][0]["term_coverage"], 1.0)
            finally:
                cp.PROVIDERS.clear()
                cp.PROVIDERS.update(old)

        asyncio.run(run())


if __name__ == "__main__":
    unittest.main()
