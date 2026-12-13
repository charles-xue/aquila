"""Live /ws/voice trace capture + trace-session query API tests."""
import asyncio
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))
sys.path.insert(0, str(ROOT / "apps" / "server"))

import httpx  # noqa: E402
from fastapi import FastAPI  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

from aquila.infrastructure.trace_store import TraceStore  # noqa: E402
from aquila_api.quality_router import router as quality_router  # noqa: E402
from aquila_api.voice import router as voice_router  # noqa: E402


def hello():
    return {
        "type": "hello", "version": 1, "transport": "websocket",
        "audio_params": {
            "format": "pcm16", "sample_rate": 16000,
            "channels": 1, "frame_duration": 20,
        },
        "config": {"source_lang": "en", "target_lang": "zh", "mode": "cloud"},
    }


class VoiceTraceLiveTests(unittest.TestCase):
    def make_app(self):
        app = FastAPI()
        app.include_router(voice_router)
        app.include_router(quality_router)
        store = TraceStore()

        async def translate(text, source, target, mode, context=None):
            return f"{target}:{text}"

        app.state.voice_translate = translate
        app.state.voice_tts = lambda text, voice: {"text": text, "provider": "device-local"}
        app.state.voice_token_validator = None
        app.state.voice_dialogue = None
        app.state.asr_manager = None
        app.state.trace_store = store
        app.state.trace_sink = store.save
        return app, store

    def test_live_turn_is_recorded_and_queryable(self):
        app, store = self.make_app()
        with TestClient(app).websocket_connect("/ws/voice") as ws:
            ws.send_json(hello())
            ws.receive_json()
            ws.send_json({"type": "listen", "state": "start"})
            ws.receive_json()
            ws.send_json({"type": "stt", "text": "hello"})
            ws.receive_json()  # stt
            ws.receive_json()  # tts start
            ws.receive_json()  # sentence_start
            ws.receive_json()  # tts stop
        # socket closed -> finally flushed the trace into the store
        self.assertEqual(len(store), 1)
        report = store.get(store.list()[0]["session_id"])
        stages = [e["stage"] for e in report["timeline"]]
        self.assertIn("stt", stages)
        self.assertIn("mt", stages)
        self.assertIn("tts_start", stages)
        self.assertIn("tts_stop", stages)
        self.assertEqual(report["turns"][0]["event_count"], 4)

    def test_query_endpoints(self):
        app, store = self.make_app()
        store.save("sess-abc", {
            "event_count": 3, "duration_ms": 50.0, "turns": [{"generation": 1}],
            "bottleneck": "mt", "abort_count": 0, "error_count": 0,
            "timeline": [{"stage": "stt"}],
        })

        async def run():
            transport = httpx.ASGITransport(app=app)
            async with httpx.AsyncClient(transport=transport, base_url="http://t") as c:
                return (
                    await c.get("/voice-trace/sessions"),
                    await c.get("/voice-trace/sessions/sess-abc"),
                    await c.get("/voice-trace/sessions/missing"),
                )

        listing, detail, missing = asyncio.run(run())
        self.assertEqual(listing.status_code, 200)
        self.assertEqual(listing.json()["total"], 1)
        self.assertEqual(detail.status_code, 200)
        self.assertEqual(detail.json()["session_id"], "sess-abc")
        self.assertEqual(missing.status_code, 404)


if __name__ == "__main__":
    unittest.main()
