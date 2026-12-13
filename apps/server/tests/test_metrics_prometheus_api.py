"""API test for GET /metrics/prometheus."""
import asyncio
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))
sys.path.insert(0, str(ROOT / "apps" / "server"))

import httpx  # noqa: E402
from aquila_api import app as real_app  # noqa: E402


class MetricsPrometheusApiTests(unittest.TestCase):
    def test_endpoint_returns_exposition(self):
        async def run():
            transport = httpx.ASGITransport(app=real_app.app)
            async with httpx.AsyncClient(transport=transport, base_url="http://t") as c:
                return await c.get("/metrics/prometheus")

        r = asyncio.run(run())
        self.assertEqual(r.status_code, 200)
        self.assertIn("aquila_requests_total", r.text)
        self.assertIn("text/plain", r.headers.get("content-type", ""))


if __name__ == "__main__":
    unittest.main()
