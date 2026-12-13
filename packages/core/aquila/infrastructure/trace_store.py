"""In-memory store for completed voice-session trace reports.

The domain owns :class:`VoiceTrace` (event timeline + analysis); this module
only keeps the last N finished reports so operators can inspect a real session
via ``GET /voice-trace/sessions`` without the client having to POST a trace.

Design:
  - OrderedDict keyed by session_id, newest first; bounded to avoid unbounded
    growth in a long-running device gateway process.
  - A lock guards access because HTTP read endpoints run in the threadpool
    while the WebSocket writer runs on the event loop.
  - Reports are plain dicts (already produced by ``VoiceTrace.report()``), so
    the store has no dependency on the domain's internals and is trivially
    serialisable by FastAPI.
"""
from __future__ import annotations

import threading
from collections import OrderedDict
from typing import Any


class TraceStore:
    """Bounded LRU-ish store of finished voice trace reports."""

    def __init__(self, capacity: int = 50):
        self.capacity = max(1, int(capacity))
        self._items: OrderedDict[str, dict[str, Any]] = OrderedDict()
        self._lock = threading.Lock()

    def save(self, session_id: str, report: dict[str, Any]) -> None:
        if not session_id:
            return
        with self._lock:
            self._items[session_id] = report
            self._items.move_to_end(session_id)
            while len(self._items) > self.capacity:
                self._items.popitem(last=False)

    def get(self, session_id: str) -> dict[str, Any] | None:
        with self._lock:
            return self._items.get(session_id)

    def list(self) -> list[dict[str, Any]]:
        """Summaries only (no full timeline) — enough for an index endpoint."""
        with self._lock:
            # OrderedDict is oldest-first; newest must lead the listing.
            return [
                {
                    "session_id": sid,
                    "event_count": r.get("event_count", 0),
                    "duration_ms": r.get("duration_ms", 0),
                    "turns": len(r.get("turns", [])),
                    "bottleneck": r.get("bottleneck", ""),
                    "abort_count": r.get("abort_count", 0),
                    "error_count": r.get("error_count", 0),
                }
                for sid, r in reversed(self._items.items())
            ]

    def __len__(self) -> int:
        with self._lock:
            return len(self._items)


__all__ = ["TraceStore"]
