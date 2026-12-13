"""Tests for the free Edge TTS provider, TTS routing and non-blocking offline init."""
import asyncio
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / "packages" / "core"))

from aquila.domain import escape_xml_text, infer_lang_from_voice  # noqa: E402
from aquila.infrastructure.tts import (  # noqa: E402
    TTSManager, AzureTTS, AliyunTTS, BaiduTTS, EdgeTTS,
)
from aquila.infrastructure.translators.offline import OfflineTranslator  # noqa: E402


class DomainHelpers(unittest.TestCase):
    def test_xml_escape(self):
        self.assertEqual(
            escape_xml_text('<a & "b">\''),
            '&lt;a &amp; &quot;b&quot;&gt;&apos;',
        )

    def test_lang_inference(self):
        self.assertEqual(infer_lang_from_voice("zh-CN-XiaoxiaoNeural"), "zh-CN")
        self.assertEqual(infer_lang_from_voice("en-US-JennyNeural"), "en-US")
        self.assertEqual(infer_lang_from_voice("no-dashes"), "zh-CN")


class TTSManagerTests(unittest.TestCase):
    def setUp(self):
        self.m = TTSManager()

    def test_all_providers_registered(self):
        for name in ("webspeech", "edge", "volcengine", "aliyun", "baidu", "azure"):
            self.assertIn(name, self.m.providers)

    def test_content_types(self):
        self.assertEqual(self.m.content_type_for("edge"), "audio/mpeg")
        self.assertEqual(self.m.content_type_for("aliyun"), "audio/mpeg")
        self.assertEqual(self.m.content_type_for("azure"), "audio/mpeg")
        self.assertEqual(self.m.content_type_for("webspeech"), "audio/wav")
        self.assertEqual(self.m.content_type_for("volcengine"), "audio/wav")

    def test_build_provider_routes_credentials(self):
        self.assertIsInstance(self.m._build_provider("edge", {}), EdgeTTS)
        az = self.m._build_provider("azure", {"subscription_key": "K", "region": "westeurope"})
        self.assertIsInstance(az, AzureTTS)
        self.assertEqual(az.subscription_key, "K")
        self.assertEqual(az.region, "westeurope")
        al = self.m._build_provider("aliyun", {"api_key": "DS"})
        self.assertIsInstance(al, AliyunTTS)
        self.assertEqual(al.api_key, "DS")
        bd = self.m._build_provider("baidu", {"api_key": "K", "secret_key": "S"})
        self.assertIsInstance(bd, BaiduTTS)
        self.assertEqual(bd.secret_key, "S")

    def test_get_voices_does_not_mutate_global(self):
        before = self.m.current_provider
        asyncio.run(self.m.get_voices(provider_name="edge"))
        asyncio.run(self.m.get_voices(provider_name="azure"))
        self.assertEqual(self.m.current_provider, before)

    def test_edge_voices_are_keyless(self):
        voices = asyncio.run(EdgeTTS().get_voices())
        self.assertTrue(any(v["id"] == "zh-CN-XiaoxiaoNeural" for v in voices))
        self.assertGreaterEqual(len(voices), 10)

    def test_missing_credentials_return_empty_not_raise(self):
        # No keys configured: providers degrade gracefully to b"" (the HTTP
        # layer turns that into a 502), never throw.
        self.assertEqual(asyncio.run(AzureTTS().synthesize("hi")), b"")
        self.assertEqual(asyncio.run(AliyunTTS().synthesize("hi")), b"")
        self.assertEqual(asyncio.run(BaiduTTS().synthesize("hi")), b"")


class OfflineTranslatorTests(unittest.TestCase):
    def test_initial_status(self):
        o = OfflineTranslator()
        self.assertEqual(o.status()["status"], "idle")
        self.assertFalse(o.status()["initialized"])

    def test_translate_without_init_returns_mock_and_starts_bg(self):
        o = OfflineTranslator()
        out = asyncio.run(o.translate("hi", "en", "zh"))
        self.assertEqual(out, "[OFFLINE] hi")
        # Background init was scheduled (argostranslate absent -> may finish
        # fast), but the first translate call must never block on a download.
        self.assertIn(o.status()["status"], ("initializing", "ready", "unavailable", "error"))


if __name__ == "__main__":
    unittest.main()
