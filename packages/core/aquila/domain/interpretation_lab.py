"""Interpretation lab toolkit: translation memory, round-trip quality,
domain packs, voice-print consistency, latency waterfall, incremental minutes,
offline-ASR capability, and batch audio pipeline planning.

All functions are pure and dependency-free (standard library only) so the
zero-config demo keeps working and everything is unit-testable without network
or audio hardware.  This complements (rather than duplicates) the existing
``meeting_minutes`` / ``ab_compare`` / ``session_context`` modules.
"""
from __future__ import annotations

import re
from difflib import SequenceMatcher
from typing import Any, Iterable, Mapping, Sequence

_TOKEN_RE = re.compile(r"[\w\u4e00-\u9fff]+", re.UNICODE)


def _tokens(text: str) -> set[str]:
    """Character bigrams for CJK (robust to small paraphrases) + words for latin."""
    text = (text or "").lower()
    bigrams = {text[i:i + 2] for i in range(len(text) - 1) if text[i:i + 2].strip()}
    words = {t for t in _TOKEN_RE.findall(text) if t.strip() and not any("\u4e00" <= c <= "\u9fff" for c in t)}
    return bigrams | words


def _similarity(a: str, b: str) -> float:
    ta, tb = _tokens(a), _tokens(b)
    if not ta or not tb:
        return 0.0
    union = ta | tb
    jaccard = len(ta & tb) / len(union)
    seq = SequenceMatcher(None, a or "", b or "").ratio()
    return round(0.6 * jaccard + 0.4 * seq, 4)


# ---------- 14. 跨句翻译记忆（TM 模糊复用） ----------

def tm_lookup(
    source: str,
    memory: Iterable[Mapping[str, Any]],
    threshold: float = 0.62,
    limit: int = 3,
) -> list[dict[str, Any]]:
    """Find similar past source sentences and reuse their approved translation.

    Unlike the exact glossary mask, TM uses fuzzy similarity so paraphrases of
    previously confirmed sentences can reuse the same rendering -- this keeps
    names and terms consistent across sentences.
    """
    hits: list[dict[str, Any]] = []
    for entry in memory:
        src = str(entry.get("source", "") or "")
        sim = _similarity(source, src)
        if sim >= threshold:
            hits.append({
                "source": src,
                "target": str(entry.get("target", "") or ""),
                "similarity": sim,
                "source_lang": entry.get("source_lang", ""),
                "target_lang": entry.get("target_lang", ""),
            })
    hits.sort(key=lambda h: h["similarity"], reverse=True)
    return hits[:limit]


# ---------- 15. 回译质量评分（round-trip） ----------

def roundtrip_quality(source: str, translated: str, back_translated: str) -> dict[str, Any]:
    """Score translation by how well a back-translation reconstructs the source."""
    keep = _similarity(source, back_translated)
    len_ratio = (len(back_translated or "") / len(source)) if source else 0.0
    flags: list[str] = []
    if keep < 0.45:
        flags.append("回译与原文差异大，可能误译")
    if len_ratio < 0.6 or len_ratio > 1.6:
        flags.append("回译长度异常，警惕漏译或增译")
    score = round(max(0.0, min(1.0, keep * (1.0 - abs(1.0 - len_ratio) * 0.3))) * 100, 1)
    return {
        "score": score,
        "source_retention": keep,
        "length_ratio": round(len_ratio, 3),
        "flags": flags,
        "reliable": not flags and score >= 70,
    }


# ---------- 16. 音频批量流水线规划 ----------

def batch_pipeline_plan(
    files: Sequence[str],
    steps: Sequence[str] = ("transcribe", "translate", "subtitle", "tts"),
    concurrency: int = 2,
) -> dict[str, Any]:
    """Produce an executable-style plan for a batch of audio files."""
    concurrency = max(1, min(8, int(concurrency)))
    stages = [{"index": i, "name": s} for i, s in enumerate(steps)]
    tasks = [
        {"file": f, "stages": [s["name"] for s in stages]}
        for f in files
        if str(f).strip()
    ]
    waves = [tasks[i:i + concurrency] for i in range(0, len(tasks), concurrency)]
    return {
        "steps": stages,
        "file_count": len(tasks),
        "concurrency": concurrency,
        "waves": waves,
        "note": "逐阶段批量：转写→翻译→字幕→配音；失败文件隔离，不阻塞其余任务。",
    }


# ---------- 33. 说话人音色保持 ----------

