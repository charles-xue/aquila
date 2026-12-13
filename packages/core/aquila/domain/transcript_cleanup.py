"""Collapse looping hallucinations in finalized ASR transcripts.

Streaming/Whisper-style ASR sometimes gets stuck in a loop and emits the same
n-gram many times: ``你好你好你好你好你好`` or
``I go to the store, I go to the store, I go to the store``.  This is distinct
from the boundary echo handled by :mod:`stable_prefix`: there the repeated
fragment straddles two consecutive hypotheses; here a *completed* utterance
contains an internal loop.

The module is a pure, dependency-free post-processor so it can sit on any ASR
output (browser Web Speech, faster-whisper, server ASR) without touching the
recognition engine.

Design goals:
  - remove only *long enough* loops (>= ``min_repeats``) so natural reduplication
    (``看看``, ``哈哈哈哈``, ``very very``) is preserved;
  - prefer the shortest repeating unit, so ``ABABAB`` collapses to ``AB`` not
    ``ABAB``;
  - report what was changed (``CleanupResult``) for observability / metrics.
"""
from __future__ import annotations

import re
from dataclasses import dataclass

# Whitespace is kept out of tokens; joining is controlled by language.
_CJK_RE = re.compile(r"[\u3400-\u9fff\u3040-\u30ff\uac00-\ud7af]")


@dataclass(frozen=True)
class CleanupResult:
    text: str
    changed: bool
    removed_units: int  # how many duplicate loop units were dropped

    def __bool__(self) -> bool:
        return self.changed


def _is_cjk(text: str) -> bool:
    return bool(_CJK_RE.search(text))


def _tokenize(text: str) -> tuple[list[str], str]:
    """Return (tokens, joiner). CJK -> per character; else -> per word."""
    if _is_cjk(text):
        # Keep each char, drop whitespace (CJK rarely needs it inside a loop).
        return [c for c in text if not c.isspace()], ""
    return text.split(), " "


def _norm(token: str) -> str:
    """Comparison form: strip trailing punctuation so a final copy without a
    comma/period still matches earlier copies that have one."""
    return token.rstrip(",.;!?，。！？；:：")


def _collapse(tokens: list[str], min_repeats: int, max_unit: int) -> tuple[list[str], int]:
    """Collapse loops left to right; return (tokens, removed_count).

    Two safeguards against false positives:
      - single-token units are never collapsed (``哈哈哈哈``, ``看看`` are
        natural reduplication, not hallucinations);
      - comparison ignores trailing punctuation, so ``store, store, store``
        and ``store, store, store.`` both count as the same loop unit.
    """
    out: list[str] = []
    i = 0
    removed = 0
    n = len(tokens)
    norm = [_norm(t) for t in tokens]
    # A loop needs at least min_repeats copies; cap unit length so we never
    # accidentally treat a whole sentence as a one-off "unit".
    max_unit = max(2, min(max_unit, n // max(2, min_repeats)))
    while i < n:
        best_len = 0
        best_reps = 0
        # start at 2: never collapse a single repeated token.
        for ulen in range(2, max_unit + 1):
            if i + ulen > n:
                break
            unit = norm[i:i + ulen]
            if not any(unit):
                continue
            reps = 1
            while (i + (reps + 1) * ulen <= n
                   and norm[i + reps * ulen:i + (reps + 1) * ulen] == unit):
                reps += 1
            if reps >= min_repeats and reps > best_reps:
                best_len, best_reps = ulen, reps
        if best_reps:
            out.extend(tokens[i:i + best_len])
            removed += best_reps - 1
            i += best_len * best_reps
        else:
            out.append(tokens[i])
            i += 1
    return out, removed


def cleanup_transcript(
    text: str,
    min_repeats: int = 3,
    max_unit_tokens: int = 24,
) -> CleanupResult:
    """Collapse looped n-grams in a finalized transcript.

    Args:
        text: The utterance to clean.
        min_repeats: Minimum consecutive copies before a run counts as a loop.
            Defaults to 3 so natural pairs/triples (``看看``, ``very very``)
            survive. Set to 2 for more aggressive cleanup.
        max_unit_tokens: Longest repeating unit considered (in tokens). Caps
            cost and avoids mistaking an entire utterance for a loop.

    Returns:
        CleanupResult with the cleaned text and change metadata. Empty/blank
        input is returned unchanged.
    """
    if not text or not text.strip():
        return CleanupResult(text=text, changed=False, removed_units=0)

    min_repeats = max(2, int(min_repeats))
    tokens, joiner = _tokenize(text)
    if len(tokens) < min_repeats * 1:
        return CleanupResult(text=text, changed=False, removed_units=0)

    cleaned, removed = _collapse(tokens, min_repeats, int(max_unit_tokens))
    if removed == 0:
        return CleanupResult(text=text, changed=False, removed_units=0)

    if joiner:
        result_text = joiner.join(cleaned)
    else:
        result_text = "".join(cleaned)
    # For word-based languages, restore a single trailing period spacing is
    # unnecessary; commas attached to tokens are preserved as-is.
    return CleanupResult(text=result_text, changed=result_text != text, removed_units=removed)


def cleanup_stream(text: str, min_repeats: int = 3) -> CleanupResult:
    """Alias with tighter defaults for live incremental captions."""
    return cleanup_transcript(text, min_repeats=min_repeats, max_unit_tokens=16)
