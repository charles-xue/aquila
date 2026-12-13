"""Self-contained API router for the four QA/data capabilities:

  * golden-set quality regression (BLEU + term retention)
  * versioned full-data backup export / import
  * device voice trace replay (accept a trace, return analysis)
  * optional server-side ASR capability + transcription

Everything is mounted via ``app.state`` dependencies set in app.py, so this
module never imports ``app`` (no circular import) and stays independently
testable.  Only one line is added to app.py: ``app.include_router(router)``.
"""
from __future__ import annotations

from typing import Any

from fastapi import APIRouter, HTTPException, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field

from aquila.domain.asr import Transcript
from aquila.domain.backup import build_backup, merge_plan, serialize, validate
from aquila.domain.quality_eval import evaluate_suite, builtin_golden
from aquila.domain.voice_trace import VoiceTrace

router = APIRouter()


# ---------- quality regression ----------

class EvalCase(BaseModel):
    id: str
    source: str = ""
    reference: str = ""
    references: list[str] = []
    terms: list[str] = []
    domain: str = ""


class QualityRunRequest(BaseModel):
    cases: list[EvalCase] = Field(default_factory=list)
    hypotheses: dict[str, str] = Field(default_factory=dict)
    domain: str = ""
    min_bleu: float = 0.20
    min_term_coverage: float = 1.0


@router.get("/quality/golden")
def quality_golden(domain: str = "") -> dict[str, Any]:
    cases = builtin_golden(domain)
    return {"count": len(cases), "cases": cases}


@router.post("/quality/eval")
def quality_eval(req: QualityRunRequest) -> dict[str, Any]:
    cases = [c.model_dump() for c in req.cases] or builtin_golden(req.domain)
    if not cases:
        raise HTTPException(status_code=400, detail="no golden cases to evaluate")
    return evaluate_suite(
        cases, req.hypotheses,
        min_bleu=req.min_bleu,
        min_term_coverage=req.min_term_coverage,
    )


# ---------- data backup / restore ----------

def _stores(request: Request) -> tuple[Any, Any, Any]:
    st = request.app.state
    # Tests inject isolated stores via app.state; the real app keeps them as
    # module-level singletons. Import lazily to avoid a circular dependency.
    if all(hasattr(st, n) for n in ("history_store", "glossary_store", "session_store")):
        return st.history_store, st.glossary_store, st.session_store
    try:
        from aquila_api import app as real_app
        return real_app.history_store, real_app.glossary_store, real_app.session_store
    except Exception as exc:  # noqa: BLE001
        raise HTTPException(status_code=503, detail=f"stores unavailable: {exc}")


@router.get("/backup/export")
def backup_export(request: Request, note: str = ""):
    from fastapi.responses import PlainTextResponse

    h, g, s = _stores(request)
    env = build_backup(
        history=h.list(limit=500),
        glossary=g.list(),
        sessions=s.list(limit=500),
        note=note,
    )
    return PlainTextResponse(
        serialize(env),
        media_type="application/json",
        headers={"Content-Disposition": 'attachment; filename="aquila-backup.json"'},
    )


class BackupImportRequest(BaseModel):
    backup: dict[str, Any]


def _apply_plan(stores: tuple[Any, Any, Any], plan: dict[str, Any]) -> dict[str, int]:
    history, glossary, sessions = stores
    applied = {"history": 0, "glossary": 0, "sessions": 0}
    # History rows: re-add with original fields (store assigns a fresh id).
    for row in plan["history"]["to_add"]:
        history.add(
            row.get("source_lang", ""), row.get("target_lang", ""),
            row.get("original", ""), row.get("translated", ""),
            row.get("mode", "cloud"), row.get("provider", ""),
        )
        applied["history"] += 1
    for row in plan["glossary"]["to_add"]:
        glossary.add(
            row.get("source", ""), row.get("target", ""),
            row.get("source_lang", ""), row.get("target_lang", ""),
        )
        applied["glossary"] += 1
    for row in plan["sessions"]["to_add"]:
        # SessionStore.save expects raw transcript list + participants; import
        # reconstructs from the persisted JSON strings.
        import json

        transcript = row.get("transcript", "[]")
        if isinstance(transcript, str):
            try:
                transcript = json.loads(transcript)
            except (ValueError, TypeError):
                transcript = []
        participants = row.get("participants", "[]")
        if isinstance(participants, str):
            try:
                participants = json.loads(participants)
            except (ValueError, TypeError):
                participants = []
        sessions.save(str(row.get("room_id", "imported")), transcript, participants)
        applied["sessions"] += 1
    return applied


