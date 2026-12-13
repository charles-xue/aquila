import unittest

from aquila.domain.quality_eval import (
    tokenize, bleu_score, term_retention, evaluate_case, evaluate_suite,
    builtin_golden, BUILTIN_GOLDEN,
)


class TokenizeTests(unittest.TestCase):
    def test_latin_words_lower(self):
        self.assertEqual(tokenize("Hello World"), ["hello", "world"])

    def test_cjk_per_char(self):
        self.assertEqual(tokenize("报价确认"), ["报", "价", "确", "认"])

    def test_empty(self):
        self.assertEqual(tokenize(""), [])


class BleuTests(unittest.TestCase):
    def test_identical_is_one(self):
        s = bleu_score("the contract has been signed", "the contract has been signed")
        self.assertAlmostEqual(s["bleu"], 1.0, places=3)
        self.assertEqual(s["bp"], 1.0)

    def test_completely_different_is_low(self):
        s = bleu_score("the contract has been signed", "完全不相关的中文句子")
        self.assertLess(s["bleu"], 0.2)

    def test_multiple_references(self):
        s = bleu_score("confirm the quote by next week",
                       ["Please confirm the quotation before next week.",
                        "Confirm the quote by next week."])
        self.assertGreater(s["bleu"], 0.3)

    def test_brevity_penalty_on_short(self):
        # hypothesis shorter than reference -> brevity penalty below 1
        s = bleu_score("contract", "the contract has been signed today in the morning")
        self.assertLess(s["bp"], 1.0)

    def test_empty_input(self):
        self.assertEqual(bleu_score("", "something")["bleu"], 0.0)
        self.assertEqual(bleu_score("something", "")["bleu"], 0.0)


class TermRetentionTests(unittest.TestCase):
    def test_all_present(self):
        r = term_retention(["contract", "delivery"], "The contract is in delivery.")
        self.assertEqual(r["coverage"], 1.0)
        self.assertEqual(r["missing"], [])

    def test_missing_cjk(self):
        r = term_retention(["报价", "合同"], "The contract is here.")
        self.assertAlmostEqual(r["coverage"], 0.0)
        self.assertIn("报价", r["missing"])
        self.assertIn("合同", r["missing"])

    def test_no_terms_is_full(self):
        self.assertEqual(term_retention([], "anything")["coverage"], 1.0)


class EvaluateTests(unittest.TestCase):
    def test_case_pass_and_fail(self):
        case = {"id": "t1", "domain": "biz", "source": "合同已签署",
                "reference": "The contract has been signed.", "terms": ["contract"]}
        ok = evaluate_case(case, "The contract has been signed.")
        self.assertTrue(ok["passed"])
        bad = evaluate_case(case, "foo bar baz", min_bleu=0.5)
        self.assertFalse(bad["passed"])
        self.assertIn("contract", bad["missing_terms"])

    def test_suite_missing_id_counts_as_fail(self):
        cases = builtin_golden()
        hypotheses = {c["id"]: c["references"][0] for c in cases[:-1]}
        report = evaluate_suite(cases, hypotheses)
        self.assertEqual(report["case_count"], len(cases))
        self.assertEqual(report["failed"], 1)
        self.assertEqual(report["cases"][-1]["hypothesis"], "")
        self.assertFalse(report["cases"][-1]["passed"])

    def test_suite_all_pass_with_references(self):
        cases = builtin_golden()
        hypotheses = {c["id"]: c["references"][0] for c in cases}
        report = evaluate_suite(cases, hypotheses)
        self.assertEqual(report["passed"], len(cases))
        self.assertEqual(report["pass_rate"], 1.0)

    def test_domain_filter(self):
        biz = builtin_golden("business")
        self.assertTrue(biz)
        self.assertTrue(all(c["domain"] == "business" for c in biz))
        self.assertEqual(builtin_golden("nope"), [])

    def test_builtin_case_shape(self):
        self.assertGreaterEqual(len(BUILTIN_GOLDEN), 3)
        for c in BUILTIN_GOLDEN:
            self.assertIn("id", c)
            self.assertIn("terms", c)
            self.assertTrue(c.get("references") or c.get("reference"))


if __name__ == "__main__":
    unittest.main()
