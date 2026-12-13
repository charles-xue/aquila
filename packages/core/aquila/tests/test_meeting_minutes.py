import unittest

from aquila.domain.meeting_minutes import build_minutes, minutes_to_markdown


class MeetingMinutesTests(unittest.TestCase):
    def setUp(self):
        self.record = {
            "id": 9, "room_id": "procurement-review", "created_at": "2026-12-13T08:00:00",
            "participants": [{"name": "Alice"}, {"name": "Bob"}],
            "transcript": [
                {"at": 0.0, "speaker": "Alice", "source_lang": "en", "original": "We decided to use the offline model.",
                 "interpretations": {"zh": "我们决定采用离线模型。"}},
                {"at": 12.0, "speaker": "Bob", "source_lang": "zh", "original": "请张三在下周三前提交报价。",
                 "interpretations": {"en": "Zhang San will submit the quotation by next Wednesday."}},
                {"at": 25.0, "speaker": "Alice", "source_lang": "en", "original": "Does the price still need confirmation?",
                 "interpretations": {"zh": "价格是否还需要确认？"}},
            ],
        }

    def test_extracts_bilingual_decisions_actions_and_open_questions(self):
        minutes = build_minutes(self.record)
        self.assertEqual(minutes["stats"]["turns"], 3)
        self.assertEqual(minutes["stats"]["duration_seconds"], 25)
        self.assertEqual(len(minutes["decisions"]), 1)
        self.assertEqual(minutes["decisions"][0]["translation"], "我们决定采用离线模型。")
        self.assertEqual(minutes["action_items"][0]["owner"], "张三")
        self.assertEqual(minutes["action_items"][0]["due"], "下周三")
        self.assertEqual(len(minutes["open_items"]), 1)
        self.assertIn("商务与预算", minutes["topics"])
        self.assertEqual(len(minutes["summary"]), 3)

    def test_markdown_contains_reviewable_evidence(self):
        markdown = minutes_to_markdown(build_minutes(self.record))
        self.assertIn("## 行动项", markdown)
        self.assertIn("**张三**", markdown)
        self.assertIn("We decided to use the offline model. / 我们决定采用离线模型。", markdown)
        self.assertIn("请人工确认", markdown)

    def test_rejects_empty_session(self):
        with self.assertRaises(ValueError):
            build_minutes({"room_id": "empty", "transcript": []})


if __name__ == "__main__":
    unittest.main()
