"""Translation operations API: quality regression baseline, conversation reading
export, action-item state machine and multilingual alignment.  Self-contained
APIRouter mounted in app.py.  Uses the /ops/ prefix to avoid collision with the
parallel quality/backup/lab routers.
"""
from __future__ import annotations

from typing import Any

from fastapi import APIRouter, HTTPException
from fastapi.responses import HTMLResponse
from pydantic import BaseModel, Field

from aquila_api.config import WEB_DIR
from aquila.domain.translation_ops import (
    align_multilingual,
    board_group,
    compare_baseline,
    export_conversation,
    set_baseline,
    transition_status,
)

router = APIRouter()


@router.get("/ops", response_class=HTMLResponse)
def ops_page() -> str:
    return (WEB_DIR / "ops.html").read_text(encoding="utf-8")


class BaselineRequest(BaseModel):
    scores: dict[str, float] = Field(default_factory=dict)


class CompareRequest(BaseModel):
    baseline: dict[str, Any] = Field(default_factory=dict)
    current: dict[str, float] = Field(default_factory=dict)
    tolerance: float = 0.02


class ConversationRequest(BaseModel):
    turns: list[dict[str, Any]] = Field(default_factory=list)
    source_lang: str = "zh"
    target_lang: str = "en"


class TransitionRequest(BaseModel):
    current: str
    action: str


class BoardRequest(BaseModel):
    items: list[dict[str, Any]] = Field(default_factory=list)


class AlignmentRequest(BaseModel):
    segments: list[dict[str, Any]] = Field(default_factory=list)
    languages: list[str] = Field(default_factory=list)


@router.post("/ops/baseline")
def ops_baseline(req: BaselineRequest) -> dict[str, Any]:
    return set_baseline(req.scores)


@router.post("/ops/regression")
def ops_regression(req: CompareRequest) -> dict[str, Any]:
    return compare_baseline(req.baseline, req.current, req.tolerance)


@router.post("/ops/export-conversation")
def ops_export_conversation(req: ConversationRequest) -> dict[str, Any]:
    return export_conversation(req.turns, req.source_lang, req.target_lang)


@router.post("/ops/transition")
def ops_transition(req: TransitionRequest) -> dict[str, Any]:
    try:
        return {"ok": True, "status": transition_status(req.current, req.action)}
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc))


@router.post("/ops/board")
def ops_board(req: BoardRequest) -> dict[str, Any]:
    return {"board": board_group(req.items)}


@router.post("/ops/alignment")
def ops_alignment(req: AlignmentRequest) -> dict[str, Any]:
    return align_multilingual(req.segments, req.languages)
