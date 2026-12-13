import json
import unittest

from aquila.domain.backup import (
    build_backup, serialize, validate, merge_plan, FORMAT, VERSION,
)


class BackupBuildTests(unittest.TestCase):
    def test_envelope_shape(self):
        b = build_backup(
            history=[{"id": 1, "created_at": 100.0, "source_lang": "en",
                      "original": "hi", "translated": "你好", "target_lang": "zh"}],
            glossary=[{"source": "模型", "target": "model",
                       "source_lang": "en", "target_lang": "zh"}],
            sessions=[], note="pre-deploy",
        )
        self.assertEqual(b["format"], FORMAT)
        self.assertEqual(b["version"], VERSION)
        self.assertEqual(b["counts"], {"history": 1, "glossary": 1, "sessions": 0})
        self.assertEqual(b["note"], "pre-deploy")
        self.assertIn("created_at", b)

    def test_serialize_roundtrip(self):
        b = build_backup(history=[{"original": "你好"}])
        restored = json.loads(serialize(b))
        ok, _ = validate(restored)
        self.assertTrue(ok)
        self.assertEqual(restored["data"]["history"][0]["original"], "你好")


class ValidateTests(unittest.TestCase):
    def test_valid(self):
        ok, err = validate(build_backup())
        self.assertTrue(ok, err)

    def test_reject_non_object(self):
        ok, _ = validate([1, 2, 3])
        self.assertFalse(ok)

    def test_reject_wrong_format(self):
        b = build_backup()
        b["format"] = "other"
        ok, _ = validate(b)
        self.assertFalse(ok)

    def test_reject_wrong_version(self):
        b = build_backup()
        b["version"] = 999
        ok, err = validate(b)
        self.assertFalse(ok)
        self.assertIn("unsupported", err)

    def test_reject_bad_section(self):
        b = build_backup()
        b["data"]["glossary"] = "not a list"
        ok, _ = validate(b)
        self.assertFalse(ok)

    def test_reject_non_object_row(self):
        b = build_backup()
        b["data"]["history"] = ["bad"]
        ok, _ = validate(b)
        self.assertFalse(ok)

    def test_missing_sections_default_empty(self):
        b = build_backup()
        del b["data"]["sessions"]
        ok, _ = validate(b)
        self.assertTrue(ok)


class MergePlanTests(unittest.TestCase):
    def test_all_new(self):
        b = build_backup(glossary=[
            {"source": "模型", "target": "model", "source_lang": "en", "target_lang": "zh"},
        ])
        plan = merge_plan(b, {})
        self.assertEqual(plan["glossary"]["added"], 1)
        self.assertEqual(plan["glossary"]["skipped"], 0)

    def test_idempotent_second_import(self):
        term = {"source": "模型", "target": "model", "source_lang": "en", "target_lang": "zh"}
        b = build_backup(glossary=[term])
        existing = {"glossary": [term]}
        plan = merge_plan(b, existing)
        self.assertEqual(plan["glossary"]["added"], 0)
        self.assertEqual(plan["glossary"]["skipped"], 1)

    def test_history_dedup_key(self):
        row = {"created_at": 100.0, "source_lang": "en", "target_lang": "zh",
               "original": "hello", "translated": "你好"}
        b = build_backup(history=[row])
        plan = merge_plan(b, {"history": [row]})
        self.assertEqual(plan["history"]["added"], 0)
        # same text but different translation -> new row
        other = dict(row, translated="您好")
        plan2 = merge_plan(build_backup(history=[other]), {"history": [row]})
        self.assertEqual(plan2["history"]["added"], 1)

    def test_session_dedup_by_transcript_text(self):
        row = {"room_id": "r1", "created_at": 100.0, "transcript": '[{"original": "hi"}]'}
        b = build_backup(sessions=[row])
        plan = merge_plan(b, {"sessions": [row]})
        self.assertEqual(plan["sessions"]["added"], 0)

    def test_empty_envelope(self):
        plan = merge_plan(build_backup(), {})
        for section in ("history", "glossary", "sessions"):
            self.assertEqual(plan[section]["added"], 0)


if __name__ == "__main__":
    unittest.main()
