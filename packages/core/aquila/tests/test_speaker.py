"""Unit tests for lightweight speaker attribution (no network)."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

from aquila.domain.speaker import PALETTE, normalize_speaker, speaker_badge, speaker_color


class NormalizeTests(unittest.TestCase):
    def test_basic(self):
        self.assertEqual(normalize_speaker("  张三  "), "张三")

    def test_fallback_when_empty(self):
        self.assertEqual(normalize_speaker("", fallback="Alice"), "Alice")
        self.assertEqual(normalize_speaker(None, fallback="Bob"), "Bob")
        self.assertEqual(normalize_speaker("   "), "匿名")

    def test_clamp_length(self):
        self.assertEqual(len(normalize_speaker("x" * 100)), 40)


class ColorTests(unittest.TestCase):
    def test_in_palette(self):
        for label in ("Alice", "张三", "speaker-2", ""):
            self.assertIn(speaker_color(label), PALETTE)

    def test_stable(self):
        self.assertEqual(speaker_color("Alice"), speaker_color("Alice"))

    def test_different_speakers_mostly_differ(self):
        colors = {speaker_color(f"speaker{i}") for i in range(8)}
        self.assertGreater(len(colors), 1)

    def test_badge_shape(self):
        badge = speaker_badge("Alice")
        self.assertEqual(set(badge), {"name", "color"})
        self.assertEqual(badge["name"], "Alice")
        self.assertIn(badge["color"], PALETTE)


if __name__ == "__main__":
    unittest.main()
