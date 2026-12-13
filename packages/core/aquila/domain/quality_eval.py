"""End-to-end translation quality regression suite (pure, dependency-free).

A *golden set* is a list of cases, each with a source sentence, one or more
reference translations, and the terms that must survive translation.  This
module scores candidate translations against them with:

  * corpus BLEU (n-gram precision with brevity penalty) -- offline, no deps
  * required-term retention (case-insensitive, CJK-safe substring)
  * per-case pass/fail against configurable thresholds, plus a suite summary

It complements ``ab_compare`` (which needs no reference) and
``interpretation_lab.roundtrip_quality`` (which needs a back-translation):
here a human reference is supplied, so the score is an absolute quality gate
suitable for CI or a pre-release check of the translation chain.
"""
from __future__ import annotations

import math
import re
from collections import Counter
from typing import Any, Iterable, Mapping, Sequence

_TOKEN_RE = re.compile(r"[\w\u4e00-\u9fff]+", re.UNICODE)


def tokenize(text: str) -> list[str]:
    """Lowercased word tokens for latin scripts; per-CJK-char tokens otherwise."""
    out: list[str] = []
    for raw in _TOKEN_RE.findall(text or ""):
        raw = raw.lower()
        if not raw.strip():
            continue
        if any("\u4e00" <= c <= "\u9fff" for c in raw):
            out.extend(raw)  # one token per Chinese character
        else:
            out.append(raw)
    return out


def _ngrams(tokens: Sequence[str], n: int) -> list[tuple[str, ...]]:
    return [tuple(tokens[i:i + n]) for i in range(len(tokens) - n + 1)]


def bleu_score(
    hypothesis: str,
    references: Sequence[str] | str,
    max_n: int = 4,
) -> dict[str, Any]:
    """Corpus-style BLEU for one sentence against one or more references.

    Uses the standard brevity penalty; applies +1 smoothing to n-gram
    counts that would otherwise be zero (common for short sentences), so a
    partially correct short translation still gets a usable signal.
    """
    refs = [references] if isinstance(references, str) else list(references)
    refs = [tokenize(r) for r in refs if tokenize(r)]
    hyp = tokenize(hypothesis)
    if not refs or not hyp:
        return {"bleu": 0.0, "precisions": [], "bp": 0.0, "length_ratio": 0.0}

    # Don't score n-gram orders longer than the shorter of hyp / shortest ref:
    # a 1-word sentence has no bigrams, so scoring up to 4-gram would drive the
    # geometric mean to ~0 even for a perfect match.
    effective_n = max(1, min(max_n, len(hyp), min(len(r) for r in refs)))
    precisions: list[float] = []
    for n in range(1, effective_n + 1):
        hyp_ng = Counter(_ngrams(hyp, n))
        if not hyp_ng:
            precisions.append(0.0)
            continue
        # max over references of clipped n-gram counts
        best = 0
        for ref in refs:
            ref_ng = Counter(_ngrams(ref, n))
            clipped = sum(min(c, ref_ng.get(g, 0)) for g, c in hyp_ng.items())
            best = max(best, clipped)
        precisions.append((best + 1) / (sum(hyp_ng.values()) + 1))  # +1 smoothing

    # Guard against log(0) when an n-gram order has no overlap at all.
    geo = math.exp(sum(math.log(max(p, 1e-9)) for p in precisions) / len(precisions))
    ref_len = min((len(r) for r in refs), key=lambda l: abs(l - len(hyp)))
    ratio = len(hyp) / ref_len if ref_len else 0.0
    bp = 1.0 if len(hyp) > ref_len else math.exp(1 - ref_len / len(hyp)) if hyp else 0.0
    return {
        "bleu": round(bp * geo, 4),
        "precisions": [round(p, 4) for p in precisions],
        "bp": round(bp, 4),
        "length_ratio": round(ratio, 4),
    }


def _term_present(term: str, text: str) -> bool:
    t = str(term or "").strip().lower()
    if not t:
        return True
    return t in (text or "").lower()


