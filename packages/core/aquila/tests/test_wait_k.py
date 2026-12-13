import unittest

from aquila.domain.wait_k import (
    BOUNDARY_PUNCT,
    ChunkDecision,
    WaitKPolicy,
    compare_wait_k,
)


class TestWaitKPolicy(unittest.TestCase):
    def test_waits_k_before_first_output(self):
        p = WaitKPolicy(k=3)
        p.feed(["我", "今天", "去"])
        self.assertEqual(p.n_source, 3)
        self.assertEqual(p.allowed_tokens(), 1)
        dec = p.should_emit()
        self.assertTrue(dec.can_emit)
        self.assertEqual(dec.allowed_tokens, 1)

    def test_no_output_before_threshold(self):
        p = WaitKPolicy(k=5)
        p.feed(["我", "今天"])
        dec = p.should_emit()
        self.assertFalse(dec.can_emit)
        self.assertEqual(dec.allowed_tokens, 0)

    def test_one_more_token_per_source(self):
        p = WaitKPolicy(k=2)
        p.feed(["a", "b"])  # allowed=1
        self.assertEqual(p.allowed_tokens(), 1)
        p.feed(["c"])  # allowed=2
        self.assertEqual(p.allowed_tokens(), 2)
        p.feed(["d", "e"])  # allowed=4
        self.assertEqual(p.allowed_tokens(), 4)

    def test_commit_limited_by_quota(self):
        p = WaitKPolicy(k=3)
        p.feed(["我", "今天", "去", "学校"])
        self.assertEqual(p.pending(), 2)
        self.assertEqual(p.commit(5), 2)
        self.assertEqual(p.emitted, 2)
        self.assertEqual(p.pending(), 0)

    def test_boundary_detection(self):
        p = WaitKPolicy(k=2)
        p.feed(["他说", "你好。"])
        self.assertTrue(p.last_token_is_boundary())
        p.reset()
        p.feed(["他说", "你好"])
        self.assertFalse(p.last_token_is_boundary())

    def test_require_boundary(self):
        p = WaitKPolicy(k=2)
        p.feed(["a", "b", "c"])  # pending=2, no boundary
        dec = p.emit_until_boundary()
        self.assertFalse(dec.can_emit)
        self.assertIn("边界", dec.reason)
        p.feed("d。")
        dec2 = p.emit_until_boundary()
        self.assertTrue(dec2.can_emit)
        self.assertTrue(dec2.at_boundary)

    def test_closing_chunk_at_end_punct(self):
        # 最后一个源 token 自带句末标点，且配额已用尽 -> 仍输出收尾块。
        p = WaitKPolicy(k=2)
        p.feed(["a", "b。"])  # allowed=1, boundary=True
        p.commit(1)  # pending=0
        dec = p.should_emit()
        self.assertTrue(dec.can_emit)
        self.assertIn("收尾", dec.reason)

        # 无标点且配额用尽 -> 不输出。
        q = WaitKPolicy(k=2)
        q.feed(["a", "b"])  # allowed=1
        q.commit(1)
        self.assertFalse(q.should_emit().can_emit)

    def test_proxies(self):
        p = WaitKPolicy(k=4)
        self.assertEqual(p.latency_proxy(), 4.0)
        self.assertAlmostEqual(p.stability_proxy(), 0.4, places=3)

    def test_invalid_k(self):
        with self.assertRaises(ValueError):
            WaitKPolicy(k=0)

    def test_reset(self):
        p = WaitKPolicy(k=2)
        p.feed(["a", "b", "c"])
        p.commit(1)
        p.reset()
        self.assertEqual(p.n_source, 0)
        self.assertEqual(p.emitted, 0)
        self.assertEqual(p.history, [])


class TestCompareWaitK(unittest.TestCase):
    def test_compare(self):
        rows = compare_wait_k([1, 3, 5], 10)
        self.assertEqual(len(rows), 3)
        self.assertEqual(rows[0]["k"], 1)
        self.assertEqual(rows[0]["allowed_tokens"], 10)
        self.assertEqual(rows[2]["allowed_tokens"], 6)
        self.assertLess(rows[0]["stability_proxy"], rows[2]["stability_proxy"])

    def test_skips_invalid(self):
        self.assertEqual(compare_wait_k([0, -1, 2], 5), [
            {"k": 2, "latency_proxy": 2.0, "stability_proxy": 0.2,
             "allowed_tokens": 4, "first_output_after": 2}
        ])


if __name__ == "__main__":
    unittest.main()
