"""API tests for the four QA/data routers: quality eval, backup export/import,
voice-trace analysis and ASR capability.  Uses an isolated FastAPI app with
temporary SQLite stores so nothing touches data/ or the parallel session's
application state.
"""
import asyncio
import json
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))
sys.path.insert(0, str(ROOT / "apps" / "server"))

import httpx  # noqa: E402
from fastapi import FastAPI  # noqa: E402

from aquila.infrastructure.storage import (  # noqa: E402
    SQLiteHistoryStore, SQLiteGlossaryStore, SQLiteSessionStore,
)
from aquila.infrastructure.asr import ASRManager  # noqa: E402
from aquila_api.quality_router import router as quality_router  # noqa: E402


class QualityApiTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        base = Path(cls.tmp.name)
        cls.hist = SQLiteHistoryStore(base / "h.sqlite3")
        cls.gloss = SQLiteGlossaryStore(base / "g.sqlite3")
        cls.sessions = SQLiteSessionStore(base / "s.sqlite3")
        cls.app = FastAPI()
        cls.app.include_router(quality_router)
        cls.app.state.history_store = cls.hist
        cls.app.state.glossary_store = cls.gloss
        cls.app.state.session_store = cls.sessions
        cls.app.state.asr_manager = ASRManager("none")

    @classmethod
    def tearDownClass(cls):
        for s in (cls.hist, cls.gloss, cls.sessions):
            s.close()
        cls.tmp.cleanup()

    def call(self, method: str, path: str, *, json_body=None):
        async def run():
            transport = httpx.ASGITransport(app=self.app)
            async with httpx.AsyncClient(transport=transport, base_url="http://t") as c:
                return await c.request(method, path, json=json_body)
        return asyncio.run(run())

    # ---- quality ----
    def test_golden_list(self):
        r = self.call("GET", "/quality/golden")
        self.assertEqual(r.status_code, 200)
        data = r.json()
        self.assertGreater(data["count"], 0)
        self.assertIn("terms", data["cases"][0])

    def test_golden_domain_filter(self):
        r = self.call("GET", "/quality/golden?domain=business")
        self.assertTrue(all(c["domain"] == "business" for c in r.json()["cases"]))

    def test_eval_with_hypotheses(self):
        golden = self.call("GET", "/quality/golden").json()["cases"]
        hyps = {c["id"]: c["references"][0] for c in golden}
        r = self.call("POST", "/quality/eval", json_body={"hypotheses": hyps})
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.json()["passed"], len(golden))

    def test_eval_custom_case(self):
        r = self.call("POST", "/quality/eval", json_body={
            "cases": [{"id": "x", "source": "合同", "reference": "contract",
                       "terms": ["contract"]}],
            "hypotheses": {"x": "contract"},
        })
        self.assertEqual(r.json()["pass_rate"], 1.0)

    def test_eval_empty_rejected(self):
        r = self.call("POST", "/quality/eval", json_body={"domain": "nonexistent"})
        self.assertEqual(r.status_code, 400)

    # ---- ASR WER / CER ----
    def test_asr_wer_perfect(self):
        r = self.call("POST", "/quality/asr", json_body={
            "pairs": [{"reference": "hello world", "hypothesis": "hello world"}],
            "unit": "word",
        })
        self.assertEqual(r.status_code, 200)
        data = r.json()
        self.assertEqual(data["metric"], "wer")
        self.assertEqual(data["wer"], 0.0)
        self.assertEqual(data["distance"], 0)

    def test_asr_cer_substitution(self):
        r = self.call("POST", "/quality/asr", json_body={
            "pairs": [{"reference": "你好世界", "hypothesis": "你好世事"}],
            "unit": "char",
        })
        self.assertEqual(r.status_code, 200)
        data = r.json()
        self.assertEqual(data["metric"], "cer")
        self.assertEqual(data["substitutions"], 1)
        self.assertAlmostEqual(data["cer"], 0.25, places=3)

    def test_asr_corpus_micro_average(self):
        r = self.call("POST", "/quality/asr", json_body={
            "pairs": [
                {"reference": "a b c d", "hypothesis": "a b c d"},
                {"reference": "a b c d", "hypothesis": "a b x d"},
            ],
            "unit": "word",
        })
        data = r.json()
        self.assertEqual(data["count"], 2)
        self.assertEqual(data["substitutions"], 1)
        self.assertEqual(len(data["per_item"]), 2)

    def test_asr_invalid_unit_rejected(self):
        r = self.call("POST", "/quality/asr", json_body={
            "pairs": [{"reference": "a", "hypothesis": "a"}], "unit": "syllable",
        })
        self.assertEqual(r.status_code, 400)

    def test_asr_empty_pairs_rejected(self):
        r = self.call("POST", "/quality/asr", json_body={"pairs": []})
        self.assertEqual(r.status_code, 400)

    # ---- backup ----
    def test_backup_export_import_roundtrip(self):
        self.hist.add("en", "zh", "unique-backup-text", "备份文本", "cloud", "mymemory")
        self.gloss.add("backupterm", "备份术语", "en", "zh")
        exported = self.call("GET", "/backup/export")
        self.assertEqual(exported.status_code, 200)
        env = json.loads(exported.text)
        self.assertEqual(env["format"], "aquila-backup")

        # Clear stores, then import into a fresh state
        self.hist.clear()
        r = self.call("POST", "/backup/import", json_body={"backup": env})
        self.assertEqual(r.status_code, 200)
        self.assertGreaterEqual(r.json()["applied"]["history"], 1)
        self.assertTrue(any("unique-backup-text" == h["original"]
                            for h in self.hist.list(limit=500)))

    def test_backup_import_idempotent(self):
        env = json.loads(self.call("GET", "/backup/export").text)
        first = self.call("POST", "/backup/import", json_body={"backup": env}).json()
        second = self.call("POST", "/backup/import", json_body={"backup": env}).json()
        self.assertEqual(second["applied"]["history"], 0)
        self.assertGreaterEqual(first["skipped"]["history"], 0)

    def test_backup_import_rejects_bad(self):
        r = self.call("POST", "/backup/import", json_body={"backup": {"format": "bad"}})
        self.assertEqual(r.status_code, 400)

    # ---- trace ----
    def test_trace_capability(self):
        r = self.call("GET", "/voice-trace/capability")
        self.assertIn("stages", r.json())

    def test_trace_analyze(self):
        r = self.call("POST", "/voice-trace/analyze", json_body={
            "session_id": "s1",
            "events": [
                {"at": 0.0, "stage": "vad_start", "generation": 1},
                {"at": 0.3, "stage": "vad_end", "generation": 1},
                {"at": 0.5, "stage": "stt", "generation": 1, "text": "hi"},
                {"at": 0.6, "stage": "abort", "generation": 1},
            ],
        })
        self.assertEqual(r.status_code, 200)
        data = r.json()
        self.assertEqual(data["abort_count"], 1)
        self.assertTrue(data["turns"][0]["aborted"])

    def test_trace_analyze_empty_rejected(self):
        r = self.call("POST", "/voice-trace/analyze", json_body={"events": []})
        self.assertEqual(r.status_code, 400)

    # ---- asr ----
    def test_asr_capability_none(self):
        r = self.call("GET", "/asr/capability")
        self.assertEqual(r.status_code, 200)
        self.assertFalse(r.json()["available"])
        self.assertEqual(r.json()["configured"], "none")

    def test_asr_transcribe_unavailable(self):
        import base64
        r = self.call("POST", "/asr/transcribe", json_body={
            "audio_b64": base64.b64encode(b"\x00\x00").decode(),
        })
        self.assertEqual(r.status_code, 503)

    def test_asr_transcribe_bad_base64(self):
        r = self.call("POST", "/asr/transcribe", json_body={"audio_b64": "!!!"})
        self.assertEqual(r.status_code, 400)


if __name__ == "__main__":
    unittest.main()