@router.post("/backup/import")
def backup_import(request: Request, payload: BackupImportRequest) -> dict[str, Any]:
    ok, err = validate(payload.backup)
    if not ok:
        raise HTTPException(status_code=400, detail=err)
    stores = _stores(request)
    h, g, s = stores
    plan = merge_plan(
        payload.backup,
        {"history": h.list(limit=500), "glossary": g.list(), "sessions": s.list(limit=500)},
    )
    applied = _apply_plan(stores, plan)
    return {
        "ok": True,
        "applied": applied,
        "skipped": {k: plan[k]["skipped"] for k in plan},
    }


# ---------- device voice trace ----------

class TraceRequest(BaseModel):
    session_id: str = ""
    events: list[dict[str, Any]] = Field(default_factory=list)


@router.post("/voice-trace/analyze")
def trace_analyze(payload: TraceRequest) -> dict[str, Any]:
    if not payload.events:
        raise HTTPException(status_code=400, detail="no events supplied")
    return VoiceTrace.from_events(payload.session_id, payload.events).report()


@router.get("/voice-trace/capability")
def trace_capability() -> dict[str, Any]:
    return {
        "stages": ["wake", "vad_start", "vad_end", "stt", "mt", "tts",
                   "tts_start", "tts_stop", "abort", "error"],
        "note": "POST events to /voice-trace/analyze for replay analysis; "
                "live /ws/voice sessions are recorded automatically and listed "
                "by GET /voice-trace/sessions.",
    }


def _trace_store(request: Request):
    """Resolve the finished-session trace store (tests inject via app.state)."""
    store = getattr(request.app.state, "trace_store", None)
    if store is not None:
        return store
    try:
        from aquila_api import app as real_app
        return getattr(real_app, "voice_trace_store", None)
    except Exception:  # noqa: BLE001
        return None


@router.get("/voice-trace/sessions")
def trace_sessions(request: Request) -> dict[str, Any]:
    """List summaries of completed /ws/voice sessions (newest first)."""
    store = _trace_store(request)
    if store is None:
        return {"items": [], "total": 0}
    return {"items": store.list(), "total": len(store)}


@router.get("/voice-trace/sessions/{session_id}")
def trace_session_detail(request: Request, session_id: str) -> dict[str, Any]:
    """Return the full replay report for one recorded voice session."""
    store = _trace_store(request)
    report = store.get(session_id) if store is not None else None
    if report is None:
        raise HTTPException(status_code=404, detail="trace session not found")
    return {"session_id": session_id, **report}


# ---------- optional server-side ASR ----------

class AsrRequest(BaseModel):
    audio_b64: str = ""
    language: str = "auto"
    initial_prompt: str = ""


@router.get("/asr/capability")
def asr_capability(request: Request) -> dict[str, Any]:
    mgr = getattr(request.app.state, "asr_manager", None)
    if mgr is None:
        return {"available": False, "configured": "none",
                "reason": "ASR manager not initialised"}
    return mgr.capability()


@router.post("/asr/transcribe")
async def asr_transcribe(request: Request, payload: AsrRequest) -> dict[str, Any]:
    import base64

    mgr = getattr(request.app.state, "asr_manager", None)
    if mgr is None:
        raise HTTPException(status_code=503, detail="ASR manager not initialised")
    try:
        audio = base64.b64decode(payload.audio_b64, validate=True)
    except Exception:  # noqa: BLE001
        raise HTTPException(status_code=400, detail="invalid base64 audio")
    if not audio:
        raise HTTPException(status_code=400, detail="empty audio")
    try:
        result: Transcript = await mgr.transcribe(
            audio, language=payload.language, initial_prompt=payload.initial_prompt
        )
    except RuntimeError as exc:
        raise HTTPException(status_code=503, detail=str(exc))
    except Exception as exc:  # noqa: BLE001
        raise HTTPException(status_code=500, detail=f"ASR failed: {exc}")
    return result.to_dict()
