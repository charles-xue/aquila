"""Turn a persisted conference transcript into a meeting summary.

Pure, dependency-light domain logic for formatting a transcript and parsing a
structured (summary / action items / decisions) response. The actual LLM call
lives in infrastructure; this module keeps prompt building and parsing testable
without network access.

When no LLM is configured, ``extractive_summary`` guarantees a useful result
from the transcript alone so the zero-config demo still works.
"""
from __future__ import annotations

import re
from collections import Counter
from typing import Any, Iterable, Mapping

# CJK / general stop words excluded from keyword extraction.
_STOP = set((
    "的 了 和 是 在 我 你 他 她 我们 你们 他们 这 那 有 就 都 也 要 会 一个 一些 "
    "the a an and or but is are was were to of in on for with we you they it this that"
).split())


def _text(value: Any) -> str:
    return str(value or "").strip()


def transcript_to_lines(utterances: Iterable[Mapping[str, Any]], max_chars: int = 8000) -> str:
    """Render utterances as ``Speaker: text`` lines, capped for prompt safety."""
    lines: list[str] = []
    total = 0
    for u in utterances:
        who = _text(u.get("speaker")) or "发言人"
        original = _text(u.get("original"))
        translations = u.get("interpretations") or {}
        # Prefer a target-language translation when present (usually zh), so
        # an English-heavy meeting still yields a Chinese summary.
        body = original
        for lang, text in translations.items():
            if _text(text) and str(lang).startswith("zh"):
                body = _text(text)
                break
        if not body:
            continue
        line = f"{who}: {body}"
        if total + len(line) > max_chars:
            break
        lines.append(line)
        total += len(line) + 1
    return "\n".join(lines)


def build_summary_prompt(lines: str, language: str = "zh") -> str:
    """Build a strict prompt asking for three labelled sections."""
    lang_name = {"zh": "中文", "en": "English"}.get(language, language)
    return (
        f"你是一个会议纪要助手。请把下面的同传记录整理成{lang_name}纪要。\n"
        "严格按这三段输出，每段以对应标题开头，不要额外解释：\n"
        "摘要: <2-4句话概括会议内容>\n"
        "待办: <逐条列出待办事项，每条一行；没有则写 无>\n"
        "决策: <逐条列出已达成的决定，每条一行；没有则写 无>\n\n"
        "--- 会议记录 ---\n"
        f"{lines}\n"
        "--- 记录结束 ---"
    )


def parse_summary(raw: str) -> dict[str, Any]:
    """Parse the three labelled sections into a structured dict.

    Tolerates extra prose and missing sections so a slightly off-format LLM
    reply still produces a usable result.
    """
    text = _text(raw)
    labels = {"摘要": "summary", "待办": "actions", "决策": "decisions",
              "Summary": "summary", "Actions": "actions", "Decisions": "decisions"}
    found: dict[str, list[str]] = {"summary": [], "actions": [], "decisions": []}
    current: str | None = None
    for line in text.splitlines():
        stripped = line.strip()
        matched = None
        for label, key in labels.items():
            if stripped.startswith(label) and (len(stripped) == len(label) or stripped[len(label)] in ":："):
                matched = key
                break
        if matched:
            current = matched
            rest = stripped.split(":", 1)[-1].split("：", 1)[-1].strip()
            if rest:
                found[current].append(rest)
            continue
        if current and stripped:
            found[current].append(stripped.lstrip("-•* ").strip())

    def clean_items(items: list[str]) -> list[str]:
        out = []
        for it in items:
            it = it.strip()
            if not it or it in ("无", "N/A", "none", "None"):
                continue
            out.append(it)
        return out

    summary = " ".join(found["summary"]).strip()
    return {
        "summary": summary,
        "actions": clean_items(found["actions"]),
        "decisions": clean_items(found["decisions"]),
        "raw": text,
    }


def extractive_summary(
    utterances: Iterable[Mapping[str, Any]], language: str = "zh"
) -> dict[str, Any]:
    """Offline fallback: keyword stats + first/last utterances, no LLM needed."""
    items = [u for u in utterances if _text(u.get("original"))]
    lines = transcript_to_lines(items)
    speakers = Counter(_text(u.get("speaker")) or "发言人" for u in items)
    words = Counter(
        w for u in items for w in re.findall(r"[\u4e00-\u9fff]{2,}|[A-Za-z]{4,}",
                                             _text(u.get("original")).lower())
        if w not in _STOP
    )
    keywords = [w for w, _ in words.most_common(8)]
    opening = transcript_to_lines(items[:2], max_chars=300)
    head = lines.splitlines()
    lead = " / ".join(f"{s}（{n} 条）" for s, n in speakers.most_common(4))
    parts = [f"共 {len(items)} 条发言。"]
    if lead:
        parts.append(f"参与：{lead}。")
    if keywords:
        parts.append(f"高频词：{'、'.join(keywords)}。")
    if opening:
        parts.append(f"开场：{opening.replace(chr(10), ' / ')}。")
    return {
        "summary": " ".join(parts),
        "actions": [],
        "decisions": [],
        "keywords": keywords,
        "method": "extractive",
        "lines": head[:50],
    }
