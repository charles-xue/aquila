"""Versioned data backup / restore for Aquila's SQLite stores (pure logic).

The three stores (history, glossary, sessions) are small, so a full backup is
just a versioned JSON envelope.  This module owns the *pure* parts: building
the envelope, validating an incoming envelope, and computing a merge plan that
is idempotent (re-importing the same backup adds nothing).  The infrastructure
/ API layer decides where bytes come from and performs the actual inserts.

Dedup keys:
  * history: (created_at, source_lang, original, translated)
  * glossary: (source, target, source_lang, target_lang)
  * sessions: (room_id, created_at, transcript)  -- transcript compared as text
"""
from __future__ import annotations

import json
import time
from typing import Any, Iterable, Mapping

FORMAT = "aquila-backup"
VERSION = 1
SECTIONS = ("history", "glossary", "sessions")


def _dedup_key(section: str, row: Mapping[str, Any]) -> tuple:
    if section == "history":
        return (
            round(float(row.get("created_at", 0)), 4),
            str(row.get("source_lang", "")),
            str(row.get("original", "")),
            str(row.get("translated", "")),
        )
    if section == "glossary":
        return (
            str(row.get("source", "")),
            str(row.get("target", "")),
            str(row.get("source_lang", "")),
            str(row.get("target_lang", "")),
        )
    if section == "sessions":
        transcript = row.get("transcript", "")
        if not isinstance(transcript, str):
            transcript = json.dumps(transcript, ensure_ascii=False, sort_keys=True)
        return (
            str(row.get("room_id", "")),
            round(float(row.get("created_at", 0)), 4),
            transcript,
        )
    return ()


def build_backup(
    history: Iterable[Mapping[str, Any]] = (),
    glossary: Iterable[Mapping[str, Any]] = (),
    sessions: Iterable[Mapping[str, Any]] = (),
    *,
    note: str = "",
) -> dict[str, Any]:
    """Wrap store snapshots in a versioned, self-describing envelope."""
    sections = {
        "history": [dict(r) for r in history],
        "glossary": [dict(r) for r in glossary],
        "sessions": [dict(r) for r in sessions],
    }
    return {
        "format": FORMAT,
        "version": VERSION,
        "created_at": time.time(),
        "note": str(note or ""),
        "counts": {k: len(v) for k, v in sections.items()},
        "data": sections,
    }


def serialize(backup: Mapping[str, Any]) -> str:
    return json.dumps(backup, ensure_ascii=False, indent=2, sort_keys=True)


def validate(envelope: Any) -> tuple[bool, str]:
    """Return (ok, error). Rejects malformed or unsupported envelopes."""
    if not isinstance(envelope, Mapping):
        return False, "backup must be a JSON object"
    if envelope.get("format") != FORMAT:
        return False, f"unexpected format: {envelope.get('format')!r}"
    try:
        version = int(envelope.get("version", -1))
    except (TypeError, ValueError):
        return False, "invalid version"
    if version != VERSION:
        return False, f"unsupported version: {version} (expected {VERSION})"
    data = envelope.get("data")
    if not isinstance(data, Mapping):
        return False, "missing data section"
    for section in SECTIONS:
        rows = data.get(section, [])
        if not isinstance(rows, list):
            return False, f"data.{section} must be a list"
        if any(not isinstance(r, Mapping) for r in rows):
            return False, f"data.{section} contains non-object rows"
    return True, ""


def merge_plan(
    envelope: Mapping[str, Any],
    existing: Mapping[str, Iterable[Mapping[str, Any]]],
) -> dict[str, Any]:
    """Compute which incoming rows are new, by dedup key.

    ``existing`` maps section -> current rows.  The result lists only rows
    that are not already present, so applying it twice is a no-op.
    """
    data = envelope.get("data", {})
    plan: dict[str, Any] = {}
    for section in SECTIONS:
        incoming = list(data.get(section, []) or [])
        seen = {_dedup_key(section, r) for r in (existing.get(section, []) or [])}
        to_add: list[dict[str, Any]] = []
        skipped = 0
        for row in incoming:
            key = _dedup_key(section, row)
            if key in seen:
                skipped += 1
                continue
            seen.add(key)
            to_add.append(dict(row))
        plan[section] = {"to_add": to_add, "added": len(to_add), "skipped": skipped}
    return plan
