import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

from aquila.domain.interpretation_lab import (
    batch_pipeline_plan,
    domain_pack,
    incremental_minutes,
    latency_waterfall,
    offline_asr_capability,
    roundtrip_quality,
    tm_lookup,
    voice_print_bindings,
)


class TestInterpretationLab(unittest.TestCase):
    def test_tm_lookup_fuzzy(self):
        memory = [{"source": "请签署这份合同", "target": "Please sign this contract", "source_lang": "zh", "target_lang": "en"}]
        hits = tm_lookup("请签署这份新合同", memory)
        self.assertTrue(hits)
        self.assertEqual(hits[0]["target"], "Please sign this contract")
        self.assertGreater(hits[0]["similarity"], 0.62)
        self.assertEqual(tm_lookup("完全无关的内容", memory), [])

    def test_roundtrip_quality(self):
        good = roundtrip_quality("我要预订酒店", "I want to book a hotel", "我要预订酒店")
        bad = roundtrip_quality("我要预订酒店", "I want to book a hotel", "天气很好不适合出行今天")
        self.assertGreater(good["score"], bad["score"])
        self.assertTrue(good["reliable"])
        self.assertFalse(bad["reliable"])

    def test_batch_pipeline_plan(self):
        plan = batch_pipeline_plan(["a.wav", "b.wav", "c.wav", "d.wav", "e.wav"], concurrency=2)
        self.assertEqual(plan["file_count"], 5)
        self.assertEqual(len(plan["waves"]), 3)
        self.assertEqual(len(plan["waves"][0]), 2)
        self.assertEqual(plan["steps"][0]["name"], "transcribe")

    def test_voice_print_bindings_stable(self):
        b = voice_print_bindings(["张三", "李四"], {"张三": "v-custom"})
        self.assertEqual(b[0]["voice_id"], "v-custom")
        self.assertTrue(b[0]["pinned"])
        self.assertEqual(b[1]["voice_id"], "voice-stable-1")
        b2 = voice_print_bindings(["张三", "李四"], {"张三": "v-custom"})
        self.assertEqual([x["voice_id"] for x in b], [x["voice_id"] for x in b2])

    def test_domain_packs(self):
        med = domain_pack("medical")
        self.assertIsNotNone(med)
        self.assertIn("处方", med["glossary"])
        self.assertIsNone(domain_pack("unknown"))

    def test_incremental_minutes(self):
        turns = [
            {"speaker": "A", "text": "我们决定采用方案一"},
            {"speaker": "B", "text": "请张三下周提交报告"},
            {"speaker": "A", "text": "今天天气不错"},
        ]
        m = incremental_minutes(turns)
        self.assertEqual(m["turn_count"], 3)
        self.assertEqual(len(m["decisions"]), 1)
        self.assertEqual(len(m["actions"]), 1)
        self.assertEqual(m["actions"][0]["speaker"], "B")

    def test_latency_waterfall(self):
        w = latency_waterfall({"asr": 120, "translate": 250, "tts": 80})
        self.assertEqual(w["bottleneck"], "translate")
        self.assertEqual(w["total_ms"], 450)
        self.assertGreater(w["share"][0]["pct"], 50)

    def test_offline_asr_capability(self):
        self.assertFalse(offline_asr_capability()["ready"])
        self.assertTrue(offline_asr_capability(True, "small")["ready"])


if __name__ == "__main__":
    unittest.main()
