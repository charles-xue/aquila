"""Replayable event trace for a device voice session (pure, dependency-free).

A :class:`VoiceTrace` records the full timeline of one ``/ws/voice`` session:
wake word, VAD speech start/end, STT, translation, TTS, and aborts -- each with
wall-clock offsets and the generation it belongs to.  The resulting report
answers the two questions that matter for a low-latency voice device:

  * *why was this turn slow?*   -> per-stage durations + bottleneck stage
  * *why did the barge-in fail?* -> abort/generation events around the turn

Timing is injectable (``clock`` callable) so the whole thing is unit-testable
without sleeping.  The module never touches the network or the WS handler; the
interfaces layer simply calls ``trace.event(...)`` at each hop.
"""
from __future__ import annotations

import time
from dataclasses import dataclass, field
from typing import Any, Callable, Iterable, Mapping, Sequence

# Canonical stage names used for latency aggregation.
STAGE_WAKE = "wake"
STAGE_VAD_START = "vad_start"
STAGE_VAD_END = "vad_end"
STAGE_STT = "stt"
STAGE_MT = "mt"
STAGE_TTS = "tts"
STAGE_TTS_START = "tts_start"
STAGE_TTS_STOP = "tts_stop"
STAGE_ABORT = "abort"
STAGE_ERROR = "error"


@dataclass
class TraceEvent:
    at: float                      # seconds since trace start
    stage: str
    generation: int = 0
    detail: str = ""
    data: dict[str, Any] = field(default_factory=dict)

    def to_dict(self) -> dict[str, Any]:
        return {
            "at": round(self.at, 3),
            "stage": self.stage,
            "generation": self.generation,
            "detail": self.detail,
            "data": self.data,
        }


class VoiceTrace:
    """Append-only event log with replay/analysis helpers."""

    def __init__(
        self,
        session_id: str = "",
        *,
        clock: Callable[[], float] | None = None,
        max_events: int = 500,
    ):
        self.session_id = session_id
        self._clock = clock or time.monotonic
        self._t0 = self._clock()
        self._events: list[TraceEvent] = []
        self.max_events = max(1, int(max_events))
        self._aborted_generations: set[int] = set()

    def event(
        self,
        stage: str,
        *,
        generation: int = 0,
        detail: str = "",
        **data: Any,
    ) -> TraceEvent:
        ev = TraceEvent(
            at=self._clock() - self._t0,
            stage=str(stage),
            generation=int(generation),
            detail=str(detail or ""),
            data={k: v for k, v in data.items() if v is not None},
        )
        if len(self._events) >= self.max_events:
            self._events.pop(0)
        self._events.append(ev)
        if stage == STAGE_ABORT:
            self._aborted_generations.add(ev.generation)
        return ev

    @property
    def events(self) -> list[TraceEvent]:
        return list(self._events)

    def turns(self) -> list[dict[str, Any]]:
        """Group events into turns keyed by generation (a new listen/abort = new gen)."""
        by_gen: dict[int, list[TraceEvent]] = {}
        order: list[int] = []
        for ev in self._events:
            if ev.generation not in by_gen:
                by_gen[ev.generation] = []
                order.append(ev.generation)
            by_gen[ev.generation].append(ev)
        return [
            {"generation": g, "events": [e.to_dict() for e in by_gen[g]]}
            for g in order
        ]

    def _pair_duration(
        self, events: Sequence[TraceEvent], start: str, end: str
    ) -> float | None:
        """Duration between the first ``start`` and the next ``end`` after it."""
        start_at = next((e.at for e in events if e.stage == start), None)
        if start_at is None:
            return None
        end_at = next(
            (e.at for e in events if e.stage == end and e.at >= start_at), None
        )
        if end_at is None:
            return None
        return round((end_at - start_at) * 1000, 1)

    def report(self) -> dict[str, Any]:
        """Build the replayable summary: timeline, stage latencies, bottleneck, aborts."""
        by_gen: dict[int, list[TraceEvent]] = {}
        for ev in self._events:
            by_gen.setdefault(ev.generation, []).append(ev)

        turns: list[dict[str, Any]] = []
        for gen in sorted(by_gen):
            evs = by_gen[gen]
            stages_ms = {
                "vad_ms": self._pair_duration(evs, STAGE_VAD_START, STAGE_VAD_END),
                "stt_ms": self._delta_after(evs, STAGE_VAD_END, STAGE_STT),
                # Prefer the explicit STT->MT hop; fall back to STT->TTS-start
                # when the pipeline didn't emit a separate MT event.
                "mt_ms": self._delta_after(evs, STAGE_STT, STAGE_MT)
                         if any(e.stage == STAGE_MT for e in evs)
                         else self._pair_duration(evs, STAGE_STT, STAGE_TTS_START),
                "tts_ms": self._pair_duration(evs, STAGE_TTS_START, STAGE_TTS_STOP),
            }
            known = {k: v for k, v in stages_ms.items() if v is not None}
            bottleneck = max(known, key=known.get) if known else ""
            total_ms = round((evs[-1].at - evs[0].at) * 1000, 1)
            turns.append({
                "generation": gen,
                "event_count": len(evs),
                "total_ms": total_ms,
                "stages_ms": stages_ms,
                "bottleneck": bottleneck,
                "aborted": gen in self._aborted_generations,
                "had_error": any(e.stage == STAGE_ERROR for e in evs),
            })

        all_stages: dict[str, list[float]] = {}
        for t in turns:
            for name, ms in t["stages_ms"].items():
                if ms is not None:
                    all_stages.setdefault(name, []).append(ms)
        averages = {
            name: round(sum(vals) / len(vals), 1)
            for name, vals in all_stages.items()
        }
        overall_bottleneck = max(averages, key=averages.get) if averages else ""

        return {
            "session_id": self.session_id,
            "event_count": len(self._events),
            "duration_ms": round((self._events[-1].at - self._events[0].at) * 1000, 1)
                           if self._events else 0.0,
            "timeline": [e.to_dict() for e in self._events],
            "turns": turns,
            "avg_stages_ms": averages,
            "bottleneck": overall_bottleneck,
            "abort_count": sum(1 for e in self._events if e.stage == STAGE_ABORT),
            "error_count": sum(1 for e in self._events if e.stage == STAGE_ERROR),
        }

    @staticmethod
    def _delta_after(
        events: Sequence[TraceEvent], anchor: str, target: str
    ) -> float | None:
        """Time from the first ``anchor`` event to the next ``target`` event."""
        anchor_at = next((e.at for e in events if e.stage == anchor), None)
        if anchor_at is None:
            return None
        target_at = next(
            (e.at for e in events if e.stage == target and e.at >= anchor_at), None
        )
        if target_at is None:
            return None
        return round((target_at - anchor_at) * 1000, 1)

    @classmethod
    def from_events(
        cls, session_id: str, events: Iterable[Mapping[str, Any]]
    ) -> "VoiceTrace":
        """Rebuild a trace from persisted event dicts (for replay without live timing)."""
        trace = cls(session_id)
        trace._events = [
            TraceEvent(
                at=float(e.get("at", 0)),
                stage=str(e.get("stage", "")),
                generation=int(e.get("generation", 0)),
                detail=str(e.get("detail", "")),
                data=dict(e.get("data") or {}),
            )
            for e in events
        ]
        trace._aborted_generations = {
            e.generation for e in trace._events if e.stage == STAGE_ABORT
        }
        return trace


__all__ = ["VoiceTrace", "TraceEvent"]
