"""Unit tests for request-scoped terminology context (no network)."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

from aquila.domain.session_context import MAX_TERMS, SessionContext


class ParseTests(unittest.TestCase):
    def test_empty_inputs(self):
        for raw in (None, "", [], {}, "   ", 123):
            self.assertFalse(SessionContext.parse(raw))

    def test_list_bare_terms_kept_verbatim(self):
        ctx = SessionContext.parse(["Pixel", "张三"])
        self.assertEqual(tuple(s for s, _ in ctx.terms), ("Pixel", "张三"))
        for source, target in ctx.terms:
            self.assertEqual(source, target)

    def test_comma_separated_string(self):
        ctx = SessionContext.parse("Pixel, 张三")
        self.assertEqual(len(ctx.terms), 2)

    def test_arrow_explicit_target(self):
        ctx = SessionContext.parse("张三=>Zhang San")
        self.assertEqual(ctx.terms, (("张三", "Zhang San"),))

    def test_dict_form(self):
        ctx = SessionContext.parse({"张三": "Zhang San"})
        self.assertEqual(ctx.terms, (("张三", "Zhang San"),))

    def test_longest_first_order(self):
        ctx = SessionContext.parse(["AI", "AI 模型"])
        self.assertEqual(ctx.terms[0][0], "AI 模型")

    def test_dedupe_keeps_first_target(self):
        ctx = SessionContext.parse(["张三=>Zhang", "张三=>San"])
        self.assertEqual(ctx.terms, (("张三", "Zhang"),))

    def test_clamp_count_and_length(self):
        ctx = SessionContext.parse([f"term{i}" for i in range(MAX_TERMS + 20)])
        self.assertLessEqual(len(ctx.terms), MAX_TERMS)
        ctx2 = SessionContext.parse(["x" * 500])
        self.assertEqual(len(ctx2.terms[0][0]), 64)

    def test_reject_placeholder_collision(self):
        ctx = SessionContext.parse(["AQCTX0ZZ", "AQTRM1ZZ", "ok"])
        self.assertEqual(tuple(s for s, _ in ctx.terms), ("ok",))


class ApplyRestoreTests(unittest.TestCase):
    def test_roundtrip_bare_term(self):
        ctx = SessionContext.parse(["张三"])
        masked, used = ctx.apply("张三今天来了")
        self.assertNotIn("张三", masked)
        self.assertEqual(SessionContext.restore(masked, used), "张三今天来了")

    def test_explicit_target_rendering(self):
        ctx = SessionContext.parse(["张三=>Zhang San"])
        masked, used = ctx.apply("张三今天来了")
        self.assertNotIn("张三", masked)
        self.assertEqual(SessionContext.restore(masked, used), "Zhang San今天来了")

    def test_no_terms_is_noop(self):
        masked, used = SessionContext.parse(None).apply("hello")
        self.assertEqual(masked, "hello")
        self.assertEqual(used, {})
        self.assertEqual(SessionContext.restore(masked, used), "hello")

    def test_multiple_terms(self):
        ctx = SessionContext.parse(["Pixel", "张三=>Zhang San"])
        masked, used = ctx.apply("Pixel 和 张三")
        self.assertNotIn("Pixel", masked)
        self.assertNotIn("张三", masked)
        self.assertEqual(SessionContext.restore(masked, used), "Pixel 和 Zhang San")

    def test_mask_prefix_distinct_from_glossary(self):
        """Context tokens must not collide with glossary's AQTRM<n>ZZ format."""
        ctx = SessionContext.parse(["张三"])
        masked, used = ctx.apply("张三")
        self.assertTrue(all(t.startswith("AQCTX") for t in used))
        self.assertFalse(any(t.startswith("AQTRM") for t in used))


if __name__ == "__main__":
    unittest.main()
