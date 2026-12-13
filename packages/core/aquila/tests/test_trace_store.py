"""TraceStore tests — bounded store of finished voice trace reports."""
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))

from aquila.infrastructure.trace_store import TraceStore  # noqa: E402


class TraceStoreTests(unittest.TestCase):
    def test_save_get_list(self):
        store = TraceStore()
        store.save("s1", {
            "event_count": 4, "duration_ms": 120.0, "turns": [{"generation": 1}],
            "bottleneck": "mt", "abort_count": 0, "error_count": 0,
        })
        self.assertIsNotNone(store.get("s1"))
        self.assertIsNone(store.get("missing"))
        items = store.list()
        self.assertEqual(len(items), 1)
        self.assertEqual(items[0]["session_id"], "s1")
        self.assertEqual(items[0]["turns"], 1)
        self.assertNotIn("timeline", items[0])  # summary only

    def test_bounded_evicts_oldest(self):
        store = TraceStore(capacity=2)
        for i in range(3):
            store.save(f"s{i}", {"event_count": i})
        self.assertIsNone(store.get("s0"))
        self.assertIsNotNone(store.get("s1"))
        self.assertIsNotNone(store.get("s2"))
        self.assertEqual(len(store), 2)

    def test_recent_first(self):
        store = TraceStore()
        store.save("a", {"event_count": 1})
        store.save("b", {"event_count": 1})
        self.assertEqual([i["session_id"] for i in store.list()], ["b", "a"])

    def test_empty_session_ignored(self):
        store = TraceStore()
        store.save("", {"event_count": 1})
        self.assertEqual(len(store), 0)


if __name__ == "__main__":
    unittest.main()
