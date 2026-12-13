"""跨项目本地化译制流水线（Aquila 端）。

接收 Lyra 导出的 localization bundle（见 Lyra domain/localization.go），把每条
字幕按目标语言翻译并回填，输出每种语言的 SRT 与本地化结果。设计要点：

- 零配置可跑通：默认用一个确定性占位翻译函数，明确标注 needs_review，
  不伪装成真实译文；真实场景由调用方注入 ``translate_fn``（接云端翻译）。
- 术语优先：glossaryHint（源词→期望译法）先用掩码占位保护，翻译后还原，
  避免术语被改写；这与 Aquila 术语表的掩码思路一致。
- 纯标准库、无副作用、可单测；SRT 毫秒时间轴直接来自 bundle 的 startMs/endMs。
"""
from __future__ import annotations

from typing import Any, Callable, Mapping, Sequence

TranslateFn = Callable[[str, str, str], str]  # (text, source_lang, target_lang) -> translated


def _srt_ts(ms: int) -> str:
    ms = max(0, int(ms))
    h, rem = divmod(ms, 3_600_000)
    m, rem = divmod(rem, 60_000)
    s, milli = divmod(rem, 1000)
    return f"{h:02d}:{m:02d}:{s:02d},{milli:03d}"


def _vtt_ts(ms: int) -> str:
    """WebVTT timestamp (dot separator), from milliseconds."""
    ms = max(0, int(ms))
    h, rem = divmod(ms, 3_600_000)
    m, rem = divmod(rem, 60_000)
    s, milli = divmod(rem, 1000)
    return f"{h:02d}:{m:02d}:{s:02d}.{milli:03d}"


def _placeholder_translate(text: str, source_lang: str, target_lang: str) -> str:
    """确定性占位译文：零 API Key 时也能跑通全链路，但明确不可直接发布。"""
    return f"[{target_lang}] {text}"


def _apply_glossary_mask(text: str, glossary: Mapping[str, str]) -> tuple[str, dict[str, str]]:
    """把命中的术语替换为占位符，返回 (掩码文本, 占位符→期望译文)。"""
    placeholders: dict[str, str] = {}
    masked = text
    # 长词优先，避免短词先替换导致长词被拆
    for i, term in enumerate(sorted(glossary, key=len, reverse=True)):
        expected = str(glossary.get(term, "") or "")
        if not term or expected == "" or term not in masked:
            continue
        token = f"\u0000GLOSS{i}\u0000"
        masked = masked.replace(term, token)
        placeholders[token] = expected
    return masked, placeholders


def _restore_glossary(text: str, placeholders: Mapping[str, str]) -> str:
    for token, expected in placeholders.items():
        text = text.replace(token, expected)
    return text


def validate_bundle(bundle: Mapping[str, Any]) -> None:
    """校验收到的 bundle 结构，与 Lyra 端 ValidateLocBundle 同规则。"""
    if str(bundle.get("schemaVersion", "")) != "1.0":
        raise ValueError("不支持的契约版本")
    targets = bundle.get("targetLangs")
    if not isinstance(targets, list) or not targets:
        raise ValueError("目标语言为空")
    cues = bundle.get("cues")
    if not isinstance(cues, list) or not cues:
        raise ValueError("字幕条目为空")
    seen: set[str] = set()
    for cue in cues:
        cid = str(cue.get("id", "") or "")
        if not cid or cid in seen:
            raise ValueError(f"字幕 ID 缺失或重复: {cid}")
        seen.add(cid)
        if not str(cue.get("text", "") or "").strip():
            raise ValueError(f"字幕 {cid} 文本为空")
        start, end = int(cue.get("startMs", 0)), int(cue.get("endMs", 0))
        if end <= start:
            raise ValueError(f"字幕 {cid} 时间轴非法")


def localize_bundle(
    bundle: Mapping[str, Any],
    translate_fn: TranslateFn | None = None,
    extra_glossary: Mapping[str, str] | None = None,
) -> dict[str, Any]:
    """把 bundle 译成每种目标语言，返回 {results, stats}。

    results[lang] = {"srt": ..., "cues": [{id,text,startMs,endMs,needsReview}, ...]}
    """
    validate_bundle(bundle)
    translate = translate_fn or _placeholder_translate
    source_lang = str(bundle.get("sourceLang", "") or "zh")
    glossary: dict[str, str] = dict(bundle.get("glossaryHint") or {})
    if extra_glossary:
        glossary.update(extra_glossary)
    cues: Sequence[Mapping[str, Any]] = bundle["cues"]

    results: dict[str, Any] = {}
    total = 0
    glossary_hits = 0
    for lang in bundle["targetLangs"]:
        lang = str(lang)
        rendered: list[dict[str, Any]] = []
        srt_parts: list[str] = []
        vtt_parts: list[str] = ["WEBVTT", ""]
        for idx, cue in enumerate(cues, start=1):
            source = str(cue["text"])
            masked, placeholders = _apply_glossary_mask(source, glossary)
            glossary_hits += len(placeholders)
            try:
                translated = translate(masked, source_lang, lang)
            except Exception as exc:  # 单条失败不拖垮整批，明确标记待复核
                translated = source
                needs_review = True
                error = str(exc)
            else:
                needs_review = translate is _placeholder_translate
                error = ""
            translated = _restore_glossary(translated, placeholders)
            if not translated.strip():
                translated = source
                needs_review = True
            start_ms, end_ms = int(cue["startMs"]), int(cue["endMs"])
            rendered.append({
                "id": str(cue["id"]),
                "text": translated,
                "startMs": start_ms,
                "endMs": end_ms,
                "needsReview": bool(needs_review),
                **({"error": error} if error else {}),
            })
            srt_parts.append(
                f"{idx}\n{_srt_ts(start_ms)} --> {_srt_ts(end_ms)}\n{translated}\n"
            )
            vtt_parts.append(f"{_vtt_ts(start_ms)} --> {_vtt_ts(end_ms)}")
            if rendered[-1]["needsReview"]:
                # 占位/待复核译文在 VTT 里标注，避免被误当作可发布成品
                vtt_parts.append(f"<c.needsreview>{translated}</c>")
            else:
                vtt_parts.append(translated)
            vtt_parts.append("")
            total += 1
        results[lang] = {
            "srt": "\n".join(srt_parts),
            "vtt": "\n".join(vtt_parts).rstrip() + "\n",
            "cues": rendered,
        }

    return {
        "results": results,
        "stats": {
            "targets": len(results),
            "cuesTranslated": total,
            "glossaryHits": glossary_hits,
            "placeholderMode": translate is _placeholder_translate,
            "notice": "占位译文需人工复核或注入真实翻译函数后再发布。"
                      if translate is _placeholder_translate else "已使用注入的翻译函数，仍建议抽检术语与专名。",
        },
    }
