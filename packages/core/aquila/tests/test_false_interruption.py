import unittest

from aquila.domain.false_interruption import (
    FalseInterruptionGuard, InterruptionDecision, SuspendedReply,
    count_interruption_words,
)


class WordCountTests(unittest.TestCase):
    def test_whitespace_scripts(self):
        self.assertEqual(count_interruption_words("hello world"), 2)
        self.assertEqual(count_interruption_words("  hello   world  "), 2)

    def test_cjk_counts_each_character(self):
        self.assertEqual(count_interruption_words("你好世界"), 4)
        self.assertEqual(count_interruption_words("等一下"), 3)

    def test_mixed_script(self):
        self.assertEqual(count_interruption_words("hello 你好"), 3)

    def test_punctuation_and_apostrophes(self):
        self.assertEqual(count_interruption_words("don't stop, please!"), 3)
        self.assertEqual(count_interruption_words("...!!!"), 0)

    def test_empty(self):
        self.assertEqual(count_interruption_words(""), 0)
        self.assertEqual(count_interruption_words(None), 0)


class GuardPolicyTests(unittest.TestCase):
    def test_default_policy_aborts_immediately(self):
        # Legacy behaviour: min_words=0 means every barge-in is real.
        g = FalseInterruptionGuard()
        self.assertEqual(g.suspend("t1", "still speaking"), InterruptionDecision.DISCARD)
        self.assertIsNone(g.suspended)

    def test_suspend_then_resume_on_noise(self):
        g = FalseInterruptionGuard(min_words=2)
        self.assertEqual(g.suspend("t1", "剩余文本"), InterruptionDecision.SUSPENDED)
        self.assertEqual(g.suspended.remaining_text, "剩余文本")
        # One CJK character + ellipsis = a cough-like fragment.
        self.assertEqual(g.resolve("t1", "嗯..."), InterruptionDecision.RESUME)
        self.assertIsNone(g.suspended)

    def test_real_interruption_discards(self):
        g = FalseInterruptionGuard(min_words=2)
        g.suspend("t1", "剩余文本")
        self.assertEqual(g.resolve("t1", "等一下我有问题"), InterruptionDecision.DISCARD)
        self.assertIsNone(g.suspended)

    def test_late_transcript_for_other_turn_ignored(self):
        g = FalseInterruptionGuard(min_words=2)
        g.suspend("t2")
        self.assertEqual(g.resolve("t1", "hello"), InterruptionDecision.SUSPENDED)
        self.assertIsNotNone(g.suspended)
        # The correct turn can still settle it afterwards.
        self.assertEqual(g.resolve("t2", "hi"), InterruptionDecision.RESUME)

    def test_expiry_falls_back_to_discard(self):
        g = FalseInterruptionGuard(min_words=2, timeout_s=3.0)
        g.suspend("t1", now=100.0)
        self.assertEqual(g.expire(now=101.0), InterruptionDecision.SUSPENDED)
        self.assertEqual(g.expire(now=103.5), InterruptionDecision.DISCARD)
        self.assertIsNone(g.suspended)

    def test_new_barge_in_replaces_old_suspension(self):
        g = FalseInterruptionGuard(min_words=2)
        g.suspend("t1", "old")
        g.suspend("t2", "new")
        self.assertEqual(g.suspended.turn_id, "t2")
        self.assertEqual(g.suspended.remaining_text, "new")

    def test_clear(self):
        g = FalseInterruptionGuard(min_words=2)
        g.suspend("t1")
        g.clear()
        self.assertIsNone(g.suspended)
        self.assertEqual(g.resolve("t1", "hello"), InterruptionDecision.DISCARD)

    def test_negative_threshold_is_clamped_to_legacy(self):
        g = FalseInterruptionGuard(min_words=-5)
        self.assertEqual(g.min_words, 0)
        self.assertEqual(g.suspend("t1"), InterruptionDecision.DISCARD)


class SuspendedReplyTests(unittest.TestCase):
    def test_dataclass_shape(self):
        r = SuspendedReply("t1", "abc", started_at=1.0)
        self.assertEqual(r.turn_id, "t1")
        self.assertEqual(r.remaining_text, "abc")
        self.assertEqual(r.started_at, 1.0)


if __name__ == "__main__":
    unittest.main()
