"""Self-contained text-level wake-word endpoint router (RealtimeSTT idea).

Session-based detector fed by partial transcripts; no audio model, no torch.
Mounted with one ``app.include_router(wake_router)`` line.
"""

from __future__ import annotations

import itertools
import time
from typing import Any

from fastapi import APIRouter
from pydantic import BaseModel, Field

from aquila.domain import WakeWordDetector

router = APIRouter()

_ids = itertools.count(1)
_sessions: dict[str, WakeWordDetector] = {}


class SessionIn(BaseModel):
    wake_words: list[str] = Field(default_factory=list)
    confirm_frames: int = 2
    arm_timeout: float = 8.0


class FrameIn(BaseModel):
    text: str


@router.post("/api/wake/session")
def create_session(cfg: SessionIn) -> dict[str, Any]:
    sid = f"wake-{next(_ids)}"
    try:
        det = WakeWordDetector(
            wake_words=tuple(cfg.wake_words) or None,
            confirm_frames=cfg.confirm_frames,
            arm_timeout=cfg.arm_timeout,
        )
    except ValueError as e:
        return {"error": str(e)}
    _sessions[sid] = det
    return {"session_id": sid, "state": det.state}


@router.post("/api/wake/{sid}/feed")
def feed(sid: str, frame: FrameIn) -> dict[str, Any]:
    det = _sessions.get(sid)
    if det is None:
        return {"error": "unknown session"}
    events = det.feed(frame.text, time.monotonic())
    return {
        "events": [
            {"kind": e.kind, "word": e.word, "matched": e.matched,
             "confidence": round(e.confidence, 3), "timestamp": round(e.timestamp, 3)}
            for e in events
        ],
        "state": det.state,
    }


@router.get("/api/wake/{sid}/state")
def state(sid: str) -> dict[str, Any]:
    det = _sessions.get(sid)
    if det is None:
        return {"error": "unknown session"}
    return {"state": det.state}


@router.delete("/api/wake/{sid}")
def close(sid: str) -> dict[str, Any]:
    existed = _sessions.pop(sid, None) is not None
    return {"closed": existed}


@router.get("/api/wake/catalog")
def catalog() -> dict[str, Any]:
    from aquila.domain.wake_word import DEFAULT_ALIASES, DEFAULT_COMMANDS

    return {
        "wake_words": [{"word": k, "aliases": list(v)} for k, v in DEFAULT_ALIASES.items()],
        "commands": [{"command": k, "aliases": list(v)} for k, v in DEFAULT_COMMANDS.items()],
        "note": "连续 confirm_frames 帧命中才唤醒（防误触）；唤醒后可下命令，超时自动回到监听",
    }
