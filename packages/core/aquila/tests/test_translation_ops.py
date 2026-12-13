import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

from aquila.domain.translation_ops import (
    align_multilingual,
    board_group,
    compare_baseline,
    export_conversation,
    set_baseline,
    transition_status,
)


class TranslationOpsTests(unittest.TestCase):
    def test_baseline_regression_detection(self):
        base = set_baseline({"c1": 0.8, "c2": 0.6, "c3": 0.9})
        rep = compare_baseline(base, {"c1": 0.7, "c2": 0.6, "c3": 0.95})
        self.assertEqual(len(rep["regressions"]), 1)
        self.assertEqual(rep["regressions"][0]["case_id"], "c1")
        self.assertEqual(len(rep["improvements"]), 1)
        self.assertEqual(rep["stable"], 1)
        self.assertFalse(rep["healthy"])

    def test_baseline_healthy(self):
        base = set_baseline({"c1": 0.8})
        rep = compare_baseline(base, {"c1": 0.81})
        self.assertTrue(rep["healthy"])
        self.assertEqual(rep["stable"], 1)

    def test_conversation_export_formats(self):
        turns = [
            {"speaker": "A", "source": "你好", "translation": "Hello", "ts": "00:01"},
            {"speaker": "B", "source": "再见", "translation": "Bye", "ts": "00:05"},
        ]
        out = export_conversation(turns)
        self.assertEqual(out["count"], 2)
        self.assertEqual(len(out["jsonl"].splitlines()), 2)
        self.assertIn("speaker", out["csv"])
        self.assertIn("Hello", out["csv"])

    def test_transition_status_legal_and_illegal(self):
        self.assertEqual(transition_status("open", "in_progress"), "in_progress")
        self.assertEqual(transition_status("in_progress", "done"), "done")
        with self.assertRaises(ValueError):
            transition_status("open", "done")
        with self.assertRaises(ValueError):
            transition_status("bogus", "done")

    def test_board_grouping(self):
        items = [
            {"id": "t1", "status": "open"},
            {"id": "t2", "status": "done"},
            {"id": "t3", "status": "weird"},
        ]
        board = board_group(items)
        self.assertEqual(len(board["open"]), 2)  # t1 + 未知状态 t3
        self.assertEqual(len(board["done"]), 1)

    def test_multilingual_alignment(self):
        segs = [
            {"source": "你好", "translations": {"en": "Hello", "ja": "こんにちは"}},
            {"source": "谢谢", "translations": {"en": "Thanks"}},
        ]
        rep = align_multilingual(segs, ["en", "ja"])
        self.assertEqual(len(rep["rows"]), 2)
        self.assertEqual(rep["coverage"]["en"], 1.0)
        self.assertEqual(rep["coverage"]["ja"], 0.5)
        self.assertFalse(rep["complete"])
        self.assertEqual(rep["rows"][1]["translations"][1]["text"], "")


if __name__ == "__main__":
    unittest.main()
