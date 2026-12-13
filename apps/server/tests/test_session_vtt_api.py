import asyncio
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))
sys.path.insert(0, str(ROOT / "apps" / "server"))

import httpx  # noqa: E402
from aquila.infrastructure.storage import SQLiteSessionStore  # noqa: E402
from aquila_api import app as app_module  # noqa: E402


class SessionVttApiTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        self.original = app_module.session_store
        app_module.session_store = SQLiteSessionStore(Path(self.tmp.name) / "sessions.db")
        self.client = httpx.AsyncClient(transport=httpx.ASGITransport(app=app_module.app), base_url="http://test")
        self.saved = app_module.session_store.save(
            "vtt-demo",
            [{"at": 1.0, "speaker": "Alice", "original": "Hello", "translated": "你好"},
             {"at": 2.0, "speaker": "Bob", "original": "World", "translated": "世界"}],
            [],
        )

    def tearDown(self):
        asyncio.run(self.client.aclose())
        app_module.session_store.close()
        app_module.session_store = self.original
        self.tmp.cleanup()

    def test_session_vtt_endpoint(self):
        async def run():
            resp = await self.client.get(f"/sessions/{self.saved['id']}/vtt?target_lang=zh")
            self.assertEqual(resp.status_code, 200, resp.text)
            self.assertTrue(resp.text.startswith("WEBVTT\n"))
            self.assertIn("<v Alice>", resp.text)
            self.assertIn("[zh] 你好", resp.text)
            self.assertIn("text/vtt", resp.headers["content-type"])
            self.assertIn(f"session-{self.saved['id']}.vtt", resp.headers["content-disposition"])

            missing = await self.client.get("/sessions/999999/vtt")
            self.assertEqual(missing.status_code, 404)
        asyncio.run(run())


if __name__ == "__main__":
    unittest.main()
