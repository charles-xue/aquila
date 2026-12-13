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


class MeetingApiTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        self.original = app_module.session_store
        app_module.session_store = SQLiteSessionStore(Path(self.tmp.name) / "sessions.db")
        self.client = httpx.AsyncClient(transport=httpx.ASGITransport(app=app_module.app), base_url="http://test")
        self.saved = app_module.session_store.save(
            "weekly-review",
            [{"at": 1.0, "speaker": "Alice", "source_lang": "en", "original": "We decided to launch next week.",
              "interpretations": {"zh": "我们决定下周上线。"}},
             {"at": 2.0, "speaker": "Bob", "source_lang": "zh", "original": "请李四负责跟进客户反馈。",
              "interpretations": {"en": "Li Si will follow up on customer feedback."}}],
            [{"name": "Alice"}, {"name": "Bob"}],
        )

    def tearDown(self):
        asyncio.run(self.client.aclose())
        app_module.session_store.close()
        app_module.session_store = self.original
        self.tmp.cleanup()

    def test_minutes_json_markdown_and_page(self):
        async def run():
            response = await self.client.get(f"/sessions/{self.saved['id']}/minutes")
            self.assertEqual(response.status_code, 200, response.text)
            data = response.json()
            self.assertEqual(data["stats"]["turns"], 2)
            owners = {item["speaker"]: item["owner"] for item in data["action_items"]}
            self.assertEqual(owners["Bob"], "李四")
            markdown = await self.client.get(f"/sessions/{self.saved['id']}/minutes.md")
            self.assertEqual(markdown.status_code, 200)
            self.assertIn("双语会议纪要", markdown.text)
            self.assertIn("attachment", markdown.headers["content-disposition"])
            page = await self.client.get("/meetings")
            self.assertEqual(page.status_code, 200)
            self.assertIn("双语会议助手", page.text)
            missing = await self.client.get("/sessions/999999/minutes")
            self.assertEqual(missing.status_code, 404)
        asyncio.run(run())


if __name__ == "__main__":
    unittest.main()
