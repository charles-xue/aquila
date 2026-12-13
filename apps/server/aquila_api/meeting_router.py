"""Bilingual meeting-minutes API, kept separate from the realtime socket app."""
from __future__ import annotations

from fastapi import APIRouter, HTTPException
from fastapi.responses import HTMLResponse, Response

from aquila.domain.meeting_minutes import build_minutes, minutes_to_markdown
from aquila_api.config import WEB_DIR

router = APIRouter()


def _session(session_id: int) -> dict:
    # Resolve at request time so tests and embedders can replace the app store.
    from aquila_api import app as app_module
    record = app_module.session_store.get(session_id)
    if record is None:
        raise HTTPException(status_code=404, detail="session not found")
    return record


@router.get("/sessions/{session_id}/minutes")
async def session_minutes(session_id: int, target_lang: str = "zh"):
    try:
        return build_minutes(_session(session_id), target_lang=target_lang[:12])
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@router.get("/sessions/{session_id}/minutes.md")
async def session_minutes_markdown(session_id: int, target_lang: str = "zh"):
    try:
        minutes = build_minutes(_session(session_id), target_lang=target_lang[:12])
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    return Response(
        content=minutes_to_markdown(minutes),
        media_type="text/markdown; charset=utf-8",
        headers={"Content-Disposition": f'attachment; filename="aquila-session-{session_id}-minutes.md"'},
    )


@router.get("/meetings", response_class=HTMLResponse)
async def meetings_page():
    return HTMLResponse((WEB_DIR / "meetings.html").read_text(encoding="utf-8"))
