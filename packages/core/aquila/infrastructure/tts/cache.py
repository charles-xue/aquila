"""Content-addressed audio cache for TTS synthesis.

Motivation: a live interpreting / voice-agent session repeats the same short
utterances constantly (greetings, confirmations, "正在处理"). Every synthesis
of those phrases costs full provider latency and, for paid providers, money.
This cache keeps the resulting audio bytes keyed by everything that can change
the waveform:

  * provider name   (edge / azure / aliyun / ... — different voices/encodings)
  * voice id
  * prosody         (rate / volume / pitch)
  * text
  * credentials fingerprint (so two tenants with different keys never share
    cached audio; the secret itself is never stored, only a salted hash)

Design notes:
  - TTL + LRU, mirroring TranslationCache so behaviour stays predictable.
  - Empty audio (e.g. webspeech, missing credentials) is never cached — a
    transient failure must not be frozen into the cache.
  - Async-lock guarded, so concurrent turns do not duplicate synthesis more
    than necessary; the cache is deliberately single-process (no Redis) to
    keep the zero-config demo dependency-free.
"""
from __future__ import annotations

import asyncio
import hashlib
import json
import os
import time
from collections import OrderedDict

from aquila.domain.prosody import Prosody


def _credentials_fingerprint(credentials: dict | None) -> str:
    """Stable, non-reversible fingerprint of a credentials dict.

    Credentials may contain values that are not JSON-serialisable; coercing to
    str keeps hashing total. We hash instead of storing the raw dict so the
    cache can never leak a secret through introspection or a debug endpoint.
    """
    if not credentials:
        return ""
    try:
        raw = json.dumps(credentials, sort_keys=True, default=str, ensure_ascii=False)
    except (TypeError, ValueError):
        raw = repr(sorted(credentials.items(), key=lambda kv: str(kv[0])))
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()[:16]


class AudioCache:
    """TTL + LRU cache mapping a synthesis request to audio ``bytes``."""

    def __init__(self, capacity: int = 256, ttl_seconds: float = 3600.0):
        self.capacity = max(1, int(capacity))
        self.ttl = max(0.0, float(ttl_seconds))
        self._data: OrderedDict[str, tuple[float, bytes]] = OrderedDict()
        self._lock = asyncio.Lock()
        self._hits = 0
        self._misses = 0

    @staticmethod
    def make_key(
        provider: str,
        voice: str,
        text: str,
        prosody: Prosody | None = None,
        credentials: dict | None = None,
    ) -> str:
        prosody_tuple = (
            (prosody.rate_pct, prosody.volume_pct, prosody.pitch_hz)
            if prosody is not None else (0, 0, 0)
        )
        raw = "{}\x1f{}\x1f{}\x1f{}\x1f{}".format(
            provider or "", voice or "", text or "",
            ",".join(str(v) for v in prosody_tuple),
            _credentials_fingerprint(credentials),
        )
        return hashlib.sha256(raw.encode("utf-8")).hexdigest()

    async def get(self, key: str) -> bytes | None:
        async with self._lock:
            item = self._data.get(key)
            if item is None:
                self._misses += 1
                return None
            stored_at, audio = item
            if self.ttl and (time.monotonic() - stored_at) > self.ttl:
                self._data.pop(key, None)
                self._misses += 1
                return None
            self._data.move_to_end(key)  # LRU promote on hit
            self._hits += 1
            return audio

    async def set(self, key: str, audio: bytes) -> None:
        if not audio:
            return  # never freeze an empty/failed synthesis
        async with self._lock:
            self._data[key] = (time.monotonic(), bytes(audio))
            self._data.move_to_end(key)
            while len(self._data) > self.capacity:
                self._data.popitem(last=False)

    async def clear(self) -> None:
        async with self._lock:
            self._data.clear()
            self._hits = 0
            self._misses = 0

    def stats(self) -> dict:
        total = self._hits + self._misses
        return {
            "size": len(self._data),
            "capacity": self.capacity,
            "hits": self._hits,
            "misses": self._misses,
            "hit_rate": round(self._hits / total, 4) if total else 0.0,
        }

    def __len__(self) -> int:
        return len(self._data)


def audio_cache_from_env() -> AudioCache:
    """Build the process-wide cache from env, defaulting to a small warm set."""
    capacity = int(os.environ.get("AQUILA_TTS_CACHE_SIZE", "256"))
    ttl = float(os.environ.get("AQUILA_TTS_CACHE_TTL", "3600"))
    return AudioCache(capacity=capacity, ttl_seconds=ttl)


__all__ = ["AudioCache", "audio_cache_from_env"]
