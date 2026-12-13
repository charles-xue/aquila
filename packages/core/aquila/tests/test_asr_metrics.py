import unittest

from aquila.domain.asr_metrics import (
    normalize_text, tokenize_for_wer, levenshtein,
    word_error_rate, char_error_rate, evaluate_asr,
)


class NormalizeTests(unittest.TestCase):
    def test_nfkc_and_case(self):
        self.assertEqual(normalize_text("ＨＥＬＬＯ，世界！"), "hello 世界")

    def test_punctuation_and_whitespace(self):
        self.assertEqual(normalize_text("  hello,   world...  "), "hello world")

    def test_empty(self):
        self.assertEqual(normalize_text(None), "")
        self.assertEqual(normalize_text(""), "")


class TokenizeTests(unittest.TestCase):
    def test_latin_words(self):
        self.assertEqual(tokenize_for_wer("hello world"), ["hello", "world"])

    def test_cjk_per_character(self):
        self.assertEqual(tokenize_for_wer("你好世界"), ["你", "好", "世", "界"])

    def test_mixed(self):
        self.assertEqual(tokenize_for_wer("你好world"), ["你", "好", "world"])


class LevenshteinTests(unittest.TestCase):
    def test_identical(self):
        self.assertEqual(levenshtein("abc", "abc"), (0, 0, 0, 0))

    def test_one_substitution(self):
        self.assertEqual(levenshtein("cat", "cut"), (1, 1, 0, 0))

    def test_deletion_and_insertion(self):
        # reference "abc" -> hypothesis "ac" = one deletion
        self.assertEqual(levenshtein("abc", "ac"), (1, 0, 1, 0))
        # reference "ac" -> hypothesis "abc" = one insertion
        self.assertEqual(levenshtein("ac", "abc"), (1, 0, 0, 1))

    def test_empty_sides(self):
        self.assertEqual(levenshtein("", "ab"), (2, 0, 2, 0))
        self.assertEqual(levenshtein("ab", ""), (2, 2, 0, 0))

    def test_ops_sum_to_distance(self):
        d, s, de, ins = levenshtein("kitten", "sitting")
        self.assertEqual(d, 3)
        self.assertEqual(s + de + ins, d)


class RateTests(unittest.TestCase):
    def test_perfect_wer(self):
        r = word_error_rate("hello world", "hello world")
        self.assertEqual(r["wer"], 0.0)
        self.assertEqual(r["distance"], 0)

    def test_partial_wer(self):
        # "hello world" -> "hello" = 1 deletion / 2 words = 0.5
        r = word_error_rate("hello world", "hello")
        self.assertEqual(r["wer"], 0.5)
        self.assertEqual(r["deletions"], 1)

    def test_chinese_wer_is_per_character(self):
        # 你好世界 (4 chars) -> 你好 (2 chars) = 2 deletions / 4 = 0.5
        r = word_error_rate("你好世界", "你好")
        self.assertEqual(r["wer"], 0.5)
        self.assertEqual(r["reference_len"], 4)

    def test_cer(self):
        r = char_error_rate("hello", "hallo")
        self.assertEqual(r["cer"], 0.2)
        self.assertEqual(r["substitutions"], 1)

    def test_case_and_punct_ignored(self):
        r = word_error_rate("Hello, World!", "hello world")
        self.assertEqual(r["wer"], 0.0)


class CorpusTests(unittest.TestCase):
    def test_micro_average(self):
        pairs = [
            ("hello world", "hello world"),   # 0 / 2
            ("hello world", "hello"),          # 1 / 2
        ]
        report = evaluate_asr(pairs)
        self.assertEqual(report["count"], 2)
        self.assertEqual(report["wer"], 0.25)  # 1 / 4
        self.assertEqual(report["distance"], 1)

    def test_char_corpus(self):
        report = evaluate_asr([("abc", "abd"), ("xy", "xy")], unit="char")
        self.assertEqual(report["metric"], "cer")
        self.assertEqual(report["cer"], 0.2)  # 1 / (3+2)

    def test_empty_pairs(self):
        report = evaluate_asr([])
        self.assertEqual(report["count"], 0)
        self.assertEqual(report["wer"], 0.0)


if __name__ == "__main__":
    unittest.main()
