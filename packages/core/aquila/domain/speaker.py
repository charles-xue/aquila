"""Lightweight speaker attribution for interpretation rooms.

Full diarization (Sortformer/NeMo) needs GPU-scale models and is out of scope
for this demo. This module provides the portable half: an explicitly labelled
speaker identity that flows through the room transcript and the UI, with a
stable colour so each voice stays visually distinct for the whole session.

Pure Python value helpers — no I/O, no third-party deps.
"""
from __future__ import annotations

import hashlib

# Distinct, accessible accent colours. Index chosen by a stable hash of the
# speaker label so the same speaker keeps the same colour across clients.
PALETTE: tuple[str, ...] = (
    "#667eea", "#e05252", "#2e9e6b", "#c77d1e",
    "#8e5bd0", "#1596a8", "#d1478a", "#5a7d2c",
)


def normalize_speaker(raw: object, fallback: str = "匿名") -> str:
    """Clamp a speaker label to a safe, bounded display string."""
    label = str(raw or "").strip()
    return (label or str(fallback or "").strip() or "匿名")[:40]


def speaker_color(label: str) -> str:
    """Return a stable palette colour for a speaker label."""
    if not label:
        return PALETTE[0]
    digest = hashlib.sha256(label.encode("utf-8")).digest()
    return PALETTE[digest[0] % len(PALETTE)]


def speaker_badge(label: str) -> dict:
    """Bundled identity for API payloads: {"name": ..., "color": ...}."""
    name = normalize_speaker(label)
    return {"name": name, "color": speaker_color(name)}
