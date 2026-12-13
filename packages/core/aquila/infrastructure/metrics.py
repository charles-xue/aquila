"""Lightweight in-process metrics for translation calls and cache usage.

Kept deliberately dependency-free and thread-safe: a single collector is shared
by all translator instances in the API process and read by the /metrics route.
Counters are cumulative since process start (no external time-series backend).

Usage accounting tracks characters sent to / returned from each provider so the
dashboard can show spend against the project's low-cost goal. Unit prices are
configurable via ``AQUILA_PRICING_JSON`` (CNY per 1M characters); anything not
listed is treated as free (e.g. MyMemory / Edge TTS), which keeps the zero-config
demo honest rather than inventing numbers.
"""
from __future__ import annotations

import json
import os
import threading
from collections import defaultdict


def _rate(numerator: int, denominator: int) -> float:
    return round(numerator / denominator, 4) if denominator else 0.0


def _load_pricing() -> dict[str, dict[str, float]]:
    """Load CNY-per-1M-char prices from env; unknown providers default to free."""
    raw = os.environ.get("AQUILA_PRICING_JSON", "").strip()
    if not raw:
        return {}
    try:
        data = json.loads(raw)
    except (ValueError, TypeError):
        return {}
    if not isinstance(data, dict):
        return {}
    out: dict[str, dict[str, float]] = {}
    for name, rates in data.items():
        if isinstance(rates, dict):
            try:
                out[str(name)] = {
                    "input": float(rates.get("input", 0) or 0),
                    "output": float(rates.get("output", 0) or 0),
                }
            except (ValueError, TypeError):
                continue
    return out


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
        self._pricing = _load_pricing()
        self._by_provider: dict[str, dict] = defaultdict(
            lambda: {
                "calls": 0, "failures": 0, "latency_sum": 0.0,
                "chars_in": 0, "chars_out": 0,
                "kinds": defaultdict(int),
            }
        )

    def record_cache(self, hit: bool) -> None:
        with self._lock:
            if hit:
                self._cache_hits += 1
            else:
                self._cache_misses += 1

    def record_call(
        self, provider: str, latency_ms: float, ok: bool,
        *, chars_in: int = 0, chars_out: int = 0, kind: str = "translate",
    ) -> None:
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
            bucket["chars_in"] += max(0, int(chars_in))
            bucket["chars_out"] += max(0, int(chars_out))
            bucket["kinds"][kind or "translate"] += 1

    def snapshot(self) -> dict:
        with self._lock:
            providers = {}
            total_chars_in = total_chars_out = 0
            total_cost = 0.0
            for name in sorted(self._by_provider):
                bucket = self._by_provider[name]
                calls = bucket["calls"]
                chars_in = bucket["chars_in"]
                chars_out = bucket["chars_out"]
                total_chars_in += chars_in
                total_chars_out += chars_out
                rates = self._pricing.get(name, {})
                cost = (
                    chars_in * rates.get("input", 0.0) + chars_out * rates.get("output", 0.0)
                ) / 1_000_000
                total_cost += cost
                providers[name] = {
                    "calls": calls,
                    "failures": bucket["failures"],
                    "failure_rate": _rate(bucket["failures"], calls),
                    "avg_latency_ms": round(bucket["latency_sum"] / calls, 2) if calls else 0.0,
                    "chars_in": chars_in,
                    "chars_out": chars_out,
                    "kinds": dict(bucket["kinds"]),
                    "estimated_cost_cny": round(cost, 6),
                    "priced": name in self._pricing,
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
                "usage": {
                    "chars_in": total_chars_in,
                    "chars_out": total_chars_out,
                    "chars_total": total_chars_in + total_chars_out,
                    "estimated_cost_cny": round(total_cost, 6),
                    "pricing_configured": bool(self._pricing),
                },
                "providers": providers,
            }

    def prometheus(self) -> str:
        """Render a Prometheus exposition (text/plain, no third-party deps).

        Counters are cumulative since process start. Labels are attached per
        provider; label values are escaped per the exposition format. Cost is
        emitted as a gauge because it is an estimate that depends on the
        configured price table.
        """
        snap = self.snapshot()

        def esc(value: object) -> str:
            return str(value).replace("\\", "\\\\").replace("\n", "\\n").replace('"', '\\"')

        lines: list[str] = []

        def metric(name: str, mtype: str, help_text: str, samples: list[tuple[str, float | int]]) -> None:
            lines.append(f"# HELP {name} {help_text}")
            lines.append(f"# TYPE {name} {mtype}")
            for labels, value in samples:
                lines.append(f"{name}{labels} {value}")

        metric("aquila_requests_total", "counter", "Total provider calls since start.",
               [("", snap["requests"])])
        metric("aquila_failures_total", "counter", "Total failed provider calls.",
               [("", snap["failures"])])
        metric("aquila_request_latency_ms_avg", "gauge", "Average call latency in milliseconds.",
               [("", snap["avg_latency_ms"])])
        cache = snap["cache"]
        metric("aquila_cache_hits_total", "counter", "Cache hits.",
               [("", cache["hits"])])
        metric("aquila_cache_misses_total", "counter", "Cache misses.",
               [("", cache["misses"])])
        usage = snap["usage"]
        metric("aquila_chars_in_total", "counter", "Characters sent to providers.",
               [("", usage["chars_in"])])
        metric("aquila_chars_out_total", "counter", "Characters returned by providers.",
               [("", usage["chars_out"])])
        metric("aquila_estimated_cost_cny", "gauge", "Estimated spend in CNY.",
               [("", usage["estimated_cost_cny"])])

        per_provider = snap["providers"]
        metric("aquila_provider_calls_total", "counter", "Calls per provider.",
               [(f'{{provider="{esc(name)}"}}', d["calls"])
                for name, d in per_provider.items()])
        metric("aquila_provider_failures_total", "counter", "Failures per provider.",
               [(f'{{provider="{esc(name)}"}}', d["failures"])
                for name, d in per_provider.items()])
        metric("aquila_provider_latency_ms_avg", "gauge", "Average latency per provider.",
               [(f'{{provider="{esc(name)}"}}', d["avg_latency_ms"])
                for name, d in per_provider.items()])
        metric("aquila_provider_chars_in_total", "counter", "Input chars per provider.",
               [(f'{{provider="{esc(name)}"}}', d["chars_in"])
                for name, d in per_provider.items()])
        metric("aquila_provider_cost_cny", "gauge", "Estimated cost per provider.",
               [(f'{{provider="{esc(name)}"}}', d["estimated_cost_cny"])
                for name, d in per_provider.items()])
        return "\n".join(lines) + "\n"