def term_retention(terms: Iterable[str], hypothesis: str) -> dict[str, Any]:
    """Fraction of required terms present verbatim in the hypothesis."""
    required = [str(t).strip() for t in terms if str(t or "").strip()]
    missing = [t for t in required if not _term_present(t, hypothesis)]
    kept = len(required) - len(missing)
    return {
        "coverage": round(kept / len(required), 4) if required else 1.0,
        "kept": kept,
        "total": len(required),
        "missing": missing,
    }


def evaluate_case(
    case: Mapping[str, Any],
    hypothesis: str,
    *,
    min_bleu: float = 0.20,
    min_term_coverage: float = 1.0,
) -> dict[str, Any]:
    """Score one case. Case keys: id, source, references|reference, terms."""
    refs = case.get("references") or ([case["reference"]] if case.get("reference") else [])
    bleu = bleu_score(hypothesis, refs)
    terms = term_retention(case.get("terms") or (), hypothesis)
    passed = (
        bleu["bleu"] >= min_bleu
        and terms["coverage"] >= min_term_coverage
    )
    return {
        "id": str(case.get("id", "")),
        "domain": case.get("domain", ""),
        "source": case.get("source", ""),
        "hypothesis": hypothesis,
        "bleu": bleu["bleu"],
        "bp": bleu["bp"],
        "term_coverage": terms["coverage"],
        "missing_terms": terms["missing"],
        "passed": passed,
    }


def evaluate_suite(
    cases: Sequence[Mapping[str, Any]],
    hypotheses: Mapping[str, str],
    *,
    min_bleu: float = 0.20,
    min_term_coverage: float = 1.0,
) -> dict[str, Any]:
    """Run the whole golden set. ``hypotheses`` maps case id -> translation.

    Missing ids are treated as empty translations (score 0, fail) so a
    provider that silently drops cases is visible rather than skipped.
    """
    rows = [
        evaluate_case(
            case,
            hypotheses.get(str(case.get("id", "")), ""),
            min_bleu=min_bleu,
            min_term_coverage=min_term_coverage,
        )
        for case in cases
    ]
    n = len(rows)
    passed = sum(1 for r in rows if r["passed"])
    return {
        "case_count": n,
        "passed": passed,
        "failed": n - passed,
        "pass_rate": round(passed / n, 4) if n else 0.0,
        "avg_bleu": round(sum(r["bleu"] for r in rows) / n, 4) if n else 0.0,
        "avg_term_coverage": round(sum(r["term_coverage"] for r in rows) / n, 4) if n else 0.0,
        "cases": rows,
    }


# A small built-in golden set so the suite is runnable with zero configuration.
# Real deployments should load a larger, domain-specific set from JSON.
BUILTIN_GOLDEN: list[dict[str, Any]] = [
    {
        "id": "biz-001", "domain": "business",
        "source": "请在下周之前确认报价。",
        "references": ["Please confirm the quotation before next week.",
                       "Kindly confirm the quote by next week."],
        "terms": ["quotation"],
    },
    {
        "id": "biz-002", "domain": "business",
        "source": "合同已经签署，我们开始交付。",
        "references": ["The contract has been signed and we are starting delivery."],
        "terms": ["contract", "delivery"],
    },
    {
        "id": "med-001", "domain": "medical",
        "source": "患者对该药物过敏，请勿使用。",
        "references": ["The patient is allergic to this drug; do not use it."],
        "terms": ["allergic"],
    },
    {
        "id": "tra-001", "domain": "travel",
        "source": "登机口改到 B12 了，行李直接托运。",
        "references": ["The gate has changed to B12; check the luggage through."],
        "terms": ["gate", "luggage"],
    },
]


def builtin_golden(domain: str = "") -> list[dict[str, Any]]:
    """Return the built-in golden set, optionally filtered by domain."""
    if not domain:
        return [dict(c) for c in BUILTIN_GOLDEN]
    return [dict(c) for c in BUILTIN_GOLDEN if c.get("domain") == domain]
