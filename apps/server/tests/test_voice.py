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

from aquila.domain.asr import BaseASR, Transcript  # noqa: E402
from aquila_api.voice import router as voice_router  # noqa: E402


class StubStreamTTS:
    """Deterministic chunked TTS stub for protocol tests."""

    name = "stub-stream"

    def __init__(self, chunks=(b"ID3", b"audio-a", b"audio-b"), available=True, delay=0.0):
        self.chunks = chunks
        self._available = available
        self.delay = delay

    def available(self):
        return self._available

    async def stream(self, text, voice="default", *, language=""):
        for chunk in self.chunks:
            if self.delay:
                await asyncio.sleep(self.delay)
            yield chunk


class StubOpus:
    """Reversible 1-byte-tag Opus stub: no native dependency in protocol tests."""

    name = "stub-opus"

    def __init__(self, available=True):
        self._available = available

    @property
    def available(self):
        return self._available

    def encode(self, pcm16, *, sample_rate=16000):
        return b"O" + pcm16

    def decode(self, packet, *, sample_rate=16000):
        return packet[1:] if packet.startswith(b"O") else b""


class StubASR(BaseASR):
    """Deterministic server ASR for protocol tests; no heavy dependency."""

    name = "stub"

    def __init__(self, text="转写文本", delay=0.0, fail=False, available=True):
        self.text = text
        self.delay = delay
        self.fail = fail
        self._available = available
        self.calls: list[tuple[bytes, str]] = []

    def available(self) -> bool:
        return self._available

    async def transcribe(self, audio, *, language="auto", initial_prompt=""):
        self.calls.append((bytes(audio), language))
        if self.delay:
            await asyncio.sleep(self.delay)
        if self.fail:
            raise RuntimeError("asr engine down")
        return Transcript(
            text=self.text, language="en", confidence=0.91, duration_ms=280
        )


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
    def make_app(self, translate=None, token_validator=None, respond=None, asr=None, opus=None, stream_tts=None):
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
        app.state.voice_dialogue = respond  # None => chat capability disabled
        app.state.asr_manager = asr  # None => server ASR capability disabled
        app.state.opus_manager = opus  # None => Opus explicitly disabled in tests
        app.state.stream_tts = stream_tts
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

    def test_chat_mode_disabled_without_responder(self):
        with self.connect(self.make_app()) as ws:
            ws.send_json(hello_message())
            reply = ws.receive_json()
            self.assertFalse(reply["features"]["chat"])
            self.assertEqual(reply["modes"], ["cloud", "offline"])
            # Requesting chat falls back to cloud rather than advertising ability.
            ws.send_json({"type": "config", "mode": "chat"})
            self.assertEqual(ws.receive_json()["error"]["code"], "invalid_mode")

    def test_chat_mode_routes_to_llm_with_short_context(self):
        seen = []

        async def respond(text, memory, language, persona=""):
            seen.append((text, language, persona, list(memory.turns)))
            reply = f"reply:{text}"
            memory.add(text, reply)  # mimic the real adapter updating short context
            return reply, {"engine": "llm", "model": "lite"}

        def hello_chat():
            msg = hello_message()
            msg["config"] = {"mode": "chat", "target_lang": "zh"}
            return msg

        with self.connect(self.make_app(respond=respond)) as ws:
            ws.send_json(hello_chat())
            reply = ws.receive_json()
            self.assertTrue(reply["features"]["chat"])
            self.assertIn("chat", reply["modes"])

            ws.send_json({"type": "stt", "text": "你好"})
            self.assertEqual(ws.receive_json()["text"], "你好")
            ws.receive_json()  # tts start
            sentence = ws.receive_json()  # sentence_start
            self.assertEqual(sentence["translated"], "reply:你好")
            self.assertEqual(sentence["meta"]["route"], "chat")
            self.assertEqual(sentence["meta"]["engine"], "llm")
            self.assertEqual(sentence["meta"]["model"], "lite")
            self.assertEqual(sentence["original"], "你好")
            ws.receive_json()  # tts stop
            self.assertEqual(seen[0][:3], ("你好", "zh", ""))

            # A second turn must carry the first turn in short-term memory.
            ws.send_json({"type": "listen", "state": "start"})
            ws.receive_json()
            ws.send_json({"type": "stt", "text": "再来"})
            ws.receive_json()
            ws.receive_json()
            sentence2 = ws.receive_json()
            self.assertEqual(sentence2["translated"], "reply:再来")
            ws.receive_json()
            self.assertEqual(len(seen), 2)
            self.assertEqual(len(seen[1][3]), 1)  # first turn present in memory

    def test_chat_interrupt_cancels_slow_reply(self):
        async def slow_respond(text, memory, language, persona=""):
            await asyncio.sleep(1.0)
            return "too late", {"engine": "llm"}

        def hello_chat():
            msg = hello_message()
            msg["config"] = {"mode": "chat"}
            return msg

        with self.connect(self.make_app(respond=slow_respond)) as ws:
            ws.send_json(hello_chat())
            ws.receive_json()
            ws.send_json({"type": "stt", "text": "慢问题"})
            self.assertEqual(ws.receive_json()["text"], "慢问题")
            ws.send_json({"type": "abort", "reason": "test"})
            self.assertEqual(ws.receive_json()["reason"], "test")
            self.assertEqual(ws.receive_json()["type"], "abort")
            # Give the cancelled task a moment; no late tts frame may appear.
            ws.send_json({"type": "ping"})
            self.assertEqual(ws.receive_json()["type"], "pong")

    def speak_pcm(self, ws, tone_count=15, silence_count=45):
        """Emit enough PCM16 frames for the server VAD to close one utterance."""
        tone = array("h", [10000] * 320).tobytes()
        for _ in range(tone_count):
            ws.send_bytes(tone)
        for _ in range(silence_count):
            ws.send_bytes(bytes(640))

    def test_server_asr_streams_audio_into_translation(self):
        asr = StubASR(text="hello there")
        with self.connect(self.make_app(asr=asr)) as ws:
            ws.send_json(hello_message())
            reply = ws.receive_json()
            self.assertTrue(reply["features"]["server_asr"])
            self.assertEqual(reply["features"]["asr_engine"], "stub")

            ws.send_json({"type": "listen", "state": "start"})
            self.assertEqual(ws.receive_json()["state"], "start")
            self.speak_pcm(ws)
            self.assertEqual(ws.receive_json()["state"], "start")  # vad start
            self.assertEqual(ws.receive_json()["state"], "stop")   # vad stop
            stt = ws.receive_json()
            self.assertEqual(stt["type"], "stt")
            self.assertEqual(stt["source"], "server_asr")
            self.assertEqual(stt["text"], "hello there")
            self.assertEqual(stt["asr"]["engine"], "stub")
            self.assertEqual(stt["asr"]["confidence"], 0.91)
            self.assertEqual(ws.receive_json()["state"], "start")  # tts start
            sentence = ws.receive_json()
            self.assertEqual(sentence["translated"], "zh:hello there")
            self.assertEqual(sentence["original"], "hello there")
            self.assertEqual(sentence["meta"]["route"], "translate")
            self.assertEqual(ws.receive_json()["state"], "stop")
            self.assertEqual(asr.calls[0][1], "en")  # source language forwarded

    def test_server_asr_can_be_disabled_for_client_stt(self):
        asr = StubASR()
        hello = hello_message()
        hello["config"]["server_asr"] = False
        with self.connect(self.make_app(asr=asr)) as ws:
            ws.send_json(hello)
            self.assertTrue(ws.receive_json()["features"]["server_asr"])
            ws.send_json({"type": "config", "server_asr": False})
            self.assertFalse(ws.receive_json()["server_asr"])
            ws.send_json({"type": "listen", "state": "start"})
            ws.receive_json()
            self.speak_pcm(ws)
            seen_stt = False
            while True:
                msg = ws.receive_json()
                if msg["type"] == "stt":
                    seen_stt = True
                if msg["type"] == "vad" and msg["state"] == "stop":
                    break
            self.assertFalse(seen_stt)
            self.assertEqual(asr.calls, [])

            # Client STT remains the compatible fallback.
            ws.send_json({"type": "listen", "state": "start"})
            ws.receive_json()
            ws.send_json({"type": "stt", "text": "hello"})
            self.assertEqual(ws.receive_json()["text"], "hello")
            ws.receive_json()
            self.assertEqual(ws.receive_json()["translated"], "zh:hello")

    def test_server_asr_failure_degrades_without_sticking(self):
        with self.connect(self.make_app(asr=StubASR(fail=True))) as ws:
            ws.send_json(hello_message())
            ws.receive_json()
            ws.send_json({"type": "listen", "state": "start"})
            ws.receive_json()
            self.speak_pcm(ws)
            ws.receive_json()  # vad start
            ws.receive_json()  # vad stop
            err = ws.receive_json()
            self.assertEqual((err["type"], err["error"]["code"]), ("error", "asr_failed"))

            # A failed transcription must not leave the session stuck in THINKING.
            ws.send_json({"type": "stt", "text": "hello"})
            self.assertEqual(ws.receive_json()["text"], "hello")
            ws.receive_json()
            self.assertEqual(ws.receive_json()["translated"], "zh:hello")

    def test_barge_in_discards_late_server_transcript(self):
        asr = StubASR(text="too late", delay=1.0)
        with self.connect(self.make_app(asr=asr)) as ws:
            ws.send_json(hello_message())
            ws.receive_json()
            ws.send_json({"type": "listen", "state": "start"})
            ws.receive_json()
            self.speak_pcm(ws)
            ws.receive_json()  # vad start
            ws.receive_json()  # vad stop
            ws.send_json({"type": "abort", "reason": "barge-in"})
            self.assertEqual(ws.receive_json()["reason"], "barge-in")
            self.assertEqual(ws.receive_json()["type"], "abort")
            ws.send_json({"type": "ping"})
            self.assertEqual(ws.receive_json()["type"], "pong")

    def test_resample_to_16k_for_whisper(self):
        from aquila_api.voice import resample_to_16k

        source = array("h", [1000] * 8000).tobytes()
        out = resample_to_16k(source, 8000)
        self.assertEqual(len(out), 32000)
        self.assertEqual(resample_to_16k(source, 16000), source)
        self.assertEqual(resample_to_16k(b"x", 8000), b"")

    def test_server_stream_tts_pushes_framed_audio_chunks(self):
        hello = hello_message()
        hello["config"]["tts_delivery"] = "server"
        with self.connect(self.make_app(stream_tts=StubStreamTTS())) as ws:
            ws.send_json(hello)
            reply = ws.receive_json()
            self.assertTrue(reply["features"]["server_stream_tts"])
            self.assertEqual(reply["features"]["tts_delivery"], "server")

            ws.send_json({"type": "stt", "text": "hello"})
            self.assertEqual(ws.receive_json()["text"], "hello")
            start = ws.receive_json()
            self.assertEqual(start["provider"], "stub-stream")
            self.assertEqual(start["delivery"], "server")
            sentence = ws.receive_json()
            self.assertEqual(sentence["state"], "sentence_start")
            self.assertIn("first_chunk_ms", sentence)

            chunks = [ws.receive_bytes() for _ in range(3)]
            generation = int.from_bytes(chunks[0][4:6], "big")
            for seq, frame in enumerate(chunks):
                self.assertEqual(frame[:4], b"ATTS")
                self.assertEqual(int.from_bytes(frame[4:6], "big"), generation)
                self.assertEqual(int.from_bytes(frame[6:8], "big"), seq)
            self.assertEqual(
                b"".join(f[8:] for f in chunks), b"ID3audio-aaudio-b"
            )
            stop = ws.receive_json()
            self.assertEqual((stop["chunks"], stop["audio_bytes"]), (3, 17))

    def test_device_tts_stays_default_without_stream_provider(self):
        with self.connect(self.make_app()) as ws:
            ws.send_json(hello_message())
            reply = ws.receive_json()
            self.assertFalse(reply["features"]["server_stream_tts"])
            self.assertEqual(reply["features"]["tts_delivery"], "device")
            ws.send_json({"type": "stt", "text": "hello"})
            ws.receive_json()
            start = ws.receive_json()
            self.assertEqual(start["provider"], "device-local")

    def test_server_stream_tts_interrupt_drops_late_chunks(self):
        hello = hello_message()
        hello["config"]["tts_delivery"] = "server"

        async def slow_translate(text, source, target, mode, context=None):
            return "answer"

        with self.connect(
            self.make_app(translate=slow_translate, stream_tts=StubStreamTTS(delay=0.3))
        ) as ws:
            ws.send_json(hello)
            ws.receive_json()
            ws.send_json({"type": "stt", "text": "slow"})
            ws.receive_json()  # stt
            ws.receive_json()  # tts start
            # Abort while the first chunk is still being synthesised.
            ws.send_json({"type": "abort", "reason": "barge-in"})
            msgs = [ws.receive_json() for _ in range(2)]
            self.assertEqual(msgs[0]["reason"], "barge-in")
            self.assertEqual(msgs[1]["type"], "abort")
            ws.send_json({"type": "ping"})
            self.assertEqual(ws.receive_json()["type"], "pong")

    def test_opus_negotiation_and_decode_into_vad(self):
        hello = hello_message("opus")
        with self.connect(self.make_app(opus=StubOpus())) as ws:
            ws.send_json(hello)
            reply = ws.receive_json()
            self.assertEqual(reply["type"], "hello")
            self.assertTrue(reply["features"]["opus"])
            self.assertEqual(reply["features"]["opus_engine"], "stub-opus")
            self.assertEqual(reply["audio_params"]["format"], "opus")

            ws.send_json({"type": "listen", "state": "start"})
            self.assertEqual(ws.receive_json()["state"], "start")
            tone = array("h", [10000] * 320).tobytes()
            silence = bytes(640)
            for _ in range(15):
                ws.send_bytes(b"O" + tone)  # Opus-encoded frames
            for _ in range(45):
                ws.send_bytes(b"O" + silence)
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

    def test_opus_rejected_when_engine_unavailable(self):
        hello = hello_message("opus")
        with self.connect(self.make_app(opus=StubOpus(available=False))) as ws:
            ws.send_json(hello)
            error = ws.receive_json()
            self.assertEqual(error["error"]["code"], "unsupported_audio")

    def test_opus_decode_failure_is_explicit(self):
        class BrokenOpus(StubOpus):
            def decode(self, packet, *, sample_rate=16000):
                raise RuntimeError("corrupt opus packet")

        hello = hello_message("opus")
        with self.connect(self.make_app(opus=BrokenOpus())) as ws:
            ws.send_json(hello)
            ws.receive_json()
            ws.send_json({"type": "listen", "state": "start"})
            ws.receive_json()
            ws.send_bytes(b"O" + array("h", [10000] * 320).tobytes())
            error = ws.receive_json()
            self.assertEqual(error["error"]["code"], "opus_decode_failed")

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
