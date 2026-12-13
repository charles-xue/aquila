"""Resilient translator decorator: caching + retry + bounded concurrency.

Motivation (from the reference repos vendored under ``vendor/``):
  - whisper_streaming emphasizes stability and low latency for long sessions;
  - WhisperLiveKit reuses a single client and bounds resources.

The keyless MyMemory adapter in ``cloud.py`` opens a brand-new HTTP client for
every chunk and has no cache, so repeated phrases (greetings, confirmations)
pay full network latency every time. This decorator fixes that without
touching the providers themselves:

  * TTL + LRU cache keyed by (provider-ish, text, src, dst)
  * retry with exponential backoff for transient failures
  * a semaphore to cap simultaneous outbound calls

It wraps any ``BaseTranslator`` and stays inside the infrastructure layer.
"""
from __future__ import annotations

import asyncio
import hashlib
import time
from collections import OrderedDict
from typing import AsyncGenerator

from aquila.domain.translator import BaseTranslator


class TranslationCache:
    """Small thread-safe-in-async TTL + LRU cache."""

    def __init__(self, capacity: int = 512, ttl_seconds: float = 3600.0):
        self.capacity = max(1, capacity)
        self.ttl = max(0.0, ttl_seconds)
        self._data: OrderedDict[str, tuple[float, str]] = OrderedDict()
        self._lock = asyncio.Lock()

    @staticmethod
    def make_key(text: str, source_lang: str, target_lang: str, salt: str = "") -> str:
        raw = f"{salt}\x1f{source_lang}\x1f{target_lang}\x1f{text}"
        return hashlib.sha256(raw.encode("utf-8")).hexdigest()

    async def get(self, key: str) -> str | None:
        async with self._lock:
            item = self._data.get(key)
            if item is None:
                return None
            stored_at, value = item
            if self.ttl and (time.monotonic() - stored_at) > self.ttl:
                self._data.pop(key, None)
                return None
            # LRU: promote on hit
            self._data.move_to_end(key)
            return value

    async def set(self, key: str, value: str) -> None:
        async with self._lock:
            self._data[key] = (time.monotonic(), value)
            self._data.move_to_end(key)
            while len(self._data) > self.capacity:
                self._data.popitem(last=False)

    async def clear(self) -> None:
        async with self._lock:
            self._data.clear()

    def __len__(self) -> int:
        return len(self._data)


class ResilientTranslator(BaseTranslator):
    """Wrap a translator with cache, retry and concurrency limiting."""

    def __init__(
        self,
        inner: BaseTranslator,
        *,
        cache: TranslationCache | None = None,
        retries: int = 2,
        max_concurrency: int = 8,
        salt: str = "",
        metrics=None,
        metrics_label: str = "",
    ):
        self.inner = inner
        self.cache = cache if cache is not None else TranslationCache()
        self.retries = max(0, retries)
        self._sem = asyncio.Semaphore(max(1, max_concurrency))
        self._salt = salt
        # Optional observability hook. None keeps the old zero-overhead path.
        self._metrics = metrics
        self._metrics_label = metrics_label or salt or "unknown"

    async def translate(self, text: str, source_lang: str, target_lang: str) -> str:
        if not text or not text.strip():
            return ""
        key = TranslationCache.make_key(text, source_lang, target_lang, self._salt)
        hit = await self.cache.get(key)
        if hit is not None:
            if self._metrics is not None:
                self._metrics.record_cache(True)
            return hit
        if self._metrics is not None:
            self._metrics.record_cache(False)

        started = time.perf_counter()
        last_exc: Exception | None = None
        for attempt in range(self.retries + 1):
            try:
                async with self._sem:
                    result = await self.inner.translate(text, source_lang, target_lang)
                if result and result.strip():
                    await self.cache.set(key, result)
                if self._metrics is not None:
                    self._metrics.record_call(
                        self._metrics_label,
                        (time.perf_counter() - started) * 1000,
                        True,
                        chars_in=len(text),
                        chars_out=len(result or ""),
                        kind="translate",
                    )
                return result
            except Exception as e:  # noqa: BLE001
                last_exc = e
                if attempt < self.retries:
                    await asyncio.sleep(0.25 * (2 ** attempt))
        # Graceful degradation: never break the live session on a transient
        # upstream failure. The provider itself may already return input text;
        # if it raised, echo input so the user still sees something.
        if self._metrics is not None:
            self._metrics.record_call(
                self._metrics_label,
                (time.perf_counter() - started) * 1000,
                False,
                chars_in=len(text),
                chars_out=0,
                kind="translate",
            )
        return text

    async def translate_stream(
        self, text_stream: AsyncGenerator[str, None], source_lang: str, target_lang: str
    ) -> AsyncGenerator[str, None]:
        async for chunk in text_stream:
            translated = await self.translate(chunk, source_lang, target_lang)
            if translated:
                yield translated

    async def get_languages(self) -> list:
        return await self.inner.get_languages()
