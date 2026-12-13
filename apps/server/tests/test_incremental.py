"""Regression tests for input validation added to the HTTP translate path.

Empty / oversized / malformed requests used to reach the upstream translator
(wasting MyMemory's daily quota) and write junk into history. They now fail
fast with a 400 before any provider call.
"""
import asyncio
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))
sys.path.insert(0, str(ROOT / "apps" / "server"))

import httpx  # noqa: E402

from aquila.infrastructure.storage import SQLiteHistoryStore, SQLiteGlossaryStore  # noqa: E402
from aquila_api import app as app_module  # noqa: E402


class TranslateValidationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        cls._hist = app_module.history_store
        cls._gloss = app_module.glossary_store
        cls._token = app_module.API_TOKEN
        app_module.history_store = SQLiteHistoryStore(Path(cls.tmp.name) / "h.sqlite3")
        app_module.glossary_store = SQLiteGlossaryStore(Path(cls.tmp.name) / "g.sqlite3")
        app_module.API_TOKEN = ""

        calls = {"n": 0}

        async def fake_translate(text, src, dst):
            calls["n"] += 1
            return f"[{src}->{dst}] {text}"

        cls._calls = calls
        cls._orig_translate = app_module.cloud_translator.translate
        app_module.cloud_translator.translate = fake_translate
        cls.client = httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app_module.app),
            base_url="http://test", timeout=20.0,
        )

    @classmethod
    def tearDownClass(cls):
        asyncio.run(cls.client.aclose())
        app_module.history_store.close()
        app_module.glossary_store.close()
        app_module.history_store = cls._hist
        app_module.glossary_store = cls._gloss
        app_module.API_TOKEN = cls._token
        app_module.cloud_translator.translate = cls._orig_translate
        cls.tmp.cleanup()

    def _post(self, payload):
        app_module.history_store.clear()
        self._calls["n"] = 0
        r = asyncio.run(self.client.post("/translate", json=payload))
        return r

    def test_empty_text_rejected_without_provider_call(self):
        for text in ("", "   ", "\n\t"):
            r = self._post({"text": text, "source_lang": "en", "target_lang": "zh"})
            self.assertEqual(r.status_code, 400, r.text)
        self.assertEqual(self._calls["n"], 0)
        self.assertEqual(app_module.history_store.list(), [])

    def test_oversized_text_rejected(self):
        r = self._post({"text": "x" * 5001, "source_lang": "en", "target_lang": "zh"})
        self.assertEqual(r.status_code, 400)
        self.assertEqual(self._calls["n"], 0)

    def test_invalid_mode_rejected(self):
        r = self._post({"text": "hi", "source_lang": "en", "target_lang": "zh", "mode": "bogus"})
        self.assertEqual(r.status_code, 400)
        self.assertEqual(self._calls["n"], 0)

    def test_invalid_language_codes_rejected(self):
        r = self._post({"text": "hi", "source_lang": "", "target_lang": "zh"})
        self.assertEqual(r.status_code, 400)
        r = self._post({"text": "hi", "source_lang": "en", "target_lang": "x" * 33})
        self.assertEqual(r.status_code, 400)
        self.assertEqual(self._calls["n"], 0)

    def test_valid_request_still_works(self):
        r = self._post({"text": "hello", "source_lang": "en", "target_lang": "zh", "mode": "cloud"})
        self.assertEqual(r.status_code, 200)
        self.assertIn("hello", r.json()["translated"])
        self.assertEqual(self._calls["n"], 1)
        self.assertEqual(len(app_module.history_store.list()), 1)


if __name__ == "__main__":
    unittest.main()
