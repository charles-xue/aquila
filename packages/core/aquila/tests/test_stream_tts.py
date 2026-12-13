"""Unit tests for the streaming TTS port and Edge adapter (no network)."""
import asyncio
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / "packages" / "core"))

from aquila.infrastructure.tts.stream import EdgeStreamTTS  # noqa: E402


class FakeChunkStream:
    """Async iterator standing in for edge_tts Communicate.stream()."""

    def __init__(self, chunks):
        self._chunks = chunks

    async def stream(self):
        for chunk in self._chunks:
            yield chunk


class FakeCommunicate:
    instances: list[FakeChunkStream] = []

    def __init__(self, text, voice, **kwargs):
        self.text, self.voice, self.kwargs = text, voice, kwargs
        self._stream = FakeChunkStream([
            {"type": "WordBoundary", "data": b"ignore"},
            {"type": "audio", "data": b"chunk-1"},
            {"type": "audio", "data": b"chunk-2"},
        ])
        FakeCommunicate.instances.append(self._stream)

    def stream(self):
        return self._stream.stream()


class StreamTTSTests(unittest.TestCase):
    def test_stream_yields_only_audio_chunks(self):
        tts = EdgeStreamTTS()
        tts._communicate_cls = FakeCommunicate
        FakeCommunicate.instances.clear()

        async def run():
            chunks = [c async for c in tts.stream("你好", "zh-CN-XiaoxiaoNeural")]
            return chunks

        chunks = asyncio.run(run())
        self.assertEqual(chunks, [b"chunk-1", b"chunk-2"])
        self.assertTrue(tts.available())

    def test_empty_text_yields_nothing(self):
        tts = EdgeStreamTTS()
        tts._communicate_cls = FakeCommunicate
        self.assertEqual(asyncio.run(self._collect(tts, "")), [])

    def test_default_voice_applied(self):
        tts = EdgeStreamTTS()
        tts._communicate_cls = FakeCommunicate
        asyncio.run(self._collect(tts, "hi"))
        self.assertTrue(FakeCommunicate.instances)

    @staticmethod
    async def _collect(tts, text):
        return [c async for c in tts.stream(text)]

    def test_capability_reports_content_type(self):
        tts = EdgeStreamTTS()
        tts._communicate_cls = FakeCommunicate
        cap = tts.capability()
        self.assertEqual(cap["content_type"], "audio/mpeg")
        self.assertTrue(cap["available"])


if __name__ == "__main__":
    unittest.main()
