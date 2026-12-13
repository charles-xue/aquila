"""Tests for the small-LLM dialogue provider, including honest degradation."""
import asyncio
import os
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "packages" / "core"))

from aquila.domain.dialogue import DialogueMemory  # noqa: E402
from aquila.infrastructure.dialogue import SmallLLMDialogue  # noqa: E402


class FakeResponse:
    def __init__(self, payload):
        self._payload = payload

    def json(self):
        return self._payload


class FakeClient:
    def __init__(self, payload=None, error=None):
        self.payload = payload or {
            "choices": [{"message": {"content": "你好，我在。"}}]
        }
        self.error = error
        self.calls = []

    async def post(self, endpoint, json, headers):
        self.calls.append((endpoint, json, headers))
        if self.error:
            raise self.error
        return FakeResponse(self.payload)

    async def aclose(self):
        pass


class DialogueProviderTests(unittest.TestCase):
    def setUp(self):
        self._key = os.environ.get("AQUILA_DOUBAO_API_KEY")
        os.environ.pop("AQUILA_DOUBAO_API_KEY", None)

    def tearDown(self):
        if self._key is not None:
            os.environ["AQUILA_DOUBAO_API_KEY"] = self._key
        else:
            os.environ.pop("AQUILA_DOUBAO_API_KEY", None)

    def test_zero_config_degrades_to_local_and_updates_memory(self):
        async def run():
            mem = DialogueMemory()
            reply, meta = await SmallLLMDialogue().respond("你好", mem, "zh")
            self.assertEqual(meta["engine"], "local")
            self.assertFalse(meta["configured"])
            self.assertIn("本地演示模式", reply)
            self.assertEqual(len(mem.turns), 1)
        asyncio.run(run())

    def test_llm_call_uses_small_model_and_normalizes(self):
        os.environ["AQUILA_DOUBAO_API_KEY"] = "test-key"
        client = FakeClient({"choices": [{"message": {"content": "# **你好**，我在！"}}]})

        async def run():
            mem = DialogueMemory()
            provider = SmallLLMDialogue(client=client)
            reply, meta = await provider.respond("在吗", mem, "zh")
            self.assertEqual(meta["engine"], "llm")
            self.assertEqual(meta["model"], "doubao-lite-32k")
            self.assertEqual(reply, "你好，我在！")
            self.assertEqual(len(client.calls), 1)
            endpoint, body, headers = client.calls[0]
            self.assertEqual(body["model"], "doubao-lite-32k")
            self.assertEqual(headers["Authorization"], "Bearer test-key")
            roles = [m["role"] for m in body["messages"]]
            self.assertEqual(roles, ["system", "user"])
            self.assertEqual(len(mem.turns), 1)
        asyncio.run(run())

    def test_short_context_accumulates_across_turns(self):
        os.environ["AQUILA_DOUBAO_API_KEY"] = "test-key"
        client = FakeClient({"choices": [{"message": {"content": "收到。"}}]})

        async def run():
            mem = DialogueMemory()
            provider = SmallLLMDialogue(client=client)
            await provider.respond("第一句", mem, "zh")
            await provider.respond("第二句", mem, "zh")
            # The 3rd call's request must carry the first two turns as context.
            await provider.respond("第三句", mem, "zh")
            _, body, _ = client.calls[-1]
            roles = [m["role"] for m in body["messages"]]
            self.assertEqual(
                roles,
                ["system", "user", "assistant", "user", "assistant", "user"],
            )
            self.assertEqual(len(mem.turns), 3)
        asyncio.run(run())

    def test_llm_failure_degrades_without_raising(self):
        os.environ["AQUILA_DOUBAO_API_KEY"] = "test-key"
        client = FakeClient(error=RuntimeError("network down"))

        async def run():
            mem = DialogueMemory()
            reply, meta = await SmallLLMDialogue(client=client).respond("你好", mem, "zh")
            self.assertEqual(meta["engine"], "local")
            self.assertTrue(meta["configured"])
            self.assertIn("network down", meta["llm_error"])
            self.assertIn("本地演示模式", reply)
            self.assertEqual(len(mem.turns), 1)
        asyncio.run(run())

    def test_config_override_model(self):
        os.environ["AQUILA_DOUBAO_API_KEY"] = "test-key"
        prev = os.environ.get("AQUILA_DIALOGUE_MODEL")
        os.environ["AQUILA_DIALOGUE_MODEL"] = "doubao-pro-32k"
        try:
            client = FakeClient()

            async def run():
                _, meta = await SmallLLMDialogue(client=client).respond(
                    "hi", DialogueMemory(), "en"
                )
                self.assertEqual(meta["model"], "doubao-pro-32k")
            asyncio.run(run())
        finally:
            if prev is None:
                os.environ.pop("AQUILA_DIALOGUE_MODEL", None)
            else:
                os.environ["AQUILA_DIALOGUE_MODEL"] = prev


if __name__ == "__main__":
    unittest.main()
