"""Tests for text-level wake-word / command detection (RealtimeSTT idea)."""

from __future__ import annotations

import unittest

from aquila.domain.wake_word import (
    WakeWordDetector,
    normalize_aliases,
    normalize_text,
)


class TestNormalize(unittest.TestCase):
    def test_normalize_text_keeps_cjk_and_letters(self):
        self.assertEqual(normalize_text("Hey, JARVIS! 你好"), "hey jarvis 你好")

    def test_custom_aliases_normalized(self):
        m = normalize_aliases({"nova": ["Nova", "诺瓦", "NO-VA"]})
        self.assertIn("nova", m)
        self.assertIn("诺瓦", m["nova"])
        self.assertIn("no va", m["nova"])


class TestConfirmation(unittest.TestCase):
    def test_single_frame_does_not_arm(self):
        d = WakeWordDetector(wake_words=("jarvis",), confirm_frames=2)
        self.assertEqual(d.feed("jarvis", 0.0), [])
        self.assertEqual(d.state, "listening")

    def test_two_consecutive_frames_arm(self):
        d = WakeWordDetector(wake_words=("jarvis",), confirm_frames=2)
        d.feed("jarvis", 0.0)
        ev = d.feed("hey jarvis listen", 0.5)
        self.assertEqual(len(ev), 1)
        self.assertEqual(ev[0].kind, "wake")
        self.assertEqual(ev[0].word, "jarvis")
        self.assertEqual(d.state, "armed")

    def test_non_consecutive_frames_do_not_arm(self):
        d = WakeWordDetector(wake_words=("jarvis",), confirm_frames=2)
        d.feed("jarvis", 0.0)
        d.feed("just noise", 0.5)  # resets pending
        ev = d.feed("jarvis", 1.0)
        self.assertEqual(ev, [])
        self.assertEqual(d.state, "listening")

    def test_different_words_do_not_stack(self):
        d = WakeWordDetector(wake_words=("jarvis", "computer"), confirm_frames=2)
        d.feed("jarvis", 0.0)
        d.feed("computer", 0.5)
        self.assertEqual(d.state, "listening")

    def test_confirm_frames_one(self):
        d = WakeWordDetector(wake_words=("translate",), confirm_frames=1)
        ev = d.feed("开始翻译", 0.0)
        self.assertEqual(len(ev), 1)
        self.assertEqual(ev[0].word, "translate")


class TestArmedState(unittest.TestCase):
    def test_command_emitted_and_reset(self):
        d = WakeWordDetector(wake_words=("jarvis",), confirm_frames=1)
        d.feed("jarvis", 0.0)
        ev = d.feed("stop please", 1.0)
        self.assertEqual(len(ev), 1)
        self.assertEqual(ev[0].kind, "command")
        self.assertEqual(ev[0].word, "stop")
        self.assertEqual(d.state, "listening")

    def test_no_command_stays_armed(self):
        d = WakeWordDetector(wake_words=("jarvis",), confirm_frames=1)
        d.feed("jarvis", 0.0)
        self.assertEqual(d.feed("blah blah", 1.0), [])
        self.assertEqual(d.state, "armed")

    def test_timeout_returns_to_listening(self):
        d = WakeWordDetector(wake_words=("jarvis",), confirm_frames=1, arm_timeout=2.0)
        d.feed("jarvis", 0.0)
        ev = d.feed("silence", 3.0)
        self.assertEqual(len(ev), 1)
        self.assertEqual(ev[0].kind, "timeout")
        self.assertEqual(d.state, "listening")

    def test_after_timeout_wake_works_again(self):
        d = WakeWordDetector(wake_words=("jarvis",), confirm_frames=1, arm_timeout=2.0)
        d.feed("jarvis", 0.0)
        d.feed("nothing", 3.0)  # timeout, reset
        ev = d.feed("jarvis", 4.0)
        self.assertEqual(ev[0].kind, "wake")


class TestFeedAll(unittest.TestCase):
    def test_full_flow(self):
        d = WakeWordDetector(wake_words=("translate",), confirm_frames=2, arm_timeout=5.0)
        frames = [
            ("帮我翻译", 0.0),
            ("帮我翻译这句话", 0.3),   # wake
            ("the weather is nice", 1.0),  # armed, no command
            ("停止", 1.5),             # command
        ]
        ev = d.feed_all(frames)
        self.assertEqual([e.kind for e in ev], ["wake", "command"])

    def test_custom_wake_and_command(self):
        d = WakeWordDetector(
            wake_words=("nova",),
            aliases={"nova": ["诺瓦", "nova"]},
            commands={"cancel": ["取消", "cancel"]},
            confirm_frames=1,
        )
        d.feed("诺瓦", 0.0)
        ev = d.feed("取消", 1.0)
        # custom commands replace defaults, so "取消" is a command
        self.assertEqual(len(ev), 1)
        self.assertEqual(ev[0].word, "cancel")

    def test_invalid_config(self):
        with self.assertRaises(ValueError):
            WakeWordDetector(confirm_frames=0)
        with self.assertRaises(ValueError):
            WakeWordDetector(arm_timeout=0)


if __name__ == "__main__":
    unittest.main()
