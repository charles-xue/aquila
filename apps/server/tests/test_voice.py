"""WebSocket tests for the Xiaozhi-inspired voice session channel."""
import asyncio
import sys
import unittest
from array import array
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))
sys.path.insert(0, str(ROOT / "apps" / "server"))

from fastapi import FastAPI  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402
from starlette.websockets import WebSocketDisconnect  # noqa: E402

from aquila_api.voice import router as voice_router  # noqa: E402


def hello_message(audio_format="pcm16"):
    return {
        "type": "hello",
        "version": 1,
        "transport": "websocket",
        "audio_params": {
            "format": audio_format,
            "sample_rate": 16000,
            "channels": 1,
            "frame_duration": 20,
        },
        "config": {"source_lang": "en", "target_lang": "zh", "mode": "cloud"},
    }


class VoiceWebSocketTests(unittest.TestCase):
    def make_app(self, translate=None, token_validator=None):
        async def default_translate(text, source, target, mode, context=None):
            if text == "slow":
                await asyncio.sleep(1.0)
            return f"{target}:{text}"

        app = FastAPI()
        app.include_router(voice_router)
        app.state.voice_translate = translate or default_translate
        app.state.voice_tts = lambda text, voice: {
            "text": text, "voice": voice, "provider": "device-local",
        }
        app.state.voice_token_validator = token_validator
        return app

    def connect(self, app, **kwargs):
        return TestClient(app).websocket_connect("/ws/voice", **kwargs)

    def test_hello_listen_stt_translation_and_tts(self):
        with self.connect(self.make_app()) as ws:
            ws.send_json(hello_message())
            reply = ws.receive_json()
            self.assertEqual(reply["type"], "hello")
            self.assertTrue(reply["features"]["pcm16_vad"])
            self.assertFalse(reply["features"]["server_asr"])
            self.assertFalse(reply["features"]["opus"])

            ws.send_json({"type": "listen", "state": "start", "mode": "manual"})
            self.assertEqual(ws.receive_json()["state"], "start")
            ws.send_json({"type": "stt", "text": "hello"})
            self.assertEqual(ws.receive_json()["text"], "hello")
            self.assertEqual(ws.receive_json()["state"], "start")
            sentence = ws.receive_json()
            self.assertEqual(sentence["state"], "sentence_start")
            self.assertEqual(sentence["translated"], "zh:hello")
            self.assertEqual(sentence["tts"]["provider"], "device-local")
            stop = ws.receive_json()
            self.assertEqual((stop["state"], stop["reason"]), ("stop", "eos"))

    def test_binary_pcm_generates_vad_events(self):
        with self.connect(self.make_app()) as ws:
            ws.send_json(hello_message())
            ws.receive_json()
            ws.send_json({"type": "listen", "state": "start"})
            ws.receive_json()
            tone = array("h", [10000] * 320).tobytes()
            silence = bytes(640)
            for _ in range(15):
                ws.send_bytes(tone)
            for _ in range(45):
                ws.send_bytes(silence)
            states = []
            final = None
            while final is None:
                msg = ws.receive_json()
                if msg["type"] == "vad":
                    states.append(msg["state"])
                    if msg["state"] == "stop":
                        final = msg
            self.assertEqual(states, ["start", "stop"])
            self.assertGreater(final["audio_bytes"], 9000)
            self.assertGreaterEqual(final["duration_ms"], 200)

    def test_abort_cancels_slow_turn_and_allows_new_turn(self):
        with self.connect(self.make_app()) as ws:
            ws.send_json(hello_message())
            ws.receive_json()
            ws.send_json({"type": "stt", "text": "slow"})
            self.assertEqual(ws.receive_json()["text"], "slow")
            ws.send_json({"type": "abort", "reason": "test"})
            self.assertEqual(ws.receive_json()["reason"], "test")
            self.assertEqual(ws.receive_json()["type"], "abort")

            ws.send_json({"type": "listen", "state": "start"})
            ws.receive_json()
            ws.send_json({"type": "stt", "text": "fast"})
            self.assertEqual(ws.receive_json()["text"], "fast")
            ws.receive_json()
            sentence = ws.receive_json()
            self.assertEqual(sentence["translated"], "zh:fast")
            self.assertNotEqual(sentence["translated"], "zh:slow")

    def test_new_listen_barge_in_stops_previous_output(self):
        with self.connect(self.make_app()) as ws:
            ws.send_json(hello_message())
            ws.receive_json()
            ws.send_json({"type": "stt", "text": "slow"})
            ws.receive_json()
            ws.send_json({"type": "listen", "state": "detect", "text": "你好小熊"})
            stopped = ws.receive_json()
            self.assertEqual((stopped["type"], stopped["reason"]), ("tts", "barge_in"))
            started = ws.receive_json()
            self.assertEqual(started["state"], "start")
            self.assertEqual(started["wake_word"], "你好小熊")

    def test_invalid_audio_and_unsupported_opus_are_explicit(self):
        with self.connect(self.make_app()) as ws:
            ws.send_json(hello_message("opus"))
            error = ws.receive_json()
            self.assertEqual(error["error"]["code"], "unsupported_audio")

        with self.connect(self.make_app()) as ws:
            ws.send_json(hello_message())
            ws.receive_json()
            ws.send_json({"type": "listen", "state": "start"})
            ws.receive_json()
            ws.send_bytes(b"x")
            error = ws.receive_json()
            self.assertEqual(error["error"]["code"], "invalid_audio")

    def test_token_authentication(self):
        app = self.make_app(token_validator=lambda token: token == "secret")
        with self.connect(app, headers={"Authorization": "Bearer secret"}) as ws:
            ws.send_json(hello_message())
            self.assertEqual(ws.receive_json()["type"], "hello")
        with self.assertRaises(WebSocketDisconnect):
            with self.connect(app) as ws:
                ws.send_json(hello_message())
                ws.receive_json()


if __name__ == "__main__":
    unittest.main()