def voice_print_bindings(
    speakers: Sequence[str],
    overrides: Mapping[str, str] | None = None,
) -> list[dict[str, Any]]:
    """Assign a stable voice id per speaker so their rendered voice stays consistent."""
    overrides = overrides or {}
    out: list[dict[str, Any]] = []
    for i, spk in enumerate(speakers):
        name = str(spk or f"speaker-{i}")
        vid = str(overrides.get(name, "") or "").strip()
        if not vid:
            vid = f"voice-stable-{i % 8}"
        out.append({"speaker": name, "voice_id": vid, "pinned": name in overrides})
    return out


# ---------- 34. 领域场景包 ----------

DOMAIN_PACKS: dict[str, dict[str, Any]] = {
    "medical": {
        "label": "医疗",
        "style": "正式、准确，保留剂量与术语原值",
        "glossary": {"处方": "prescription", "剂量": "dosage", "过敏": "allergy"},
    },
    "legal": {
        "label": "法律",
        "style": "严谨、条款化，保持专名一致",
        "glossary": {"条款": "clause", "被告": "defendant", "签署": "execute"},
    },
    "business": {
        "label": "商务",
        "style": "简洁、礼貌，符合会谈语境",
        "glossary": {"报价": "quotation", "合同": "contract", "交付": "delivery"},
    },
    "travel": {
        "label": "旅行",
        "style": "口语化、短句，便于播报",
        "glossary": {"登机口": "gate", "行李": "luggage", "预订": "booking"},
    },
}


def domain_pack(name: str) -> dict[str, Any] | None:
    pack = DOMAIN_PACKS.get((name or "").lower())
    if not pack:
        return None
    return {"name": name.lower(), **pack}


def list_domain_packs() -> list[dict[str, Any]]:
    return [{"name": k, "label": v["label"]} for k, v in DOMAIN_PACKS.items()]


# ---------- 35. 实时增量纪要（同传进行中提取待办/决策） ----------

_ACTION_RE = re.compile(
    r"请|需要|必须|务必|负责|跟进|确认|下周|明天|"
    r"please|need to|must|follow[ -]?up|confirm|deadline", re.IGNORECASE
)
_DECISION_RE = re.compile(
    r"决定|确定|一致同意|最终|采用|agreed|decided|we(?:'ll| will) use", re.IGNORECASE
)


def incremental_minutes(turns: Sequence[Mapping[str, Any]]) -> dict[str, Any]:
    """Extract action items and decisions from live turns (incremental-friendly)."""
    actions: list[dict[str, Any]] = []
    decisions: list[dict[str, Any]] = []
    for i, t in enumerate(turns):
        text = str(t.get("text", "") or "")
        speaker = str(t.get("speaker", "") or f"#{i}")
        if _ACTION_RE.search(text):
            actions.append({"index": i, "speaker": speaker, "text": text})
        if _DECISION_RE.search(text):
            decisions.append({"index": i, "speaker": speaker, "text": text})
    return {
        "turn_count": len(turns),
        "actions": actions,
        "decisions": decisions,
        "summary": f"{len(actions)} 项待办，{len(decisions)} 项决策",
    }


# ---------- 36. 延迟瀑布图 ----------

def latency_waterfall(stages: Mapping[str, float]) -> dict[str, Any]:
    """Break total latency into ASR -> translate -> TTS segments."""
    items = [{"stage": k, "ms": round(float(v), 2)} for k, v in stages.items()]
    items.sort(key=lambda x: x["ms"], reverse=True)
    total = sum(x["ms"] for x in items)
    bottleneck = items[0]["stage"] if items else ""
    return {
        "stages": items,
        "total_ms": round(total, 2),
        "bottleneck": bottleneck,
        "share": [
            {"stage": x["stage"], "pct": round(x["ms"] / total * 100, 1) if total else 0.0}
            for x in items
        ],
    }


# ---------- 13. 离线 ASR 能力描述 ----------

def offline_asr_capability(installed: bool = False, model: str = "") -> dict[str, Any]:
    """Describe offline Whisper ASR capability without importing heavy deps."""
    return {
        "engine": "faster-whisper",
        "installed": bool(installed),
        "model": model or "base",
        "supported_tasks": ["transcribe", "translate"],
        "hotword_support": "via initial_prompt",
        "note": "未安装时保持 Web Speech API 回退；离线模式需首次下载模型。",
        "ready": bool(installed),
    }
