"""Tests for N-language fan-out wired into the conference room manager.

Uses FakeWebSocket + a stub translate coroutine so nothing touches the network
or the parallel session's application state.
"""
import asyncio
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))
sys.path.insert(0, str(ROOT / "apps" / "server"))

from aquila_api.rooms import Participant, Room, RoomManager  # noqa: E402


class FakeWebSocket:
    def __init__(self):
        self.sent = []

    async def send_json(self, payload):
        self.sent.append(payload)


class FanoutRoomTests(unittest.TestCase):
    def test_fanout_translates_all_languages(self):
        calls = []

        async def translate(text, src, dst, mode):
            calls.append((text, src, dst, mode))
            return f"{dst}:{text}"

        mgr = RoomManager(translate)
        room = Room(room_id="r")
        sender_ws = FakeWebSocket()
        sender = Participant(ws=sender_ws, name="A", source_lang="zh",
                             target_lang="en", mode="cloud")
        asyncio.run(mgr.join(room, sender))

        result = asyncio.run(mgr.fanout_to_languages(
            room, sender, "你好", ["en", "ja", "ko"]
        ))
        self.assertEqual(set(result["texts"]), {"en", "ja", "ko"})
        self.assertEqual(result["texts"]["ja"], "ja:你好")
        self.assertEqual(result["stats"]["listener_count"], 3)
        self.assertEqual(result["stats"]["ok_count"], 3)
        self.assertTrue(all(c[0] == "你好" and c[1] == "zh" for c in calls))

    def test_fanout_delivers_to_matching_listeners_only(self):
        async def translate(text, src, dst, mode):
            return f"{dst}:{text}"

        mgr = RoomManager(translate)
        room = Room(room_id="r")
        a_ws, b_ws, c_ws = FakeWebSocket(), FakeWebSocket(), FakeWebSocket()
        sender = Participant(ws=a_ws, name="A", source_lang="zh", target_lang="en")
        ja_listener = Participant(ws=b_ws, name="B", source_lang="ja", target_lang="ja")
        fr_listener = Participant(ws=c_ws, name="C", source_lang="fr", target_lang="fr")
        asyncio.run(mgr.join(room, sender))
        asyncio.run(mgr.join(room, ja_listener))
        asyncio.run(mgr.join(room, fr_listener))

        asyncio.run(mgr.fanout_to_languages(
            room, sender, "你好", ["en", "ja"]
        ))
        ja_interps = [m for m in b_ws.sent if m["type"] == "interpretation"]
        fr_interps = [m for m in c_ws.sent if m["type"] == "interpretation"]
        self.assertEqual(len(ja_interps), 1)
        self.assertEqual(ja_interps[0]["target_lang"], "ja")
        self.assertTrue(ja_interps[0]["fanout"])
        # fr listener did not subscribe to either target language -> nothing
        self.assertEqual(fr_interps, [])
        # Sender never receives their own fan-out as an interpretation.
        self.assertFalse(any(m["type"] == "interpretation" for m in a_ws.sent))

    def test_fanout_failure_isolated(self):
        async def translate(text, src, dst, mode):
            if dst == "ja":
                raise RuntimeError("upstream down")
            return f"{dst}:ok"

        mgr = RoomManager(translate)
        room = Room(room_id="r")
        sender = Participant(ws=FakeWebSocket(), name="A", source_lang="zh",
                             target_lang="en")
        asyncio.run(mgr.join(room, sender))

        result = asyncio.run(mgr.fanout_to_languages(
            room, sender, "你好", ["en", "ja", "ko"]
        ))
        self.assertEqual(set(result["texts"]), {"en", "ko"})
        self.assertIn("ja", result["failures"])
        self.assertIn("upstream down", result["failures"]["ja"])
        self.assertEqual(result["stats"]["ok_count"], 2)

    def test_fanout_dedups_and_empty(self):
        async def translate(text, src, dst, mode):
            return dst

        mgr = RoomManager(translate)
        room = Room(room_id="r")
        sender = Participant(ws=FakeWebSocket(), name="A", source_lang="zh",
                             target_lang="en")
        asyncio.run(mgr.join(room, sender))

        result = asyncio.run(mgr.fanout_to_languages(
            room, sender, "x", ["ja", "ja", " ", "ko"]
        ))
        self.assertEqual(set(result["texts"]), {"ja", "ko"})
        empty = asyncio.run(mgr.fanout_to_languages(room, sender, "x", []))
        self.assertEqual(empty["texts"], {})


if __name__ == "__main__":
    unittest.main()
