"""Parse-only device-control intent endpoints (xiaozhi MCP design).

Exposes the text-level intent parser. IMPORTANT: these endpoints only PARSE
transcript fragments into structured instructions -- they never execute device
commands or talk to hardware. Mounted with one include_router line.
"""

from __future__ import annotations

from typing import Any

from fastapi import APIRouter
from pydantic import BaseModel

from aquila.domain.device_intent import (
    DEVICE_ACTIONS,
    parse_intent,
    parse_intents,
)

router = APIRouter()


class IntentIn(BaseModel):
    text: str = ""


class IntentsIn(BaseModel):
    fragments: list[str] = []


@router.post("/api/device-intent/parse")
def parse_one(req: IntentIn) -> dict[str, Any]:
    intent = parse_intent(req.text)
    if intent is None:
        return {"found": False, "instruction": None}
    return {"found": True, "instruction": intent.to_dict()}


@router.post("/api/device-intent/parse-many")
def parse_many(req: IntentsIn) -> dict[str, Any]:
    instructions = parse_intents(req.fragments)
    return {"count": len(instructions), "instructions": instructions}


@router.get("/api/device-intent/catalog")
def catalog() -> dict[str, Any]:
    """List recognised devices/actions (read-only, for UI hints)."""
    out: dict[str, list[str]] = {}
    for device, actions in DEVICE_ACTIONS.items():
        out[device] = sorted(actions.keys())
    return {"devices": out, "executable": False}
