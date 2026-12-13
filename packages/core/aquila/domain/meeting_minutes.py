"""Deterministic bilingual meeting minutes from persisted interpretation turns.

The extractor is deliberately provider-free: it gives every deployment a useful
zero-config baseline and keeps the original bilingual evidence beside each item.
It is a drafting aid, not a replacement for human review of business decisions.
"""
from __future__ import annotations

from collections import Counter
from datetime import datetime, timezone
import re
from typing import Any

_ACTION_RE = re.compile(
    r"请|需要|必须|务必|负责|跟进|确认|提供|提交|安排|下周|明天|月底|"
    r"\bplease\b|\bneed(?:s)? to\b|\bmust\b|\bshould\b|\bwill\b|"
    r"follow[ -]?up|confirm|send|prepare|next week|deadline",
    re.IGNORECASE,
)
_DECISION_RE = re.compile(
    r"决定|确定|一致同意|最终|采用|不再|决议|"
    r"\bagreed?\b|\bdecided\b|\bdecision\b|finali[sz]e|confirmed|we(?:'ll| will) use",
    re.IGNORECASE,
)
_OPEN_RE = re.compile(
    r"[?？]|待确认|待讨论|风险|问题|未确定|阻塞|\brisk\b|\bpending\b|\bquestion\b|\bblocker\b",
    re.IGNORECASE,
)
_DUE_RE = re.compile(
    r"下周[一二三四五六日天]|周[一二三四五六日天]|明天|今天|月底|"
    r"\d{1,2}月\d{1,2}日(?:前|之前)?|next week|by (?:monday|tuesday|wednesday|thursday|friday|saturday|sunday)",
    re.IGNORECASE,
)
_OWNER_RE = re.compile(r"(?:由|请)([\w\u4e00-\u9fff·-]{2,20}?)(?:在|于|负责|跟进|确认|提供|提交|完成)")
_TOPIC_RULES = (
    ("商务与预算", ("价格", "报价", "预算", "成本", "合同", "price", "budget", "cost", "contract")),
    ("交付与进度", ("交付", "上线", "进度", "排期", "发布", "delivery", "launch", "schedule", "release")),
    ("技术方案", ("技术", "接口", "模型", "架构", "api", "model", "technical", "architecture")),
    ("客户与市场", ("客户", "市场", "营销", "售后", "customer", "marketing", "sales")),
    ("合规与风险", ("合规", "隐私", "版权", "风险", "compliance", "privacy", "risk")),
)


def _text(entry: dict[str, Any]) -> str:
    return str(entry.get("original") or entry.get("text") or "").strip()


def _translation(entry: dict[str, Any], target_lang: str) -> tuple[str, str]:
    source = str(entry.get("source_lang") or "")
    choices = entry.get("interpretations") if isinstance(entry.get("interpretations"), dict) else {}
    if target_lang != source and choices.get(target_lang):
        return str(choices[target_lang]), target_lang
    for lang, translated in choices.items():
        if lang != source and translated:
            return str(translated), str(lang)
    return "", target_lang


def _item(entry: dict[str, Any], target_lang: str) -> dict[str, Any]:
    translated, translated_lang = _translation(entry, target_lang)
    return {
        "speaker": str(entry.get("speaker") or "未知发言人"),
        "text": _text(entry),
        "translation": translated,
        "source_lang": str(entry.get("source_lang") or ""),
        "target_lang": translated_lang,
        "at": entry.get("at"),
    }


def _owner(text: str, speaker: str) -> str:
    match = _OWNER_RE.search(text)
    if match:
        return match.group(1)
    english = re.search(r"\b([A-Z][a-z]+)\s+(?:will|should|must|to)\b", text)
    return english.group(1) if english else speaker


def _topics(transcript: list[dict[str, Any]]) -> list[str]:
    corpus = " ".join(_text(row).lower() for row in transcript)
    topics = [name for name, words in _TOPIC_RULES if any(word in corpus for word in words)]
    return topics or ["综合讨论"]


def build_minutes(record: dict[str, Any], target_lang: str = "zh") -> dict[str, Any]:
    transcript = [row for row in (record.get("transcript") or []) if _text(row)]
    if not transcript:
        raise ValueError("该会话没有可生成纪要的双语记录")

    items = [_item(row, target_lang) for row in transcript]
    decisions, actions, open_items = [], [], []
    important_ids = set()
    for row, item in zip(transcript, items):
        text = item["text"]
        if _DECISION_RE.search(text):
            decisions.append(item)
            important_ids.add(id(item))
        if _ACTION_RE.search(text):
            due = _DUE_RE.search(text)
            actions.append({**item, "owner": _owner(text, item["speaker"]), "due": due.group(0) if due else "待明确"})
            important_ids.add(id(item))
        if _OPEN_RE.search(text):
            open_items.append(item)

    # Decisions and action items are the most useful executive summary. Fill
    # remaining slots chronologically with substantive turns, without duplicates.
    candidates = [row for row in items if id(row) not in important_ids and len(row["text"]) >= 8]
    important = [row for row in items if id(row) in important_ids]
    summary = (important + candidates)[:5]
    # Restore meeting order using original object positions.
    order = {id(row): index for index, row in enumerate(items)}
    summary.sort(key=lambda row: order[id(row)])

    timestamps = [float(row.get("at")) for row in transcript if isinstance(row.get("at"), (int, float))]
    speakers = Counter(item["speaker"] for item in items)
    languages = sorted({item["source_lang"] for item in items if item["source_lang"]})
    return {
        "session_id": record.get("id"),
        "room_id": record.get("room_id"),
        "title": f"{record.get('room_id') or '跨语言会议'} · 双语会议纪要",
        "created_at": record.get("created_at"),
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "stats": {
            "turns": len(items), "speakers": len(speakers),
            "duration_seconds": round(max(timestamps) - min(timestamps)) if len(timestamps) >= 2 else 0,
            "languages": languages,
        },
        "topics": _topics(transcript),
        "summary": summary,
        "decisions": decisions,
        "action_items": actions,
        "open_items": open_items,
        "participants": record.get("participants") or [],
        "review_notice": "本纪要由规则从双语记录提取，请人工确认决议、负责人和截止时间。",
    }


def _line(item: dict[str, Any]) -> str:
    translated = f" / {item['translation']}" if item.get("translation") and item["translation"] != item["text"] else ""
    return f"{item['speaker']}：{item['text']}{translated}"


def minutes_to_markdown(minutes: dict[str, Any]) -> str:
    stats = minutes["stats"]
    lines = [
        f"# {minutes['title']}", "",
        f"- 会话：{minutes.get('room_id') or '-'}",
        f"- 发言轮次：{stats['turns']}；发言人：{stats['speakers']}；语言：{', '.join(stats['languages']) or '-'}",
        f"- 议题：{', '.join(minutes['topics'])}", "",
        "## 关键摘要",
    ]
    lines += [f"- {_line(item)}" for item in minutes["summary"]] or ["- 无"]
    lines += ["", "## 已确认决议"]
    lines += [f"- {_line(item)}" for item in minutes["decisions"]] or ["- 未识别到明确决议"]
    lines += ["", "## 行动项"]
    lines += [f"- [ ] **{item['owner']}**（{item['due']}）：{_line(item)}" for item in minutes["action_items"]] or ["- 未识别到明确行动项"]
    lines += ["", "## 待确认与风险"]
    lines += [f"- {_line(item)}" for item in minutes["open_items"]] or ["- 无"]
    lines += ["", "---", f"> {minutes['review_notice']}"]
    return "\n".join(lines) + "\n"
