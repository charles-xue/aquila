"""Bilingual SRT export and lightweight speaker diarisation.

A conference transcript (see ``rooms.RoomManager.save_transcript``) records each
utterance with ``speaker`` / ``original`` / optional ``translated`` and an epoch
``at`` timestamp. This module turns such a transcript into a downloadable
two-line SRT (source + translation) and can *infer* speaker turns when the
upstream ASR did not label every fragment (diarisation-lite: consecutive
unlabelled fragments inside a short pause belong to the same speaker).

Pure standard library, deterministic, unit-testable without audio networks.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Any, Iterable, Mapping


def _ts(seconds: float) -> str:
    """Format seconds as SRT ``HH:MM:SS,mmm``."""
    seconds = max(0.0, float(seconds))
    ms = int(round(seconds * 1000))
    h, rem = divmod(ms, 3_600_000)
    m, rem = divmod(rem, 60_000)
    s, milli = divmod(rem, 1000)
    return f"{h:02d}:{m:02d}:{s:02d},{milli:03d}"


def _vtt_ts(seconds: float) -> str:
    """Format seconds as WebVTT ``HH:MM:SS.mmm`` (dot, not comma)."""
    seconds = max(0.0, float(seconds))
    ms = int(round(seconds * 1000))
    h, rem = divmod(ms, 3_600_000)
    m, rem = divmod(rem, 60_000)
    s, milli = divmod(rem, 1000)
    return f"{h:02d}:{m:02d}:{s:02d}.{milli:03d}"


def _text(value: Any) -> str:
    return str(value or "").strip()


def infer_speakers(
    utterances: Iterable[Mapping[str, Any]],
    pause_threshold: float = 1.2,
) -> list[dict[str, Any]]:
    """Attach a stable ``speaker`` label to unlabelled fragments.

    Rule: a fragment that follows another within ``pause_threshold`` seconds
    keeps the previous speaker; a longer pause starts a new turn. Explicit
    speaker labels always win and reset the current turn.
    """
    out: list[dict[str, Any]] = []
    current = "说话人1"
    speaker_no = 1
    prev_end: float | None = None

    for item in utterances:
        row = dict(item)
        at = float(row.get("at") or 0.0)
        dur = float(row.get("duration") or 0.0)
        label = _text(row.get("speaker"))

        if label:
            current = label
        elif prev_end is not None and at - prev_end > pause_threshold:
            speaker_no += 1
            current = f"说话人{speaker_no}"

        row["speaker"] = current
        out.append(row)
        prev_end = max(at, at + dur)
    return out


def _cue_lines(
    transcript: Iterable[Mapping[str, Any]],
    target_lang: str = "zh",
    include_source: bool = True,
) -> list[dict[str, Any]]:
    """Normalise a transcript into timed cues (shared by SRT / WebVTT).

    Each cue carries ``start``/``end`` seconds plus the display ``lines``
    (source and/or translation) and optional ``speaker``. Time alignment and
    translation selection live here so both formats stay consistent.
    """
    rows = list(transcript)
    if not rows:
        return []
    base = min(float(r.get("at") or 0.0) for r in rows)
    cues: list[dict[str, Any]] = []
    for idx, row in enumerate(rows, start=1):
        start = float(row.get("at") or 0.0) - base
        duration = float(row.get("duration") or 0.0)
        if duration <= 0:
            if idx < len(rows):
                duration = max(0.8, min(8.0, float(rows[idx].get("at") or 0.0) - float(row.get("at") or 0.0)))
            else:
                duration = 2.0
        end = start + duration

        source = _text(row.get("original") or row.get("text"))
        translated = _text(row.get("translated"))
        if not translated:
            interp = row.get("interpretations") or {}
            if isinstance(interp, Mapping):
                translated = _text(interp.get(target_lang))

        lines: list[str] = []
        if include_source:
            lines.append(source)
        if translated:
            lines.append(f"[{target_lang}] {translated}")
        lines = [line for line in lines if line]
        if not lines:
            continue
        cues.append({
            "index": idx,
            "start": start,
            "end": end,
            "lines": lines,
            "speaker": _text(row.get("speaker")),
        })
    return cues


def build_bilingual_srt(
    transcript: Iterable[Mapping[str, Any]],
    target_lang: str = "zh",
    include_source: bool = True,
) -> str:
    """Render a transcript as a two-line SRT block.

    Each cue shows the source text and, when present, the translation prefixed
    with the target language. ``translated`` is used directly when available;
    otherwise the first ``interpretations[target_lang]`` entry is used.
    """
    blocks: list[str] = []
    for cue in _cue_lines(transcript, target_lang, include_source):
        header = f"{cue['index']}\n{_ts(cue['start'])} --> {_ts(cue['end'])}"
        if cue["speaker"]:
            header += f"  <{cue['speaker']}>"
        blocks.append(f"{header}\n" + "\n".join(cue["lines"]) + "\n")
    return "\n".join(blocks)


def build_bilingual_vtt(
    transcript: Iterable[Mapping[str, Any]],
    target_lang: str = "zh",
    include_source: bool = True,
) -> str:
    """Render a transcript as WebVTT (SRT/WebVTT dual-format parity).

    Output starts with the mandatory ``WEBVTT`` header and uses ``HH:MM:SS.mmm``
    timestamps. Speaker and translation are wrapped in VTT cue spans so web
    players can style them; the plain text remains readable without CSS.
    """
    lines_out: list[str] = ["WEBVTT", ""]
    for cue in _cue_lines(transcript, target_lang, include_source):
        header = f"{_vtt_ts(cue['start'])} --> {_vtt_ts(cue['end'])}"
        if cue["speaker"]:
            header += f" align:start position:0%"
        lines_out.append(header)
        if cue["speaker"]:
            lines_out.append(f"<v {cue['speaker']}>")
        for text_line in cue["lines"]:
            if text_line.startswith(f"[{target_lang}] "):
                lines_out.append(f"<c.translation>{text_line}</c>")
            else:
                lines_out.append(text_line)
        lines_out.append("")
    return "\n".join(lines_out).rstrip() + "\n"


def transcript_from_room(record: Mapping[str, Any]) -> list[dict[str, Any]]:
    """Flatten a room record into utterance rows with source + translations."""
    rows: list[dict[str, Any]] = []
    for raw in record.get("transcript") or []:
        row = dict(raw)
        translated = row.get("translated")
        if not translated and row.get("source_lang"):
            alg = row.get("alternate_langs") or []
            if alg:
                translated = alg[0]
        if translated:
            row["translated"] = translated
        rows.append(row)
    return rows
