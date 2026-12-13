"""Tests for dependency-free language detection (``auto`` source language)."""
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))

from aquila.domain.langdetect import detect_language, resolve_source_lang  # noqa: E402


class DetectLanguageTests(unittest.TestCase):
    def test_script_detection(self):
        cases = {
            "你好世界，今天天气很好": "zh",
            "こんにちは世界です": "ja",
            "안녕하세요 세계": "ko",
            "สวัสดีครับ วันนี้อากาศดีมาก": "th",
            "Привет мир": "ru",
            "مرحبا بالعالم": "ar",
        }
        for text, expected in cases.items():
            with self.subTest(text=text):
                self.assertEqual(detect_language(text), expected)

    def test_latin_hints(self):
        self.assertEqual(detect_language("bonjour merci vous allez bien"), "fr")
        self.assertEqual(detect_language("hallo danke und wie geht es"), "de")
        self.assertEqual(detect_language("hola gracias y como estas"), "es")

    def test_empty_defaults(self):
        self.assertEqual(detect_language(""), "en")
        self.assertEqual(detect_language("   ", default="zh"), "zh")
        self.assertEqual(detect_language("xyzzy unknown"), "en")

    def test_kana_beats_han_for_japanese(self):
        # Japanese often mixes kanji (Han) with kana; kana must win.
        self.assertEqual(detect_language("今日はいい天気ですね"), "ja")


class ResolveSourceLangTests(unittest.TestCase):
    def test_auto_resolves(self):
        self.assertEqual(resolve_source_lang("auto", "你好世界"), "zh")
        self.assertEqual(resolve_source_lang("AUTODETECT", "こんにちは"), "ja")
        self.assertEqual(resolve_source_lang("", "안녕"), "ko")
        self.assertEqual(resolve_source_lang("auto", "ขอบคุณครับ"), "th")

    def test_explicit_code_passthrough(self):
        self.assertEqual(resolve_source_lang("en", "你好"), "en")
        self.assertEqual(resolve_source_lang("fr", "hello"), "fr")

    def test_custom_default(self):
        self.assertEqual(resolve_source_lang("auto", "", default="zh"), "zh")


if __name__ == "__main__":
    unittest.main()
