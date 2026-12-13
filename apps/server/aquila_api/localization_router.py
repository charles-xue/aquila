"""跨项目本地化译制 API（Aquila 端）。

接收 Lyra 导出的 localization bundle，批量翻译并输出每种目标语言的 SRT。
默认占位译文（needs_review），零配置可跑通；production 可由 app 注入 translate_fn。
"""
from __future__ import annotations

from fastapi import APIRouter, HTTPException, Request
from fastapi.responses import Response

from aquila.domain.localization_pipeline import localize_bundle, validate_bundle

router = APIRouter()

# 由嵌入方（app.py）按需注入真实翻译函数，签名 (text, source_lang, target_lang) -> str
_translate_fn = None


def set_translate_fn(fn):
    global _translate_fn
    _translate_fn = fn


@router.post("/localization/translate")
async def localization_translate(request: Request, payload: dict):
    try:
        validate_bundle(payload)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    try:
        result = localize_bundle(payload, translate_fn=_translate_fn)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    return result


@router.post("/localization/translate.srt")
async def localization_translate_srt(payload: dict, lang: str = "en"):
    try:
        validate_bundle(payload)
        result = localize_bundle(payload, translate_fn=_translate_fn)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    if lang not in result["results"]:
        raise HTTPException(status_code=404, detail=f"未译制语言: {lang}")
    return Response(
        content=result["results"][lang]["srt"],
        media_type="text/plain; charset=utf-8",
        headers={"Content-Disposition": f'attachment; filename="localization-{lang}.srt"'},
    )


@router.post("/localization/translate.vtt")
async def localization_translate_vtt(payload: dict, lang: str = "en"):
    """导出某语言译制结果为 WebVTT（供 Web 播放器/移动端使用）。"""
    try:
        validate_bundle(payload)
        result = localize_bundle(payload, translate_fn=_translate_fn)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    if lang not in result["results"]:
        raise HTTPException(status_code=404, detail=f"未译制语言: {lang}")
    return Response(
        content=result["results"][lang]["vtt"],
        media_type="text/vtt; charset=utf-8",
        headers={"Content-Disposition": f'attachment; filename="localization-{lang}.vtt"'},
    )
