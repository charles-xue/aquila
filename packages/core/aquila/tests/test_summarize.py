"""Tests for meeting-summary prompt building, parsing and offline fallback."""
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))

from aquila.domain.summarize import (  # noqa: E402
    build_summary_prompt, extractive_summary, parse_summary, transcript_to_lines,
)


def _transcript():
    return [
        {"speaker": "Alice", "original": "We should ship the beta next week.",
         "interpretations": {"zh": "我们应该下周发布测试版。"}},
        {"speaker": "Bob", "original": "I will write the docs.",
         "interpretations": {"zh": "我来写文档。"}},
        {"speaker": "Alice", "original": "Agreed, launch on Friday.",
         "interpretations": {"zh": "同意，周五上线。"}},
    ]


class SummarizeTests(unittest.TestCase):
    def test_transcript_lines_prefer_zh_translation(self):
        lines = transcript_to_lines(_transcript())
        self.assertIn("Alice: 我们应该下周发布测试版。", lines)
        self.assertIn("Bob: 我来写文档。", lines)

    def test_transcript_lines_respect_max_chars(self):
        lines = transcript_to_lines(_transcript(), max_chars=10)
        self.assertEqual(lines, "")

    def test_prompt_has_three_sections(self):
        prompt = build_summary_prompt("Alice: hi")
        for label in ("摘要", "待办", "决策"):
            self.assertIn(label, prompt)
        self.assertIn("Alice: hi", prompt)

    def test_parse_structured_reply(self):
        raw = (
            "摘要: 讨论了发布时间。\n"
            "待办:\n- 写文档\n- 准备发布\n"
            "决策:\n- 周五上线\n"
        )
        parsed = parse_summary(raw)
        self.assertIn("发布时间", parsed["summary"])
        self.assertEqual(parsed["actions"], ["写文档", "准备发布"])
        self.assertEqual(parsed["decisions"], ["周五上线"])

    def test_parse_ignores_none_placeholders(self):
        raw = "摘要: ok\n待办: 无\n决策: 无"
        parsed = parse_summary(raw)
        self.assertEqual(parsed["actions"], [])
        self.assertEqual(parsed["decisions"], [])

    def test_extractive_summary_zero_config(self):
        result = extractive_summary(_transcript())
        self.assertEqual(result["method"], "extractive")
        self.assertIn("3 条发言", result["summary"])
        self.assertIn("Alice", result["summary"])
        self.assertIn("参与", result["summary"])

    def test_extractive_empty(self):
        result = extractive_summary([])
        self.assertEqual(result["summary"], " ".join(result["summary"].split()))
        self.assertEqual(result["actions"], [])


if __name__ == "__main__":
    unittest.main()
