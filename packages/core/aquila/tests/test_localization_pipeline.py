import unittest

from aquila.domain.localization_pipeline import (
    validate_bundle, localize_bundle, _srt_ts, _vtt_ts,
)


def sample_bundle():
    return {
        "schemaVersion": "1.0",
        "projectId": "p1",
        "taskId": "t1",
        "sourceLang": "zh",
        "targetLangs": ["en", "ja"],
        "glossaryHint": {"世界": "World"},
        "cues": [
            {"id": "c0001", "text": "你好世界", "startMs": 0, "endMs": 2000},
            {"id": "c0002", "text": "第二句", "startMs": 2000, "endMs": 4500},
        ],
    }


class LocalizationPipelineTests(unittest.TestCase):
    def test_srt_timestamp(self):
        self.assertEqual(_srt_ts(0), "00:00:00,000")
        self.assertEqual(_srt_ts(3661450), "01:01:01,450")

    def test_vtt_timestamp(self):
        self.assertEqual(_vtt_ts(0), "00:00:00.000")
        self.assertEqual(_vtt_ts(3661450), "01:01:01.450")

    def test_localization_outputs_vtt_with_review_mark(self):
        result = localize_bundle(sample_bundle())
        en = result["results"]["en"]
        self.assertIn("vtt", en)
        self.assertTrue(en["vtt"].startswith("WEBVTT\n"))
        self.assertIn("00:00:00.000 --> 00:00:02.000", en["vtt"])
        # 占位译文应被标注为待复核，避免误发布
        self.assertIn("<c.needsreview>", en["vtt"])
        # 注入真实译文后不再标注待复核
        result2 = localize_bundle(sample_bundle(), translate_fn=lambda t, s, g: "real " + t)
        self.assertNotIn("<c.needsreview>", result2["results"]["en"]["vtt"])

    def test_placeholder_mode_runs_zero_config(self):
        result = localize_bundle(sample_bundle())
        self.assertEqual(result["stats"]["targets"], 2)
        self.assertEqual(result["stats"]["cuesTranslated"], 4)
        self.assertTrue(result["stats"]["placeholderMode"])
        en = result["results"]["en"]
        self.assertEqual(len(en["cues"]), 2)
        self.assertTrue(all(c["needsReview"] for c in en["cues"]))
        self.assertIn("00:00:00,000 --> 00:00:02,000", en["srt"])
        self.assertIn("World", en["cues"][0]["text"])

    def test_injected_translate_and_glossary_restore(self):
        seen = []

        def fake(text, src, tgt):
            seen.append((text, src, tgt))
            return f"{tgt}::" + text

        result = localize_bundle(sample_bundle(), translate_fn=fake)
        self.assertFalse(result["stats"]["placeholderMode"])
        self.assertIn("World", result["results"]["ja"]["cues"][0]["text"])
        self.assertTrue(all(s[1] == "zh" for s in seen))
        self.assertFalse(any(c["needsReview"] for c in result["results"]["en"]["cues"]))

    def test_single_cue_failure_does_not_break_batch(self):
        def flaky(text, src, tgt):
            if "第二句" in text:
                raise RuntimeError("upstream down")
            return "ok"

        result = localize_bundle(sample_bundle(), translate_fn=flaky)
        cues = result["results"]["en"]["cues"]
        self.assertTrue(cues[0]["text"] == "ok")
        self.assertTrue(cues[1]["needsReview"])
        self.assertIn("upstream down", cues[1]["error"])

    def test_validate_bundle_rejects_bad_contracts(self):
        with self.assertRaises(ValueError):
            validate_bundle({**sample_bundle(), "schemaVersion": "9.9"})
        with self.assertRaises(ValueError):
            validate_bundle({**sample_bundle(), "targetLangs": []})
        bad = sample_bundle()
        bad["cues"] = [{"id": "c1", "text": "x", "startMs": 10, "endMs": 10}]
        with self.assertRaises(ValueError):
            validate_bundle(bad)
        bad = sample_bundle()
        bad["cues"] = [
            {"id": "c1", "text": "x", "startMs": 0, "endMs": 1},
            {"id": "c1", "text": "y", "startMs": 1, "endMs": 2},
        ]
        with self.assertRaises(ValueError):
            validate_bundle(bad)


if __name__ == "__main__":
    unittest.main()
