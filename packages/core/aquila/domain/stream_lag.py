"""Streaming-translation lag metrics (AL / LAAL / time-based Stream-LA).

Reference: ``vendor/references/Hy-SimulMT`` (Tencent, 2026) reports
"StreamLAAL" (seconds, lower is better) as the latency axis of its
quality-vs-latency trade-off — but the repo ships no metric code. This module
implements the *idea* with a self-contained, deterministic formula so Aquila
can compare wait-k policies / chunk sizes on a numeric lag axis. It is meant
for internal A/B comparison, not as a bit-exact reproduction of the paper.

Concept
-------
A streaming translator emits target tokens while still consuming source.
For the ``t``-th emitted target token, let ``τ(t)`` be the source position
already consumed when it was produced. A perfectly incremental policy would
have consumed ``(t-1) * N / T`` source tokens by then (N = source length,
T = target length). The excess is the *lagging*:

    d(t) = clip(τ(t) - t * N / T, 0, N)

* **AL** (Average Lagging): ``mean(d(t))`` — lag in source-token units.
* **LAAL** (Length-Adaptive Average Lagging): ``mean(d(t) / (ideal(t) + 1))``
  — a length-normalised ratio (dimensionless); early waiting is penalised more,
  matching the "length-adaptive" intent. Lower is better for both.

The ideal emission position for target token ``t`` is ``t * N / T`` (t is
1-based): producing token ``t`` right after consuming ``t*N/T`` source tokens
is the fastest fully-incremental schedule and scores zero lag. The same 1-based
convention is used by the time-domain metric below, so the two stay consistent.
* **stream_la_s**: time-domain lag in *seconds* (the unit Hy-SimulMT's
  StreamLAAL uses), from each commit's wall-clock timestamp against an ideal
  linear emission schedule.

Input is a list of *commit* events, each a mapping with:
  ``source_pos``  — source tokens/characters consumed so far (int)
  ``target_len``  — cumulative target tokens emitted so far (int)
  ``time_s``      — optional wall-clock seconds when this commit happened

A commit that grows ``target_len`` from ``p`` to ``q`` supplies ``q - p`` target
tokens, all carrying that commit's ``source_pos`` (and timestamp).
"""
from __future__ import annotations

from typing import Any, Mapping, Sequence


def expand_commits(
    commits: Sequence[Mapping[str, Any]],
    target_len: int | None = None,
) -> list[tuple[int, float | None]]:
    """Expand commits into one ``(source_pos, time_s)`` pair per target token.

    Non-increasing ``target_len`` values contribute nothing. If fewer tokens
    than ``target_len`` were described, the last source position is repeated
    (a policy that stopped reporting is treated as still holding that prefix).
    """
    tokens: list[tuple[int, float | None]] = []
    prev = 0
    last_pos = 0
    last_time: float | None = None
    for commit in commits:
        pos = max(0, int(commit.get("source_pos") or 0))
        raw_time = commit.get("time_s")
        time_s = float(raw_time) if raw_time is not None else None
        cur = max(prev, int(commit.get("target_len") or 0))
        for _ in range(cur - prev):
            tokens.append((pos, time_s))
        if cur > prev:
            last_pos, last_time = pos, time_s
        prev = cur
    total = max(target_len or 0, prev)
    if target_len is not None and len(tokens) < target_len:
        tokens.extend([(last_pos, last_time)] * (target_len - len(tokens)))
    return tokens


def average_lagging(
    commits: Sequence[Mapping[str, Any]],
    source_len: int,
    target_len: int | None = None,
) -> float:
    """Average Lagging in source-token units (lower = more incremental)."""
    tokens = expand_commits(commits, target_len)
    total = max(target_len or 0, len(tokens))
    if total <= 0 or source_len <= 0:
        return 0.0
    ratio_n = source_len / total  # ideal emission position of token t = t*N/T
    lagged = 0.0
    for t, (pos, _time) in enumerate(tokens[:total], start=1):
        pos = min(pos, source_len)
        lagged += max(0.0, pos - t * ratio_n)
    return round(lagged / total, 4)


def length_adaptive_average_lagging(
    commits: Sequence[Mapping[str, Any]],
    source_len: int,
    target_len: int | None = None,
) -> float:
    """LAAL: length-normalised lag ratio (dimensionless, lower is better)."""
    tokens = expand_commits(commits, target_len)
    total = max(target_len or 0, len(tokens))
    if total <= 0 or source_len <= 0:
        return 0.0
    ratio_n = source_len / total
    lagged = 0.0
    for t, (pos, _time) in enumerate(tokens[:total], start=1):
        pos = min(pos, source_len)
        ideal = t * ratio_n
        d = max(0.0, pos - ideal)
        lagged += d / (ideal + 1.0)
    return round(lagged / total, 4)


def stream_la_s(
    commits: Sequence[Mapping[str, Any]],
    target_len: int | None = None,
    *,
    total_time_s: float | None = None,
) -> float | None:
    """Time-domain average lag in seconds (Stream-LA / StreamLAAL-like).

    Returns ``None`` when timestamps are missing. ``total_time_s`` defaults to
    the last commit's timestamp (the emission window).
    """
    tokens = expand_commits(commits, target_len)
    total = max(target_len or 0, len(tokens))
    if total <= 0:
        return 0.0
    times = [time for _pos, time in tokens[:total]]
    if any(time is None for time in times):
        return None
    window = total_time_s if total_time_s is not None else max(times)  # type: ignore[arg-type]
    if window is None or window <= 0:
        return 0.0
    lagged = 0.0
    for t, time in enumerate(times, start=1):
        ideal = window * t / total
        lagged += max(0.0, float(time) - ideal)  # type: ignore[arg-type]
    return round(lagged / total, 4)


def lag_report(
    commits: Sequence[Mapping[str, Any]],
    source_len: int,
    target_len: int | None = None,
    *,
    total_time_s: float | None = None,
) -> dict[str, Any]:
    """Combined AL / LAAL / time-lag summary plus token counts."""
    tokens = expand_commits(commits, target_len)
    total = max(target_len or 0, len(tokens))
    return {
        "source_len": source_len,
        "target_len": total,
        "al": average_lagging(commits, source_len, target_len),
        "laal": length_adaptive_average_lagging(commits, source_len, target_len),
        "stream_la_s": stream_la_s(commits, target_len, total_time_s=total_time_s),
        "commit_count": len(commits),
    }


__all__ = [
    "expand_commits", "average_lagging",
    "length_adaptive_average_lagging", "stream_la_s", "lag_report",
]
