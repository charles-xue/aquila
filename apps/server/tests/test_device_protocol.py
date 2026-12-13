"""Contract tests simulating an ESP32 voice device against /ws/voice.

These encode the exact frame sequence a firmware developer should implement,
covering both recognition modes and barge-in.  They are the software-side
counterpart of docs/esp32-integration.md and need no hardware.
"""
import asyncio
import sys
import unittest
from array import array
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))
sys.path.insert(0, str(ROOT / "apps" / "server"))

from aquila.domain.asr import BaseASR, Transcript  # noqa: E402
from fastapi import FastAPI  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

from aquila_api.voice import router as voice_router  # noqa: E402


class DeviceASR(BaseASR):
    name = "device-test-asr"

    def available(self):
        return True

    async def transcribe(self, audio, *, language="auto", initial_prompt=""):
        self.last_bytes = len(audio)
        return Transcript(text="你好小熊", language="zh", confidence=0.9)


class EchoTTS:
    name = "stub-stream"

    def available(self):
        return True

    async def stream(self, text, voice="default", *, language=""):
        yield b"ID3"
        yield text.encode("utf-8")[:8]


def build_app(*, asr=None, opus=None):
    async def translate(text, source, target, mode, context=None):
        return f"回复:{text}"

    app = FastAPI()
    app.include_router(voice_router)
    app.state.voice_translate = translate
    app.state.voice_tts = lambda text, voice: {
        "text": text, "voice": voice, "provider": "device-local",
    }
    app.state.voice_token_validator = None
    app.state.voice_dialogue = None
    app.state.asr_manager = asr
    app.state.opus_manager = opus
    app.state.stream_tts = None
    return app


def hello(mode="cloud", **config):
    cfg = {"mode": mode, "source_lang": "zh", "target_lang": "zh"}
    cfg.update(config)
    return {
        "type": "hello", "version": 1, "transport": "websocket",
        "audio_params": {
            "format": "pcm16", "sample_rate": 16000, "channels": 1, "frame_duration": 20,
        },
        "config": cfg,
    }


class DeviceProtocolTests(unittest.TestCase):
    def test_mode_b_device_local_stt_full_cycle(self):
        """Simplest firmware: push text, get device-local TTS instruction."""
        app = build_app()
        with TestClient(app).websocket_connect("/ws/voice") as ws:
            ws.send_json(hello())
            h = ws.receive_json()
            self.assertFalse(h["features"]["server_asr"])
            self.assertEqual(h["tts_delivery"] if "tts_delivery" in h else h["features"]["tts_delivery"], "device")

            ws.send_json({"type": "listen", "state": "start", "mode": "manual"})
            self.assertEqual(ws.receive_json()["type"], "listen")
            ws.send_json({"type": "stt", "text": "今天天气"})
            self.assertEqual(ws.receive_json()["type"], "stt")
            self.assertEqual(ws.receive_json()["state"], "start")
            sentence = ws.receive_json()
            self.assertEqual(sentence["translated"], "回复:今天天气")
            self.assertEqual(sentence["tts"]["provider"], "device-local")
            self.assertEqual(ws.receive_json()["reason"], "eos")

    def test_mode_a_server_asr_audio_stream_cycle(self):
        """Firmware pushes PCM; server VAD + ASR produces the transcript."""
        app = build_app(asr=DeviceASR())
        with TestClient(app).websocket_connect("/ws/voice") as ws:
            ws.send_json(hello())
            h = ws.receive_json()
            self.assertTrue(h["features"]["server_asr"])

            ws.send_json({"type": "listen", "state": "start"})
            ws.receive_json()
            tone = array("h", [8000] * 320).tobytes()
            for _ in range(15):
                ws.send_bytes(tone)
            for _ in range(45):
                ws.send_bytes(bytes(640))
            saw_vad_stop = saw_server_stt = False
            for _ in range(10):
                msg = ws.receive_json()
                if msg["type"] == "vad" and msg["state"] == "stop":
                    saw_vad_stop = True
                if msg["type"] == "stt" and msg.get("source") == "server_asr":
                    saw_server_stt = True
                    self.assertEqual(msg["text"], "你好小熊")
                    break
            self.assertTrue(saw_vad_stop)
            self.assertTrue(saw_server_stt)

    def test_barge_in_invalidates_old_generation(self):
        """A new listen bumps generation so late results from the old turn are stale."""
        app = build_app()
        with TestClient(app).websocket_connect("/ws/voice") as ws:
            ws.send_json(hello())
            ws.receive_json()

            ws.send_json({"type": "listen", "state": "start"})
            gen1 = ws.receive_json()["generation"]

            # A wake-word detection mid-listening starts a fresh generation.
            ws.send_json({"type": "listen", "state": "detect", "text": "你好小熊"})
            started = ws.receive_json()
            self.assertEqual(started["type"], "listen")
            self.assertEqual(started["wake_word"], "你好小熊")
            self.assertGreater(started["generation"], gen1)

    def test_token_rejection_closes_connection(self):
        from starlette.websockets import WebSocketDisconnect

        def validator(token):
            return token == "device-secret"

        app = build_app()
        app.state.voice_token_validator = validator
        with self.assertRaises(WebSocketDisconnect):
            with TestClient(app).websocket_connect("/ws/voice") as ws:
                ws.send_json(hello())
                ws.receive_json()


if __name__ == "__main__":
    unittest.main()
