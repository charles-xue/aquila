import unittest

from aquila.domain.stream_lag import (
    expand_commits, average_lagging,
    length_adaptive_average_lagging, stream_la_s, lag_report,
)


class ExpandTests(unittest.TestCase):
    def test_expands_incremental_tokens(self):
        commits = [
            {"source_pos": 2, "target_len": 1},
            {"source_pos": 4, "target_len": 3},
        ]
        tokens = expand_commits(commits)
        self.assertEqual(tokens, [(2, None), (4, None), (4, None)])

    def test_non_increasing_ignored(self):
        commits = [
            {"source_pos": 2, "target_len": 2},
            {"source_pos": 3, "target_len": 1},  # regression, ignored
        ]
        self.assertEqual(expand_commits(commits), [(2, None), (2, None)])

    def test_pads_to_target_len(self):
        commits = [{"source_pos": 2, "target_len": 1}]
        tokens = expand_commits(commits, target_len=3)
        self.assertEqual(len(tokens), 3)
        self.assertEqual(tokens[1], (2, None))

    def test_empty(self):
        self.assertEqual(expand_commits([]), [])


class LaggingTests(unittest.TestCase):
    def test_perfect_incremental_zero(self):
        # source 4, target 4: emit token t exactly at source position t.
        commits = [{"source_pos": i, "target_len": i} for i in range(1, 5)]
        self.assertEqual(average_lagging(commits, 4), 0.0)
        self.assertEqual(length_adaptive_average_lagging(commits, 4), 0.0)

    def test_wait_until_all_source_consumed(self):
        # all 4 target tokens emitted only after all 4 source consumed
        commits = [{"source_pos": 4, "target_len": 4}]
        al = average_lagging(commits, 4)
        # ideal positions: 1,2,3,4 ; actual 4,4,4,4 -> lag 3,2,1,0 -> mean 1.5
        self.assertAlmostEqual(al, 1.5, places=3)

    def test_partial_lag(self):
        commits = [
            {"source_pos": 2, "target_len": 1},
            {"source_pos": 4, "target_len": 2},
        ]
        # explicit target_len=4 pads remaining tokens at last source_pos (4)
        # t1: 2-1=1 ; t2: 4-2=2 ; t3: 4-3=1 ; t4: 4-4=0 -> mean 1.0
        al = average_lagging(commits, 4, target_len=4)
        self.assertAlmostEqual(al, 1.0, places=3)

    def test_partial_lag_inferred_target(self):
        # Without target_len, T is inferred from emitted tokens (=2 here).
        commits = [
            {"source_pos": 2, "target_len": 1},
            {"source_pos": 4, "target_len": 2},
        ]
        # N=4, T=2 -> ratio 2 ; t1 ideal 2 pos 2 lag 0 ; t2 ideal 4 pos 4 lag 0
        self.assertAlmostEqual(average_lagging(commits, 4), 0.0, places=3)

    def test_lag_never_negative(self):
        # emitting before consuming (超前) is not penalised
        commits = [{"source_pos": 0, "target_len": 2}]
        self.assertEqual(average_lagging(commits, 4), 0.0)

    def test_source_pos_clipped(self):
        commits = [{"source_pos": 100, "target_len": 4}]
        # all 4 tokens carry pos=100, clipped to N=4; ideal 1,2,3,4 -> lag 3,2,1,0
        self.assertEqual(average_lagging(commits, 4), 1.5)

    def test_empty_inputs(self):
        self.assertEqual(average_lagging([], 0), 0.0)
        self.assertEqual(average_lagging([], 4), 0.0)

    def test_laal_lower_than_al_scale(self):
        # LAAL is a normalised ratio; verify ordering (more lag -> higher)
        early = [{"source_pos": i, "target_len": i} for i in range(1, 5)]
        late = [{"source_pos": 4, "target_len": 4}]
        self.assertLess(
            length_adaptive_average_lagging(early, 4),
            length_adaptive_average_lagging(late, 4),
        )


class TimeLagTests(unittest.TestCase):
    def test_perfect_schedule_zero(self):
        commits = [
            {"source_pos": i, "target_len": i, "time_s": i}
            for i in range(1, 5)
        ]
        self.assertEqual(stream_la_s(commits, total_time_s=4), 0.0)

    def test_late_emission(self):
        commits = [{"source_pos": 4, "target_len": 4, "time_s": 8}]
        # ideal times: 2,4,6,8 ; actual 8,8,8,8 -> 6,4,2,0 -> mean 3
        self.assertEqual(stream_la_s(commits, total_time_s=8), 3.0)

    def test_missing_timestamps(self):
        commits = [{"source_pos": 1, "target_len": 1}]
        self.assertIsNone(stream_la_s(commits))

    def test_empty(self):
        self.assertEqual(stream_la_s([]), 0.0)


class ReportTests(unittest.TestCase):
    def test_report_shape(self):
        commits = [
            {"source_pos": 2, "target_len": 2, "time_s": 1},
            {"source_pos": 4, "target_len": 4, "time_s": 2},
        ]
        r = lag_report(commits, 4, total_time_s=2)
        self.assertEqual(r["source_len"], 4)
        self.assertEqual(r["target_len"], 4)
        self.assertEqual(r["commit_count"], 2)
        self.assertIn("al", r)
        self.assertIn("laal", r)
        self.assertIn("stream_la_s", r)


if __name__ == "__main__":
    unittest.main()
