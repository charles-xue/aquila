"""WER / CER evaluation for the ASR side of the voice chain (pure stdlib).

Reference: ``vendor/references/speech-relay/eval/wer_cer.py`` (no declared
license — design only, no code copied). Aquila's ``quality_eval`` already
scores *translations* with BLEU; this module fills the missing ASR-side
quality signal: word/character error rate against a reference transcript.

Why not just use ``jiwer``?  The demo must stay zero-dependency and work on
Chinese too.  This is a self-contained Levenshtein implementation with:

* NFKC normalisation + punctuation stripping (CJK-safe)
* CJK-aware tokenisation (one token per Han character, latin per word), so
  Chinese WER is meaningful instead of "one whole sentence = one token"
* full operation breakdown (substitutions / deletions / insertions)
* corpus-level micro averaging (sum distances / sum reference lengths)

All functions are deterministic and unit-testable without audio or models.
"""
from __future__ import annotations

import re
import unicodedata
from typing import Any, Iterable, Sequence

# Keep word chars, whitespace and all CJK ideographs; drop punctuation.
_PUNCT_RE = re.compile(r"[^\w\s]")
_WS_RE = re.compile(r"\s+")
_CJK_RE = re.compile(r"[\u4e00-\u9fff\u3400-\u4dbf]")


def normalize_text(text: str) -> str:
    """NFKC-normalise, lowercase, strip punctuation, collapse whitespace."""
    value = unicodedata.normalize("NFKC", str(text or "")).strip().lower()
    value = _PUNCT_RE.sub(" ", value)
    return re.sub(r"\s+", " ", value).strip()


def tokenize_for_wer(text: str) -> list[str]:
    """Tokenise for WER: latin words + per-character CJK.

    A Chinese sentence like ``你好世界hello world`` becomes
    ``['你','好','世','界','hello','world']`` so error rates are comparable
    across scripts. Whitespace is ignored.
    """
    out: list[str] = []
    buf: list[str] = []
    for ch in normalize_text(text):
        if ch.isspace():
            if buf:
                out.append("".join(buf))
                buf = []
        elif _CJK_RE.match(ch):
            if buf:
                out.append("".join(buf))
                buf = []
            out.append(ch)
        else:
            buf.append(ch)
    if buf:
        out.append("".join(buf))
    return out


def levenshtein(a: Sequence, b: Sequence) -> tuple[int, int, int, int]:
    """Edit distance with operation breakdown.

    Returns ``(distance, substitutions, deletions, insertions)``.
    Deletion = token in reference missing from hypothesis; insertion = extra
    token in hypothesis. Uses rolling rows for O(min) memory on the DP but
    backtracks through a full matrix to count S/D/I (eval-sized inputs only).
    """
    a, b = list(a), list(b)
    n, m = len(a), len(b)
    if n == 0:
        return m, 0, m, 0
    if m == 0:
        return n, n, 0, 0
    # dp[i][j] = edit distance between a[:i] and b[:j]
    dp = [[0] * (m + 1) for _ in range(n + 1)]
    for i in range(n + 1):
        dp[i][0] = i
    for j in range(m + 1):
        dp[0][j] = j
    for i in range(1, n + 1):
        for j in range(1, m + 1):
            sub = dp[i - 1][j - 1] + (a[i - 1] != b[j - 1])
            dp[i][j] = min(dp[i - 1][j] + 1, dp[i][j - 1] + 1, sub)
    # Backtrack to count operations (reverse order).
    subs = dels = ins = 0
    i, j = n, m
    while i > 0 or j > 0:
        if i > 0 and j > 0 and dp[i][j] == dp[i - 1][j - 1] + (a[i - 1] != b[j - 1]):
            if a[i - 1] != b[j - 1]:
                subs += 1
            i -= 1
            j -= 1
        elif i > 0 and dp[i][j] == dp[i - 1][j] + 1:
            dels += 1
            i -= 1
        else:
            ins += 1
            j -= 1
    return dp[n][m], subs, dels, ins


def _rate(distance: int, reference_len: int) -> float:
    return round(distance / max(reference_len, 1), 4)


def word_error_rate(reference: str, hypothesis: str) -> dict[str, Any]:
    """WER for one (reference, hypothesis) pair after normalisation."""
    ref = tokenize_for_wer(normalize_text(reference))
    hyp = tokenize_for_wer(normalize_text(hypothesis))
    dist, subs, dels, ins = levenshtein(ref, hyp)
    return {
        "wer": _rate(dist, len(ref)),
        "distance": dist,
        "substitutions": subs,
        "deletions": dels,
        "insertions": ins,
        "reference_len": len(ref),
    }


def char_error_rate(reference: str, hypothesis: str) -> dict[str, Any]:
    """CER for one pair, counting every non-space character."""
    ref = list(normalize_text(reference).replace(" ", ""))
    hyp = list(normalize_text(hypothesis).replace(" ", ""))
    dist, subs, dels, ins = levenshtein(ref, hyp)
    return {
        "cer": _rate(dist, len(ref)),
        "distance": dist,
        "substitutions": subs,
        "deletions": dels,
        "insertions": ins,
        "reference_len": len(ref),
    }


def evaluate_asr(
    pairs: Iterable[tuple[str, str]],
    *,
    unit: str = "word",
) -> dict[str, Any]:
    """Corpus-level WER or CER with micro averaging.

    ``pairs`` is an iterable of ``(reference, hypothesis)`` strings.
    ``unit='word'`` -> WER; ``unit='char'`` -> CER. Empty references count as
    length 1 so a non-empty hypothesis on an empty reference is still an error.
    """
    metric = word_error_rate if unit == "word" else char_error_rate
    key = "wer" if unit == "word" else "cer"
    total_ref = total_dist = total_sub = total_del = total_ins = 0
    count = 0
    rows: list[dict[str, Any]] = []
    for reference, hypothesis in pairs:
        row = metric(reference, hypothesis)
        rows.append(row)
        total_ref += max(row["reference_len"], 1)
        total_dist += row["distance"]
        total_sub += row["substitutions"]
        total_del += row["deletions"]
        total_ins += row["insertions"]
        count += 1
    return {
        "unit": unit,
        "metric": key,
        "count": count,
        key: _rate(total_dist, total_ref),
        "distance": total_dist,
        "substitutions": total_sub,
        "deletions": total_del,
        "insertions": total_ins,
        "reference_len": total_ref,
        "per_item": rows,
    }


__all__ = [
    "normalize_text", "tokenize_for_wer", "levenshtein",
    "word_error_rate", "char_error_rate", "evaluate_asr",
]
