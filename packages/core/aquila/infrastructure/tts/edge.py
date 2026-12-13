"""
Edge Neural TTS adapter — free, keyless, high-quality neural voices.

Borrowed from the Sirius (面试狗) project's approach: the Microsoft Edge
read-aloud endpoint needs no API key. Instead of reimplementing the WebSocket
handshake in Go, this adapter uses the maintained `edge-tts` Python library,
which handles Sec-MS-GEC auth and clock-skew retry internally.

Returns MP3 bytes (audio/mpeg).
"""
from typing import List

from aquila.domain import BaseTTS
from aquila.domain.prosody import Prosody, DEFAULT_PROSODY

# Curated, verified voice ids (subset of Sirius's tested catalogue).
EDGE_VOICES: List[dict] = [
    {"id": "zh-CN-XiaoxiaoNeural", "name": "晓晓（女 · 温暖自然，推荐）", "lang": "zh-CN"},
    {"id": "zh-CN-XiaoyiNeural", "name": "晓伊（女 · 柔和亲切）", "lang": "zh-CN"},
    {"id": "zh-CN-YunxiNeural", "name": "云希（男 · 阳光年轻）", "lang": "zh-CN"},
    {"id": "zh-CN-YunjianNeural", "name": "云健（男 · 沉稳专业）", "lang": "zh-CN"},
    {"id": "zh-CN-YunyangNeural", "name": "云扬（男 · 新闻播音）", "lang": "zh-CN"},
    {"id": "zh-CN-liaoning-XiaobeiNeural", "name": "晓北（女 · 东北方言）", "lang": "zh-CN"},
    {"id": "zh-CN-shaanxi-XiaoniNeural", "name": "晓妮（女 · 陕西方言）", "lang": "zh-CN"},
    {"id": "zh-TW-HsiaoChenNeural", "name": "晓臻（女 · 中国台湾腔）", "lang": "zh-TW"},
    {"id": "zh-HK-HiuGaaiNeural", "name": "晓佳（女 · 中国香港粤语）", "lang": "zh-HK"},
    {"id": "en-GB-SoniaNeural", "name": "Sonia（英式女声）", "lang": "en-GB"},
    {"id": "en-US-JennyNeural", "name": "Jenny（美式女声）", "lang": "en-US"},
    {"id": "en-US-GuyNeural", "name": "Guy（美式男声）", "lang": "en-US"},
    {"id": "en-AU-NatashaNeural", "name": "Natasha（澳式女声）", "lang": "en-AU"},
    {"id": "ja-JP-NanamiNeural", "name": "七海（日语女声）", "lang": "ja-JP"},
    {"id": "ko-KR-SunHiNeural", "name": "Sun-Hi（韩语女声）", "lang": "ko-KR"},
    {"id": "th-TH-PremwadeeNeural", "name": "Premwadee（泰语女声）", "lang": "th-TH"},
    {"id": "th-TH-NiwatNeural", "name": "Niwat（泰语男声）", "lang": "th-TH"},
]

_DEFAULT_VOICE = "zh-CN-XiaoxiaoNeural"


class EdgeTTS(BaseTTS):
    """Keyless neural TTS via the Edge read-aloud websocket."""

    content_type = "audio/mpeg"

    def __init__(self):
        self._communicate_cls = None  # lazily imported so missing dep is a clean error

    def _load(self):
        if self._communicate_cls is None:
            import edge_tts  # optional dependency
            self._communicate_cls = edge_tts.Communicate
        return self._communicate_cls

    async def synthesize(self, text: str, voice: str = "default",
                         prosody: Prosody = None) -> bytes:
        if not text or not text.strip():
            return b""
        if not voice or voice == "default":
            voice = _DEFAULT_VOICE
        prosody = prosody or DEFAULT_PROSODY

        Communicate = self._load()
        # The library accepts "+0%" / "-10%" style rate & pitch overrides.
        comm = Communicate(text, voice, **prosody.to_edge_kwargs())
        audio = bytearray()
        async for chunk in comm.stream():
            if chunk.get("type") == "audio":
                audio.extend(chunk["data"])
        return bytes(audio)

    async def get_voices(self) -> list:
        return EDGE_VOICES
