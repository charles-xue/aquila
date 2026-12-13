"""Small text-LLM dialogue provider for chat mode.

Reuses the same OpenAI-compatible credentials as ``LLMSummarizer``
(``AQUILA_DOUBAO_*``) so chat mode adds no new secret or dependency.  The model
defaults to a *lite* variant to keep latency and token cost low — this is the
cheap path for the dialogue route, deliberately not an end-to-end speech model.

Zero-config degradation follows the project's established philosophy: without
credentials, or on any call failure, return a deterministic local reply that is
explicitly marked ``engine="local"`` so nobody mistakes it for a real LLM
answer.  Short-term memory is still updated so the conversation flow is
testable end to end without network access.
"""
from __future__ import annotations

import os
import time

import httpx

from aquila.domain.dialogue import (
    MAX_REPLY_CHARS, DialogueMemory, build_system_prompt, normalize_reply,
)

DEFAULT_ENDPOINT = "https://ark.cn-beijing.volces.com/api/v3/chat/completions"
DEFAULT_MODEL = "doubao-lite-32k"


class SmallLLMDialogue:
    """Answer one chat turn using a small text LLM, with honest degradation."""

    def __init__(self, *, client: httpx.AsyncClient | None = None):
        self._client = client

    def configured(self) -> bool:
        return bool((os.environ.get("AQUILA_DOUBAO_API_KEY") or "").strip())

    def _settings(self) -> tuple[str, str, str]:
        api_key = (os.environ.get("AQUILA_DOUBAO_API_KEY") or "").strip()
        endpoint = (
            os.environ.get("AQUILA_DIALOGUE_ENDPOINT")
            or os.environ.get("AQUILA_DOUBAO_ENDPOINT")
            or DEFAULT_ENDPOINT
        )
        model = (
            os.environ.get("AQUILA_DIALOGUE_MODEL")
            or os.environ.get("AQUILA_DOUBAO_MODEL")
            or DEFAULT_MODEL
        )
        return api_key, endpoint, model

    @staticmethod
    def _local_reply(text: str, language: str) -> str:
        """Deterministic, clearly-offline reply; never pretends to be an LLM."""
        snippet = text.strip()[:80]
        if language == "en":
            return (
                "I'm running in local demo mode without a language model connected. "
                f"I heard: {snippet}"
            )[:MAX_REPLY_CHARS]
        return (
            f"我现在是本地演示模式，还没有接入大模型。收到你说的是：{snippet}"
        )[:MAX_REPLY_CHARS]

    async def respond(
        self,
        text: str,
        memory: DialogueMemory,
        language: str = "zh",
        persona: str = "",
    ) -> tuple[str, dict]:
        """Produce a reply and update ``memory``. Returns (reply, meta).

        meta always includes ``engine`` so callers/clients can tell whether a
        real LLM answered.  Memory is updated only on a successful turn so a
        cancelled or failed call never pollutes the short-term context.
        """
        started = time.perf_counter()
        language = language or "zh"
        memory.system_prompt = build_system_prompt(persona, language)
        api_key, endpoint, model = self._settings()

        if not api_key:
            reply = self._local_reply(text, language)
            memory.add(text, reply)
            meta = {
                "engine": "local", "model": "none", "configured": False,
                "latency_ms": round((time.perf_counter() - started) * 1000, 1),
            }
            return reply, meta

        messages = memory.build(text)
        body = {
            "model": model,
            "messages": messages,
            "temperature": 0.7,
            "max_tokens": 300,
            "stream": False,
        }
        owns = self._client is None
        client = self._client or httpx.AsyncClient(timeout=20.0)
        try:
            resp = await client.post(
                endpoint, json=body,
                headers={"Authorization": f"Bearer {api_key}"},
            )
            payload = resp.json()
            raw = payload["choices"][0]["message"]["content"]
            reply = normalize_reply(raw)
            if not reply:
                raise ValueError("empty LLM reply")
            memory.add(text, reply)
            meta = {
                "engine": "llm", "model": model, "configured": True,
                "latency_ms": round((time.perf_counter() - started) * 1000, 1),
            }
            return reply, meta
        except Exception as exc:  # noqa: BLE001 - degrade, never fail the voice turn
            reply = self._local_reply(text, language)
            memory.add(text, reply)
            meta = {
                "engine": "local", "model": model, "configured": True,
                "llm_error": str(exc)[:200],
                "latency_ms": round((time.perf_counter() - started) * 1000, 1),
            }
            return reply, meta
        finally:
            if owns:
                await client.aclose()


__all__ = ["SmallLLMDialogue", "DEFAULT_ENDPOINT", "DEFAULT_MODEL"]
