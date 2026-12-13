"""WebVTT bilingual subtitle export tests (SRT/WebVTT parity)."""
import unittest

from aquila.domain.subtitle import (
    _vtt_ts,
    build_bilingual_srt,
    build_bilingual_vtt,
    infer_speakers,
)


def transcript():
    return [
        {"at": 10.0, "duration": 2.0, "original": "Hello", "translated": "你好", "speaker": "Alice"},
        {"at": 12.5, "duration": 1.5, "original": "World", "translated": "世界", "speaker": "Bob"},
        {"at": 15.0, "duration": 2.0, "original": "Bye", "speaker": "Alice"},
    ]


class SubtitleVttTests(unittest.TestCase):
    def test_vtt_timestamp_dot_separator(self):
        self.assertEqual(_vtt_ts(0), "00:00:00.000")
        self.assertEqual(_vtt_ts(1.234), "00:00:01.234")
        self.assertEqual(_vtt_ts(3661.5), "01:01:01.500")

    def test_vtt_header_and_cues(self):
        vtt = build_bilingual_vtt(transcript(), target_lang="zh")
        self.assertTrue(vtt.startswith("WEBVTT\n"))
        self.assertIn("00:00:00.000 --> 00:00:02.000", vtt)
        # 时间从首条 at 归零（与 SRT 一致）
        self.assertIn("00:00:02.500 --> 00:00:04.000", vtt)
        self.assertIn("<v Alice>", vtt)
        self.assertIn("<c.translation>[zh] 你好</c>", vtt)
        self.assertTrue(vtt.endswith("\n"))

    def test_vtt_and_srt_share_timing(self):
        srt = build_bilingual_srt(transcript(), target_lang="zh")
        vtt = build_bilingual_vtt(transcript(), target_lang="zh")
        self.assertIn("00:00:00,000 --> 00:00:02,000", srt)
        self.assertIn("00:00:00.000 --> 00:00:02.000", vtt)

    def test_source_only_and_empty(self):
        vtt = build_bilingual_vtt(transcript(), include_source=False)
        self.assertIn("[zh] 你好", vtt)
        self.assertNotIn("Hello\n", vtt)
        self.assertEqual(build_bilingual_vtt([]), "WEBVTT\n")

    def test_infer_speakers_then_vtt(self):
        rows = infer_speakers([
            {"at": 0.0, "duration": 1.0, "original": "a"},
            {"at": 0.8, "duration": 1.0, "original": "b"},
            {"at": 5.0, "duration": 1.0, "original": "c"},
        ])
        vtt = build_bilingual_vtt(rows)
        self.assertIn("<v 说话人1>", vtt)
        self.assertIn("<v 说话人2>", vtt)


if __name__ == "__main__":
    unittest.main()
