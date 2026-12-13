"""Wait-k chunk output decision endpoints (SimulWhisper design, text-level only).

Session-based: create a session with a k value, feed incremental source tokens,
and ask for emit decisions. Pure token-counting -- no model, no attention, no GPU.
Advisory only: nothing is translated or executed here.
"""

from __future__ import annotations

import uuid
from typing import Any

from fastapi import APIRouter
from pydantic import BaseModel, Field

from aquila.domain.wait_k import WaitKPolicy, compare_wait_k

router = APIRouter()

_SESSIONS: dict[str, WaitKPolicy] = {}


class SessionIn(BaseModel):
    k: int = Field(default=3, ge=1, le=50)


class FeedIn(BaseModel):
    sid: str
    tokens: list[str] = Field(default_factory=list, max_length=2000)


class DecideIn(BaseModel):
    sid: str
    require_boundary: bool = False
    commit: int = 0


class CompareIn(BaseModel):
    ks: list[int] = Field(default_factory=lambda: [1, 3, 5, 8])
    n_source: int = Field(default=10, ge=0)


@router.get("/api/wait-k/catalog")
def catalog() -> dict[str, Any]:
    return {
        "method": "wait-k：等待 k 个源 token 后输出首个目标 token，此后每读入一个源 token 允许多输出一个",
        "tradeoff": "k 越小延迟越低但改动风险越高；k 越大越稳定但滞后",
        "endpoints": ["/session", "/{sid}/feed", "/{sid}/decide", "/{sid}/state", "/compare"],
        "note": "纯 token 计数 + 标点边界，无模型；决策是建议，不翻译不执行",
    }


@router.post("/api/wait-k/session")
def new_session(req: SessionIn) -> dict[str, Any]:
    sid = uuid.uuid4().hex[:12]
    _SESSIONS[sid] = WaitKPolicy(k=req.k)
    return {"sid": sid, "k": req.k}


@router.post("/api/wait-k/feed")
def feed(req: FeedIn) -> dict[str, Any]:
    p = _SESSIONS.get(req.sid)
    if p is None:
        return {"error": "unknown sid"}
    p.feed(req.tokens)
    return {"sid": req.sid, "n_source": p.n_source, "allowed_tokens": p.allowed_tokens(), "pending": p.pending()}


@router.post("/api/wait-k/decide")
def decide(req: DecideIn) -> dict[str, Any]:
    p = _SESSIONS.get(req.sid)
    if p is None:
        return {"error": "unknown sid"}
    dec = p.emit_until_boundary() if req.require_boundary else p.should_emit()
    committed = p.commit(req.commit) if req.commit else 0
    return {
        "sid": req.sid,
        "decision": {
            "can_emit": dec.can_emit,
            "allowed_tokens": dec.allowed_tokens,
            "start_index": dec.start_index,
            "reason": dec.reason,
            "at_boundary": dec.at_boundary,
        },
        "committed": committed,
        "pending": p.pending(),
    }


@router.get("/api/wait-k/{sid}/state")
def state(sid: str) -> dict[str, Any]:
    p = _SESSIONS.get(sid)
    if p is None:
        return {"error": "unknown sid"}
    return {
        "sid": sid,
        "k": p.k,
        "n_source": p.n_source,
        "emitted": p.emitted,
        "allowed_tokens": p.allowed_tokens(),
        "pending": p.pending(),
        "latency_proxy": p.latency_proxy(),
        "stability_proxy": round(p.stability_proxy(), 3),
        "last_decisions": [
            {"can_emit": d.can_emit, "reason": d.reason, "at_boundary": d.at_boundary}
            for d in p.history[-8:]
        ],
    }


@router.post("/api/wait-k/compare")
def compare(req: CompareIn) -> dict[str, Any]:
    return {"rows": compare_wait_k(req.ks, req.n_source)}
