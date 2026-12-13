"""Interpretation lab API: translation memory, round-trip quality, domain packs,
voice-print consistency, latency waterfall, incremental minutes, batch pipeline
and offline-ASR capability.  Self-contained APIRouter mounted in app.py.
"""
from __future__ import annotations

from typing import Any

from fastapi import APIRouter
from fastapi.responses import HTMLResponse
from pydantic import BaseModel, Field

from aquila_api.config import WEB_DIR
from aquila.domain.interpretation_lab import (
    batch_pipeline_plan,
    domain_pack,
    incremental_minutes,
    latency_waterfall,
    list_domain_packs,
    offline_asr_capability,
    roundtrip_quality,
    tm_lookup,
    voice_print_bindings,
)

router = APIRouter()


@router.get("/lab", response_class=HTMLResponse)
def lab_page() -> str:
    """Standalone interpretation-lab client page."""
    return (WEB_DIR / "lab.html").read_text(encoding="utf-8")


class TMRequest(BaseModel):
    source: str
    memory: list[dict[str, Any]] = Field(default_factory=list)
    threshold: float = 0.62
    limit: int = 3


class RoundtripRequest(BaseModel):
    source: str
    translated: str
    back_translated: str


class BatchRequest(BaseModel):
    files: list[str] = Field(default_factory=list)
    steps: list[str] = Field(default_factory=lambda: ["transcribe", "translate", "subtitle", "tts"])
    concurrency: int = 2


class VoicePrintRequest(BaseModel):
    speakers: list[str] = Field(default_factory=list)
    overrides: dict[str, str] = Field(default_factory=dict)


class MinutesRequest(BaseModel):
    turns: list[dict[str, Any]] = Field(default_factory=list)


class LatencyRequest(BaseModel):
    stages: dict[str, float] = Field(default_factory=dict)


class OfflineAsrRequest(BaseModel):
    installed: bool = False
    model: str = ""


@router.post("/lab/tm")
def lab_tm(req: TMRequest) -> dict[str, Any]:
    return {"hits": tm_lookup(req.source, req.memory, req.threshold, req.limit)}


@router.post("/lab/roundtrip")
def lab_roundtrip(req: RoundtripRequest) -> dict[str, Any]:
    return roundtrip_quality(req.source, req.translated, req.back_translated)


@router.post("/lab/batch-plan")
def lab_batch(req: BatchRequest) -> dict[str, Any]:
    return batch_pipeline_plan(req.files, req.steps, req.concurrency)


@router.post("/lab/voice-print")
def lab_voice_print(req: VoicePrintRequest) -> dict[str, Any]:
    return {"bindings": voice_print_bindings(req.speakers, req.overrides)}


@router.get("/lab/domain-packs")
def lab_domain_packs() -> dict[str, Any]:
    return {"packs": list_domain_packs()}


@router.get("/lab/domain-pack/{name}")
def lab_domain_pack(name: str) -> dict[str, Any]:
    pack = domain_pack(name)
    if not pack:
        return {"error": "unknown domain pack", "name": name}
    return pack


@router.post("/lab/minutes")
def lab_minutes(req: MinutesRequest) -> dict[str, Any]:
    return incremental_minutes(req.turns)


@router.post("/lab/latency")
def lab_latency(req: LatencyRequest) -> dict[str, Any]:
    return latency_waterfall(req.stages)


@router.post("/lab/offline-asr")
def lab_offline_asr(req: OfflineAsrRequest) -> dict[str, Any]:
    return offline_asr_capability(req.installed, req.model)
