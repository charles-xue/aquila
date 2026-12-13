"""翻译运营工具：质量回归基线、会话阅读导出、行动项状态机、多语逐句对照。

纯标准库实现，与并行会话的 quality_eval（BLEU golden-set）、backup（全量数据备份）、
meeting_minutes（事后纪要）差异化：本模块聚焦"基线对比 / 阅读友好导出 / 待办流转 / 多语对齐"。
"""
from __future__ import annotations

import csv
import io
import json
from datetime import datetime
from typing import Any, Iterable, Mapping, Sequence

ALLOWED_TRANSITIONS: dict[str, tuple[str, ...]] = {
    "open": ("in_progress", "cancelled"),
    "in_progress": ("done", "open", "cancelled"),
    "done": ("open",),
    "cancelled": ("open",),
}


# --------------------------------------------------------------------------- #
# 53. 质量回归基线：把一轮评测分数存为基线，后续轮次对比，标出退化项
# --------------------------------------------------------------------------- #
def set_baseline(case_scores: Mapping[str, float]) -> dict[str, Any]:
    """case_scores: {case_id: score} -> 基线快照。"""
    return {
        "scores": {k: round(float(v), 4) for k, v in case_scores.items()},
        "set_at": datetime.now().isoformat(timespec="seconds"),
        "case_count": len(case_scores),
    }


def compare_baseline(
    baseline: Mapping[str, Any], current: Mapping[str, float], tolerance: float = 0.02
) -> dict[str, Any]:
    """对比当前分数与基线，score 下降超过 tolerance 视为回归。"""
    base = baseline.get("scores", {})
    regressions = []
    improvements = []
    stable = 0
    for case_id, score in current.items():
        if case_id not in base:
            continue
        delta = float(score) - float(base[case_id])
        item = {"case_id": case_id, "baseline": base[case_id], "current": round(float(score), 4), "delta": round(delta, 4)}
        if delta < -tolerance:
            regressions.append(item)
        elif delta > tolerance:
            improvements.append(item)
        else:
            stable += 1
    return {
        "regressions": regressions,
        "improvements": improvements,
        "stable": stable,
        "healthy": len(regressions) == 0,
        "tolerance": tolerance,
    }


# --------------------------------------------------------------------------- #
# 54. 会话阅读导出：把会话轮次转成可读的逐句双语表（JSONL / CSV），非全量备份
# --------------------------------------------------------------------------- #
def export_conversation(
    turns: Sequence[Mapping[str, Any]], source_lang: str = "zh", target_lang: str = "en"
) -> dict[str, Any]:
    """turns: [{speaker, source, translation, ts?}] -> {rows, jsonl, csv}。"""
    rows = []
    for i, t in enumerate(turns):
        rows.append(
            {
                "index": i + 1,
                "speaker": t.get("speaker", ""),
                "source": t.get("source", ""),
                "translation": t.get("translation", ""),
                "source_lang": source_lang,
                "target_lang": target_lang,
                "ts": t.get("ts", ""),
            }
        )
    jsonl = "\n".join(json.dumps(r, ensure_ascii=False) for r in rows)
    buf = io.StringIO()
    writer = csv.writer(buf)
    writer.writerow(["#", "speaker", "source", "translation", "ts"])
    for r in rows:
        writer.writerow([r["index"], r["speaker"], r["source"], r["translation"], r["ts"]])
    return {"rows": rows, "jsonl": jsonl, "csv": buf.getvalue(), "count": len(rows)}


# --------------------------------------------------------------------------- #
# 55. 行动项状态机：会议待办的合法流转与看板分组
# --------------------------------------------------------------------------- #
def transition_status(current: str, action: str) -> str:
    """执行状态流转；非法流转抛 ValueError。"""
    if current not in ALLOWED_TRANSITIONS:
        raise ValueError(f"未知状态: {current}")
    if action not in ALLOWED_TRANSITIONS[current]:
        raise ValueError(f"非法流转: {current} -[{action}]-> ?")
    return action


def board_group(items: Sequence[Mapping[str, Any]]) -> dict[str, list[dict[str, Any]]]:
    """按状态分组看板，未知状态归入 open。"""
    board: dict[str, list[dict[str, Any]]] = {s: [] for s in ALLOWED_TRANSITIONS}
    for item in items:
        status = item.get("status", "open")
        if status not in board:
            status = "open"
        board[status].append(dict(item))
    return board


# --------------------------------------------------------------------------- #
# 56. 多语逐句对照：把一句原文与多语译文对齐，标出缺失语种
# --------------------------------------------------------------------------- #
def align_multilingual(
    segments: Sequence[Mapping[str, Any]], languages: Sequence[str]
) -> dict[str, Any]:
    """segments: [{source, translations:{lang:text}}] -> 对齐表 + 覆盖率。"""
    langs = list(languages)
    aligned = []
    coverage = {lang: 0 for lang in langs}
    for i, seg in enumerate(segments):
        translations = seg.get("translations", {}) or {}
        cells = []
        for lang in langs:
            text = translations.get(lang, "")
            cells.append({"lang": lang, "text": text, "present": bool(text)})
            if text:
                coverage[lang] += 1
        aligned.append({"index": i + 1, "source": seg.get("source", ""), "translations": cells})
    total = len(segments)
    rates = {lang: round(coverage[lang] / total, 4) if total else 0.0 for lang in langs}
    return {
        "languages": langs,
        "rows": aligned,
        "coverage": rates,
        "complete": all(rate >= 1.0 for rate in rates.values()) if total else False,
    }
