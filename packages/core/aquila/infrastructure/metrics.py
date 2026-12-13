"""Lightweight in-process metrics for translation calls and cache usage.

Kept deliberately dependency-free and thread-safe: a single collector is shared
by all translator instances in the API process and read by the /metrics route.
Counters are cumulative since process start (no external time-series backend).
"""
from __future__ import annotations

import threading
from collections import defaultdict


def _rate(numerator: int, denominator: int) -> float:
    return round(numerator / denominator, 4) if denominator else 0.0


class MetricsCollector:
    """Record cache hits/misses and provider call latency + failures."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._total = 0
        self._failures = 0
        self._latency_sum = 0.0
        self._latency_count = 0
        self._cache_hits = 0
        self._cache_misses = 0
        self._by_provider: dict[str, dict] = defaultdict(
            lambda: {"calls": 0, "failures": 0, "latency_sum": 0.0}
        )

    def record_cache(self, hit: bool) -> None:
        with self._lock:
            if hit:
                self._cache_hits += 1
            else:
                self._cache_misses += 1

    def record_call(self, provider: str, latency_ms: float, ok: bool) -> None:
        with self._lock:
            self._total += 1
            if not ok:
                self._failures += 1
            self._latency_sum += max(0.0, float(latency_ms))
            self._latency_count += 1
            bucket = self._by_provider[provider or "unknown"]
            bucket["calls"] += 1
            if not ok:
                bucket["failures"] += 1
            bucket["latency_sum"] += max(0.0, float(latency_ms))

    def snapshot(self) -> dict:
        with self._lock:
            providers = {}
            for name in sorted(self._by_provider):
                bucket = self._by_provider[name]
                calls = bucket["calls"]
                providers[name] = {
                    "calls": calls,
                    "failures": bucket["failures"],
                    "failure_rate": _rate(bucket["failures"], calls),
                    "avg_latency_ms": round(bucket["latency_sum"] / calls, 2) if calls else 0.0,
                }
            cache_total = self._cache_hits + self._cache_misses
            return {
                "requests": self._total,
                "failures": self._failures,
                "failure_rate": _rate(self._failures, self._total),
                "avg_latency_ms": (
                    round(self._latency_sum / self._latency_count, 2)
                    if self._latency_count else 0.0
                ),
                "cache": {
                    "hits": self._cache_hits,
                    "misses": self._cache_misses,
                    "hit_rate": _rate(self._cache_hits, cache_total),
                },
                "providers": providers,
            }
