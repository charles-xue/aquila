"""Tests for parse-only device-control intent (xiaozhi MCP design, no execution)."""

import unittest

from aquila.domain.device_intent import (
    Intent,
    parse_intent,
    parse_intents,
)


class TestParseIntent(unittest.TestCase):
    def test_light_on(self):
        i = parse_intent("开灯")
        self.assertIsNotNone(i)
        self.assertEqual(i.namespace, "light")
        self.assertEqual(i.method, "on")
        self.assertGreater(i.confidence, 0.5)

    def test_volume_up_chinese(self):
        i = parse_intent("声音大点")
        self.assertIsNotNone(i)
        self.assertEqual(i.namespace, "volume")
        self.assertEqual(i.method, "up")

    def test_volume_set_with_number(self):
        i = parse_intent("音量设为 30%")
        self.assertIsNotNone(i)
        self.assertEqual(i.method, "set")
        self.assertEqual(i.arguments.get("value"), 30.0)
        self.assertIn("unit", i.arguments)

    def test_aircon_temperature(self):
        i = parse_intent("空调调到 26 度")
        self.assertIsNotNone(i)
        self.assertEqual(i.namespace, "aircon")
        self.assertEqual(i.arguments.get("temperature"), 26.0)

    def test_english_alias(self):
        i = parse_intent("lights off")
        self.assertIsNotNone(i)
        self.assertEqual(i.namespace, "light")
        self.assertEqual(i.method, "off")

    def test_media_pause(self):
        i = parse_intent("暂停播放")
        self.assertIsNotNone(i)
        self.assertEqual(i.namespace, "media")
        self.assertEqual(i.method, "pause")

    def test_no_intent(self):
        self.assertIsNone(parse_intent("今天天气不错"))
        self.assertIsNone(parse_intent(""))

    def test_highest_confidence_wins(self):
        i = parse_intent("开灯，音量调大")
        self.assertIsNotNone(i)
        # "音量调大" (4 chars) scores higher than "开灯" (2 chars).
        self.assertEqual(i.namespace, "volume")

    def test_parse_only_dict(self):
        i = parse_intent("关灯")
        d = i.to_dict()
        self.assertFalse(d["executable"])
        self.assertIn("confidence", d)
        self.assertIn("evidence", d)
        self.assertEqual(d["namespace"], "light")


class TestParseIntents(unittest.TestCase):
    def test_filters_unrecognised_and_low_confidence(self):
        out = parse_intents(["开灯", "今天天气不错", "静音", "next"])
        self.assertEqual(len(out), 3)
        self.assertEqual([x["namespace"] for x in out], ["light", "volume", "media"])

    def test_empty(self):
        self.assertEqual(parse_intents([]), [])


if __name__ == "__main__":
    unittest.main()
