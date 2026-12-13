"""Translation quality A/B comparison (pure scoring, no network).

Given several candidate translations of the same source text, produce
deterministic quality signals that help pick a provider: latency, length
ratio, term retention (from a glossary), and a simple consensus score based
on token overlap with the other candidates. No reference translation is
required — the consensus is an *agreement* signal, not ground truth.
"""
from __future__ import annotations

import re
import statistics
from typing import Any, Iterable, Mapping

_TOKEN_RE = re.compile(r"[\w\u4e00-\u9fff]+", re.UNICODE)


def tokens(text: str) -> set[str]:
    return {t.lower() for t in _TOKEN_RE.findall(text or "") if t.strip()}


def score_candidate(
    name: str,
    text: str,
    latency_ms: float = 0.0,
    source: str = "",
    terms: Iterable[str] = (),
    all_candidates: Iterable[str] = (),
) -> dict[str, Any]:
    """Score one candidate against source length, required terms and peers."""
    text = str(text or "")
    cand_tokens = tokens(text)
    src_tokens = tokens(source)
    required = {t.lower() for t in terms if t}
    missing = sorted(t for t in required if t not in text.lower())

    peers = [tokens(c) for c in all_candidates if c != text]
    agreement = 0.0
    if peers:
        agreement = statistics.mean(
            len(cand_tokens & p) / len(cand_tokens | p) if (cand_tokens | p) else 0.0
            for p in peers
        )

    src_len = max(1, len(src_tokens))
    length_ratio = len(cand_tokens) / src_len if src_tokens else 0.0
    coverage = 1.0 - (len(missing) / len(required) if required else 0.0)

    return {
        "name": name,
        "text": text,
        "latency_ms": round(float(latency_ms), 1),
        "tokens": len(cand_tokens),
        "length_ratio": round(length_ratio, 3),
        "term_coverage": round(coverage, 3),
        "missing_terms": missing,
        "agreement": round(agreement, 3),
        "score": round(0.6 * agreement + 0.4 * coverage, 3),
    }


def compare_translations(
    source: str,
    candidates: Mapping[str, str],
    latencies: Mapping[str, float] | None = None,
    terms: Iterable[str] = (),
) -> dict[str, Any]:
    """Compare named translations of one source string."""
    latencies = latencies or {}
    texts = list(candidates.values())
    scored = [
        score_candidate(name, text, latencies.get(name, 0.0), source, terms, texts)
        for name, text in candidates.items()
    ]
    scored.sort(key=lambda x: (-x["score"], x["latency_ms"]))
    return {
        "source": source,
        "candidates": scored,
        "best": scored[0]["name"] if scored else None,
        "fastest": min(scored, key=lambda x: x["latency_ms"])["name"] if scored else None,
        "span_ms": round(max((x["latency_ms"] for x in scored), default=0.0)
                         - min((x["latency_ms"] for x in scored), default=0.0), 1),
    }
