import asyncio
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))
sys.path.insert(0, str(ROOT / "apps" / "server"))

import httpx  # noqa: E402
from aquila_api import app as app_module  # noqa: E402
from aquila_api import localization_router as loc_router  # noqa: E402


def bundle_payload():
    return {
        "schemaVersion": "1.0",
        "projectId": "p1", "taskId": "t1", "sourceLang": "zh",
        "targetLangs": ["en", "ja"],
        "glossaryHint": {"世界": "World"},
        "cues": [
            {"id": "c0001", "text": "你好世界", "startMs": 0, "endMs": 2000},
            {"id": "c0002", "text": "第二句", "startMs": 2000, "endMs": 4500},
        ],
    }


class LocalizationApiTests(unittest.TestCase):
    def setUp(self):
        self.saved_fn = loc_router._translate_fn
        loc_router.set_translate_fn(None)
        self.client = httpx.AsyncClient(transport=httpx.ASGITransport(app=app_module.app), base_url="http://test")

    def tearDown(self):
        asyncio.run(self.client.aclose())
        loc_router.set_translate_fn(self.saved_fn)

    def test_translate_and_srt_endpoints(self):
        async def run():
            resp = await self.client.post("/localization/translate", json=bundle_payload())
            self.assertEqual(resp.status_code, 200, resp.text)
            data = resp.json()
            self.assertEqual(data["stats"]["targets"], 2)
            self.assertTrue(data["stats"]["placeholderMode"])
            self.assertIn("World", data["results"]["en"]["cues"][0]["text"])

            srt = await self.client.post("/localization/translate.srt?lang=ja", json=bundle_payload())
            self.assertEqual(srt.status_code, 200, srt.text)
            self.assertIn("00:00:00,000 --> 00:00:02,000", srt.text)
            self.assertIn("attachment", srt.headers["content-disposition"])

            missing = await self.client.post("/localization/translate.srt?lang=fr", json=bundle_payload())
            self.assertEqual(missing.status_code, 404)
        asyncio.run(run())

    def test_translate_vtt_endpoint(self):
        async def run():
            vtt = await self.client.post("/localization/translate.vtt?lang=en", json=bundle_payload())
            self.assertEqual(vtt.status_code, 200, vtt.text)
            self.assertTrue(vtt.text.startswith("WEBVTT\n"))
            self.assertIn("00:00:00.000 --> 00:00:02.000", vtt.text)
            self.assertIn("text/vtt", vtt.headers["content-type"])
            self.assertIn("localization-en.vtt", vtt.headers["content-disposition"])
            self.assertIn("<c.needsreview>", vtt.text)

            missing = await self.client.post("/localization/translate.vtt?lang=fr", json=bundle_payload())
            self.assertEqual(missing.status_code, 404)
        asyncio.run(run())

    def test_invalid_bundle_returns_400(self):
        async def run():
            bad = bundle_payload()
            bad["schemaVersion"] = "9.9"
            resp = await self.client.post("/localization/translate", json=bad)
            self.assertEqual(resp.status_code, 400, resp.text)
        asyncio.run(run())


if __name__ == "__main__":
    unittest.main()
