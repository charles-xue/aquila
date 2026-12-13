"""One transcript, N target languages — fan-out helper (pure, async-friendly).

Reference: ``vendor/references/speech-relay/fanout/multi_listener.py`` — one
ASR stream broadcast to N concurrent MT+TTS listeners with a concurrency
efficiency stat. Aquila's ``/ws/conference`` handles a *pair* of participants;
this module is the reusable, transport-agnostic core for broadcasting one
recognised utterance to many languages at once (multi-listener meetings,
an earpiece feeding several displays, fan-out to several TTS voices).

Design:
* inject any ``translate(text, source_lang, target_lang)`` callable — sync or
  async, so it works with ``ResilientTranslator`` or a stub in tests;
* ``asyncio.gather(..., return_exceptions=True)`` — one listener failing never
  aborts the others (critical for N-way broadcast);
* per-listener latency + a ``parallel_efficiency`` stat (sum of listener work
  divided by wall span, mirroring the reference), so a caller can see whether
  listeners actually overlapped;
* no FastAPI / no I/O — pure domain, deterministic with a clock injection.
"""
from __future__ import annotations

import asyncio
import inspect
import time
from dataclasses import dataclass, field
from typing import Any, Awaitable, Callable, Iterable, Mapping, Sequence

TranslateFn = Callable[[str, str, str], Any]


@dataclass(frozen=True)
class FanoutTarget:
    """One listener: a unique id plus its target language."""

    target_lang: str
    listener_id: str = ""
    label: str = ""

    def __post_init__(self) -> None:
        if not self.listener_id:
            object.__setattr__(self, "listener_id", self.target_lang)


@dataclass
class FanoutResult:
    """Outcome for a single listener."""

    listener_id: str
    target_lang: str
    text: str = ""
    error: str = ""
    latency_ms: float = 0.0

    @property
    def ok(self) -> bool:
        return not self.error


async def _call_translate(
    fn: TranslateFn,
    text: str,
    source_lang: str,
    target_lang: str,
) -> str:
    result = fn(text, source_lang, target_lang)
    if inspect.isawaitable(result):
        result = await result
    return str(result or "")


async def fanout_translate(
    text: str,
    targets: Sequence[FanoutTarget],
    translate: TranslateFn,
    source_lang: str = "auto",
    *,
    clock: Callable[[], float] | None = None,
) -> list[FanoutResult]:
    """Translate one utterance to every target concurrently.

    A listener whose translate call raises produces a ``FanoutResult`` with a
    populated ``error``; the rest are unaffected. ``clock`` is injectable so
    latency maths can be tested deterministically.
    """
    now = clock or time.perf_counter
    targets = list(targets)
    if not targets:
        return []

    async def one(target: FanoutTarget) -> FanoutResult:
        started = now()
        try:
            translated = await _call_translate(translate, text, source_lang, target.target_lang)
            return FanoutResult(
                listener_id=target.listener_id,
                target_lang=target.target_lang,
                text=translated,
                latency_ms=round((now() - started) * 1000, 3),
            )
        except Exception as exc:  # noqa: BLE001 - isolate listener failures
            return FanoutResult(
                listener_id=target.listener_id,
                target_lang=target.target_lang,
                error=f"{type(exc).__name__}: {exc}",
                latency_ms=round((now() - started) * 1000, 3),
            )

    results = await asyncio.gather(*(one(t) for t in targets))
    return list(results)


def concurrency_stats(results: Sequence[FanoutResult]) -> dict[str, Any]:
    """Report overlap across listeners (mirrors the reference's efficiency).

    ``parallel_efficiency = sum(listener latency) / wall span``. Without actual
    start/end timestamps the wall span is approximated by the slowest listener;
    a value near N means listeners overlapped, near 1 means they ran serially.
    """
    latencies = [max(0.0, r.latency_ms) for r in results]
    total = round(sum(latencies), 3)
    wall = round(max(latencies), 3) if latencies else 0.0
    efficiency = round(total / wall, 3) if wall > 0 else 0.0
    return {
        "listener_count": len(results),
        "ok_count": sum(1 for r in results if r.ok),
        "sum_listener_ms": total,
        "slowest_listener_ms": wall,
        "parallel_efficiency": efficiency,
        "note": "≈sum(latency)/slowest; higher means more listener overlap",
    }


def fanout_from_mapping(specs: Iterable[Mapping[str, Any]]) -> list[FanoutTarget]:
    """Build targets from loose mapping specs (e.g. WebSocket join frames)."""
    return [
        FanoutTarget(
            target_lang=str(s.get("target_lang") or s.get("lang") or ""),
            listener_id=str(s.get("listener_id") or s.get("id") or ""),
            label=str(s.get("label") or ""),
        )
        for s in specs
    ]


__all__ = [
    "FanoutTarget", "FanoutResult", "fanout_translate",
    "concurrency_stats", "fanout_from_mapping",
]
