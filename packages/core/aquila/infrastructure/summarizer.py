"""LLM-backed summarizer reusing the configured doubao/OpenAI-compatible API.

Follows the same zero-config philosophy as translation: if credentials are
missing or the call fails, fall back to the deterministic extractive summary so
``POST /sessions/{id}/summary`` always returns something useful.
"""
from __future__ import annotations

import os

import httpx

from aquila.domain.summarize import (
    build_summary_prompt, extractive_summary, parse_summary, transcript_to_lines,
)


class LLMSummarizer:
    def __init__(self, *, client: httpx.AsyncClient | None = None):
        self._client = client

    def configured(self) -> bool:
        return bool((os.environ.get("AQUILA_DOUBAO_API_KEY") or "").strip())

    async def summarize(self, transcript: list[dict], language: str = "zh") -> dict:
        lines = transcript_to_lines(transcript)
        if not lines:
            return {
                "summary": "会话无有效发言内容。",
                "actions": [], "decisions": [], "method": "empty",
            }

        if not self.configured():
            return {**extractive_summary(transcript, language), "llm_available": False}

        api_key = os.environ["AQUILA_DOUBAO_API_KEY"].strip()
        endpoint = os.environ.get("AQUILA_DOUBAO_ENDPOINT") or (
            "https://ark.cn-beijing.volces.com/api/v3/chat/completions"
        )
        model = os.environ.get("AQUILA_DOUBAO_MODEL") or "doubao-lite-32k"
        body = {
            "model": model,
            "messages": [
                {"role": "system", "content": "你是严谨的会议纪要助手，只输出用户要求的三段结构化内容。"},
                {"role": "user", "content": build_summary_prompt(lines, language)},
            ],
            "temperature": 0,
        }
        owns = self._client is None
        client = self._client or httpx.AsyncClient(timeout=40.0)
        try:
            resp = await client.post(
                endpoint, json=body, headers={"Authorization": f"Bearer {api_key}"}
            )
            payload = resp.json()
            raw = payload["choices"][0]["message"]["content"]
            parsed = parse_summary(raw)
            parsed.update({"method": "llm", "model": model, "llm_available": True})
            return parsed
        except Exception:  # noqa: BLE001 - degradation, never fail the session
            return {**extractive_summary(transcript, language),
                    "method": "extractive", "llm_available": True, "llm_error": True}
        finally:
            if owns:
                await client.aclose()
