"""Unit tests for pure dialogue domain logic (no network, no LLM)."""
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))

from aquila.domain.dialogue import (  # noqa: E402
    DialogueMemory, MAX_REPLY_CHARS, build_system_prompt, normalize_reply,
)


class DialogueDomainTests(unittest.TestCase):
    def test_system_prompt_is_short_bilingual_safe_and_clamps_persona(self):
        zh = build_system_prompt("你叫小熊", "zh")
        self.assertIn("中文", zh)
        self.assertIn("小熊", zh)
        self.assertIn("简短", zh)
        en = build_system_prompt("你叫小熊", "en")
        self.assertIn("English", en)
        huge = build_system_prompt("角" * 5000, "zh")
        self.assertLessEqual(len(huge), 400)

    def test_normalize_reply_strips_markdown_and_bullets(self):
        raw = "# 标题\n**你好**，`小熊`\n- 第一点\n> 引用"
        out = normalize_reply(raw)
        self.assertNotIn("#", out)
        self.assertNotIn("**", out)
        self.assertNotIn("`", out)
        self.assertNotIn("引用", out.split("第一点")[0][-1:] or "引用")  # decoration gone
        self.assertIn("你好", out)
        self.assertIn("第一点", out)

    def test_normalize_reply_collapses_whitespace_and_handles_empty(self):
        self.assertEqual(normalize_reply("  hello \n\n  world  "), "hello world")
        self.assertEqual(normalize_reply(""), "")
        self.assertEqual(normalize_reply(None), "")

    def test_normalize_reply_clamps_length(self):
        out = normalize_reply("字" * 1000)
        self.assertLessEqual(len(out), MAX_REPLY_CHARS)

    def test_normalize_reply_prefers_sentence_boundary(self):
        # Build a reply whose first 240 chars would cut mid-sentence but which
        # has a full stop shortly before the limit.
        text = ("这是一句完整的话。" * 30)
        out = normalize_reply(text, max_chars=100)
        self.assertLessEqual(len(out), 100)
        self.assertTrue(out.endswith("。"), out)

    def test_memory_builds_openai_messages(self):
        mem = DialogueMemory(system_prompt="你是小熊")
        mem.add("你好", "你好呀")
        msgs = mem.build("今天天气如何")
        self.assertEqual([m["role"] for m in msgs],
                         ["system", "user", "assistant", "user"])
        self.assertEqual(msgs[-1]["content"], "今天天气如何")
        self.assertEqual(msgs[0]["content"], "你是小熊")

    def test_memory_bounds_turns_and_chars(self):
        mem = DialogueMemory(max_turns=2, max_chars=10_000)
        for i in range(10):
            mem.add(f"u{i}", f"a{i}")
        self.assertEqual(len(mem.turns), 2)
        self.assertEqual(mem.turns[-1], ("u9", "a9"))

        small = DialogueMemory(max_turns=100, max_chars=20)
        for i in range(20):
            small.add("用户说了一句比较长的话", "助手回答也比较长")
        self.assertLessEqual(small._size(), 20)

    def test_memory_user_template_and_clear(self):
        mem = DialogueMemory()
        msgs = mem.build("hi", user_template="用户说：{text}")
        self.assertEqual(msgs[-1]["content"], "用户说：hi")
        mem.add("hi", "hello")
        mem.clear()
        self.assertEqual(mem.turns, [])

    def test_memory_clamps_untrusted_input(self):
        # Give a generous budget so the single oversized turn survives trimming,
        # letting us assert the per-field clamp directly.
        mem = DialogueMemory(max_chars=5000)
        mem.add("字" * 99999, "答" * 99999)
        self.assertEqual(len(mem.turns), 1)
        self.assertLessEqual(len(mem.turns[0][0]), 2000)
        self.assertLessEqual(len(mem.turns[0][1]), MAX_REPLY_CHARS)


if __name__ == "__main__":
    unittest.main()
