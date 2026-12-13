"""Self-contained streaming ASR endpoint router (VAD + LocalAgreement).

Kept as a standalone APIRouter so it can be mounted with a single
``app.include_router(stream_router.router)`` line once the main app.py is free
of in-flight parallel edits. Endpoints hold per-session state in memory, which
is sufficient for single-instance demos (same tradeoff as the cache endpoints).
"""

from __future__ import annotations

import itertools
import time
from typing import Any

from fastapi import APIRouter
from pydantic import BaseModel, Field

from aquila.domain import AudioFrame, StablePrefixEmitter, StreamSegmenter

router = APIRouter()

_ids = itertools.count(1)
_sessions: dict[str, dict[str, Any]] = {}


class FrameIn(BaseModel):
    timestamp: float
    energy: float = Field(ge=0.0)
    text: str = ""


class HypothesisIn(BaseModel):
    hypothesis: str
    tokenizer: str = "char"  # char | word


def _new_session(kind: str) -> str:
    sid = f"{kind}-{next(_ids)}"
    _sessions[sid] = {"kind": kind}
    return sid


@router.post("/api/stream/utterances/session")
def create_utterance_session(
    energy_threshold: float = 0.15,
    post_speech_silence: float = 0.6,
    max_duration: float = 15.0,
) -> dict[str, str]:
    """Create a VAD utterance-segmentation session."""
    sid = _new_session("vad")
    _sessions[sid]["segmenter"] = StreamSegmenter(
        energy_threshold=energy_threshold,
        post_speech_silence=post_speech_silence,
        max_duration=max_duration,
    )
    return {"session_id": sid}


@router.post("/api/stream/utterances/{sid}/feed")
def feed_frame(sid: str, frame: FrameIn) -> dict[str, Any]:
    sess = _sessions.get(sid)
    if not sess or "segmenter" not in sess:
        return {"error": "unknown session", "utterance": None}
    utt = sess["segmenter"].feed(
        AudioFrame(timestamp=frame.timestamp, energy=frame.energy, text=frame.text)
    )
    return {
        "utterance": (
            {"start": utt.start, "end": utt.end, "text": utt.text, "force_cut": utt.force_cut}
            if utt else None
        ),
        "speaking": sess["segmenter"].speaking,
    }


@router.post("/api/stream/utterances/{sid}/close")
def close_utterance_session(sid: str) -> dict[str, Any]:
    sess = _sessions.get(sid)
    if not sess or "segmenter" not in sess:
        return {"error": "unknown session"}
    utt = sess["segmenter"].close()
    _sessions.pop(sid, None)
    return {"utterance": ({"text": utt.text, "start": utt.start, "end": utt.end} if utt else None)}


@router.post("/api/stream/stable/session")
def create_stable_session(tokenizer: str = "char") -> dict[str, str]:
    """Create a LocalAgreement stable-prefix session."""
    from aquila.domain import char_tokens, word_tokens

    sid = _new_session("stable")
    tok = word_tokens if tokenizer == "word" else char_tokens
    joiner = " " if tokenizer == "word" else ""
    _sessions[sid]["emitter"] = StablePrefixEmitter(tokenize=tok, joiner=joiner)
    return {"session_id": sid}


@router.post("/api/stream/stable/{sid}/update")
def update_stable(sid: str, payload: HypothesisIn) -> dict[str, Any]:
    sess = _sessions.get(sid)
    if not sess or "emitter" not in sess:
        return {"error": "unknown session"}
    emitter: StablePrefixEmitter = sess["emitter"]
    commit = emitter.update(payload.hypothesis)
    return {
        "commit": ({"text": commit.text, "reason": commit.reason} if commit else None),
        "committed_text": emitter.committed_text,
    }


@router.post("/api/stream/stable/{sid}/finalize")
def finalize_stable(sid: str) -> dict[str, Any]:
    sess = _sessions.get(sid)
    if not sess or "emitter" not in sess:
        return {"error": "unknown session"}
    tail = sess["emitter"].finalize()
    _sessions.pop(sid, None)
    return {"tail": ({"text": tail.text, "reason": tail.reason} if tail else None)}


__all__ = ["router"]
