"""
Real-time Translation Demo Backend (interfaces layer)
FastAPI server with cloud and offline translation support
"""
import asyncio
import json
import logging
import os
import time

from fastapi import FastAPI, Request, WebSocket, WebSocketDisconnect, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import HTMLResponse, JSONResponse, Response
from pydantic import BaseModel

from aquila.domain.ab_compare import compare_translations
from aquila.domain.prosody import Prosody
from aquila.domain.subtitle import build_bilingual_srt, infer_speakers, transcript_from_room
from aquila.infrastructure.translators import CloudTranslator, OfflineTranslator
from aquila.infrastructure.translators.resilient import ResilientTranslator, TranslationCache
from aquila.infrastructure.tts import tts_manager
from aquila.infrastructure.storage import SQLiteHistoryStore, SQLiteGlossaryStore
from aquila_api.config import WEB_DIR, DATA_DIR
from aquila_api.rooms import RoomManager, conference_socket
from aquila_api.device import DeviceRegistry, device_socket

logger = logging.getLogger("aquila")


# Request model
class TranslateRequest(BaseModel):
    text: str
    source_lang: str = "en"
    target_lang: str = "zh"
    mode: str = "cloud"


# TTS request model
class TTSRequest(BaseModel):
    text: str
    provider: str = "webspeech"
    voice: str = "default"
    credentials: dict = {}
    # Optional speech prosody: {"rate": 10, "volume": 0, "pitch": -20}
    # rate/volume are percent (-100..100), pitch is hertz (-400..400).
    # Clamped in the domain layer; unsupported providers simply ignore it.
    prosody: dict = {}


app = FastAPI(title="实时翻译后端")

# CORS: default to same-origin/localhost only. Set AQUILA_CORS_ORIGINS="*" to
# explicitly allow any origin (credentials are then disabled by browsers anyway).
_origins = [
    item.strip()
    for item in os.environ.get(
        "AQUILA_CORS_ORIGINS", "http://localhost:8002,http://127.0.0.1:8002"
    ).split(",")
    if item.strip()
]
_allow_all_origins = _origins == ["*"]
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"] if _allow_all_origins else _origins,
    allow_credentials=not _allow_all_origins,
    allow_methods=["*"],
    allow_headers=["*"],
)

# Optional shared-secret gate for paid/remote deployments. Local zero-config
# usage stays open when AQUILA_API_TOKEN is unset.
API_TOKEN = os.environ.get("AQUILA_API_TOKEN", "").strip()
_PROTECTED_PREFIXES = ("/translate", "/languages", "/tts")


def _token_ok(token: str) -> bool:
    import hmac

    return bool(API_TOKEN) and hmac.compare_digest(token, API_TOKEN)


@app.middleware("http")
async def api_token_gate(request: Request, call_next):
    if API_TOKEN and request.url.path.startswith(_PROTECTED_PREFIXES):
        token = (
            request.headers.get("X-Aquila-Token", "").strip()
            or request.headers.get("Authorization", "").removeprefix("Bearer ").strip()
            or request.query_params.get("token", "").strip()
        )
        if not _token_ok(token):
            return JSONResponse(status_code=401, content={"detail": "缺少或无效的 AQUILA_API_TOKEN"})
    return await call_next(request)

# Initialize translators. AQUILA_CLOUD_PROVIDER selects the real backend;
# credentials come from env vars and missing ones fall back to keyless MyMemory.
CLOUD_PROVIDER = (os.environ.get("AQUILA_CLOUD_PROVIDER") or "mymemory").strip().lower()
# Wrap providers with a cache + retry + bounded-concurrency layer so repeated
# phrases are answered instantly and transient upstream errors don't break a
# live interpreting session. Set AQUILA_CACHE_SIZE=0 to disable caching.
_CACHE_SIZE = int(os.environ.get("AQUILA_CACHE_SIZE", "512"))
_RETRIES = int(os.environ.get("AQUILA_TRANSLATE_RETRIES", "2"))
_cloud_raw = CloudTranslator(provider=CLOUD_PROVIDER)
_offline_raw = OfflineTranslator()
cloud_translator = ResilientTranslator(
    _cloud_raw,
    cache=TranslationCache(capacity=_CACHE_SIZE),
    retries=_RETRIES,
    salt=CLOUD_PROVIDER,
)
offline_translator = ResilientTranslator(
    _offline_raw, cache=TranslationCache(capacity=_CACHE_SIZE), retries=0, salt="offline"
)

# Persistence: translation history + per-language-pair glossary.
history_store = SQLiteHistoryStore(DATA_DIR / "history.sqlite3")
glossary_store = SQLiteGlossaryStore(DATA_DIR / "glossary.sqlite3")


async def _translate_with_extras(text: str, source_lang: str, target_lang: str, mode: str):
    """Apply glossary masking, translate, restore terms, and record history."""
    masked, placeholders = glossary_store.apply(text, source_lang, target_lang)
    translator = _select_translator(mode)
    raw = await translator.translate(masked, source_lang, target_lang)
    translated = glossary_store.restore(raw, placeholders)
    history_store.add(source_lang, target_lang, text, translated, mode, CLOUD_PROVIDER)
    return translated


# Bidirectional conference room manager (uses the same translation pipeline).
room_manager = RoomManager(_translate_with_extras)

# Earbud / companion-phone device channel.
device_registry = DeviceRegistry()


def _tts_instruction(text: str, voice: str) -> dict:
    """Cheap TTS hint pushed to devices; the client may synthesise locally."""
    return {"text": text, "voice": voice, "provider": "device-local"}


def _select_translator(mode: str):
    """Pick the translator instance for a mode."""
    return offline_translator if mode == "offline" else cloud_translator


@app.get("/")
async def root():
    """Serve frontend"""
    frontend_path = WEB_DIR / "index.html"
    return HTMLResponse(frontend_path.read_text(encoding="utf-8"))


@app.get("/health")
async def health():
    """Liveness/readiness probe with a snapshot of runtime capabilities.

    Useful for smoke tests and for confirming which providers/features are
    actually configured in this deployment.
    """
    return {
        "status": "ok",
        "cloud_provider": CLOUD_PROVIDER,
        "cache_size": len(cloud_translator.cache),
        "features": ["translate", "languages", "tts", "glossary", "history", "conference"],
        "tts_providers": list(tts_manager.providers.keys()),
    }


@app.get("/offline/status")
async def offline_status():
    """Offline model initialization state (idle/initializing/ready/error)."""
    return _offline_raw.status()


@app.post("/offline/init")
async def offline_init(background: bool = True):
    """Start (or await) offline model initialization without blocking the loop."""
    if background:
        started = _offline_raw.start_background_init()
        return {"started": started, **_offline_raw.status()}
    await _offline_raw.initialize()
    return _offline_raw.status()


@app.get("/cache/stats")
async def cache_stats():
    """Translation cache snapshot for both translators."""
    return {
        "cloud": {"size": len(cloud_translator.cache), "capacity": _CACHE_SIZE},
        "offline": {"size": len(offline_translator.cache), "capacity": _CACHE_SIZE},
    }


@app.post("/cache/clear")
async def cache_clear():
    """Clear both translation caches (e.g. after upstream changes)."""
    await cloud_translator.cache.clear()
    await offline_translator.cache.clear()
    return {"ok": True}


@app.on_event("shutdown")
async def on_shutdown():
    await _cloud_raw.aclose()


@app.get("/languages")
async def get_languages(mode: str = "cloud"):
    """
    Get supported languages
    
    Args:
        mode: "cloud" or "offline"
    """
    if mode == "offline":
        return await offline_translator.get_languages()
    else:
        return await cloud_translator.get_languages()


def _validate_translation_input(text: str, source_lang: str, target_lang: str, mode: str):
    """Reject inputs that would waste upstream quota or write junk history."""
    if not text or not text.strip():
        raise HTTPException(status_code=400, detail="text must not be empty")
    if len(text) > 5000:
        raise HTTPException(status_code=400, detail="text too long (max 5000 chars)")
    if mode not in ("cloud", "offline"):
        raise HTTPException(status_code=400, detail=f"invalid mode: {mode}")
    for name, value in (("source_lang", source_lang), ("target_lang", target_lang)):
        if not value or len(value) > 32:
            raise HTTPException(status_code=400, detail=f"invalid {name}")


@app.post("/translate")
async def translate_text(request: TranslateRequest):
    """
    Single translation API
    
    Args:
        text: Text to translate
        source_lang: Source language code
        target_lang: Target language code
        mode: "cloud" or "offline"
    """
    _validate_translation_input(
        request.text, request.source_lang, request.target_lang, request.mode
    )
    result = await _translate_with_extras(
        request.text, request.source_lang, request.target_lang, request.mode
    )
    return {"translated": result}


@app.websocket("/ws/conference")
async def websocket_conference(websocket: WebSocket):
    """双向同传房间：两人各戴一端，按各自目标语言实时互译。"""
    await conference_socket(websocket, room_manager)


@app.websocket("/ws/device")
async def websocket_device(websocket: WebSocket):
    """耳机 / 手机配套端通道：设备接入房间，译文与 TTS 提示回推。"""
    await device_socket(websocket, device_registry, _translate_with_extras, _tts_instruction)


@app.websocket("/ws/translate")
async def websocket_translate(websocket: WebSocket):
    """
    WebSocket streaming translation.

    Two message kinds from the client (JSON encoded):
      - config: {"type": "config", "source_lang", "target_lang", "mode"}
        Updates the per-connection settings at any time and is acknowledged
        with a "config_updated" frame. This is what makes the mode / language
        toggles take effect on the live socket instead of only the HTTP path.
      - text:   {"type": "text", "text", "request_id"}
        Translates one chunk and echoes request_id so the client can correlate
        the reply and drop a late response if the HTTP fallback already won.

    Plain (non-JSON) text is still accepted as a text chunk for compatibility.
    A legacy config object without "type" is also still recognised.
    """
    if API_TOKEN:
        token = (
            websocket.headers.get("X-Aquila-Token", "").strip()
            or websocket.query_params.get("token", "").strip()
        )
        if not _token_ok(token):
            await websocket.accept()
            await websocket.close(code=1008, reason="invalid AQUILA_API_TOKEN")
            return
    await websocket.accept()

    # Per-connection state — never share config across sockets.
    cfg = {"source_lang": "en", "target_lang": "zh", "mode": "cloud"}
    translator = _select_translator(cfg["mode"])
    ready_sent = False

    def apply_config(data: dict):
        nonlocal translator
        for key in ("source_lang", "target_lang", "mode"):
            if key in data and data[key] is not None:
                cfg[key] = data[key]
        translator = _select_translator(cfg["mode"])

    try:
        while True:
            raw = await websocket.receive_text()
            try:
                msg = json.loads(raw)
            except (json.JSONDecodeError, TypeError):
                msg = None

            if isinstance(msg, dict) and (
                msg.get("type") == "config" or "text" not in msg
            ):
                # Config update (new typed form or legacy untyped first message).
                apply_config(msg)
                if not ready_sent:
                    await websocket.send_json({"type": "ready", "mode": cfg["mode"]})
                    ready_sent = True
                else:
                    await websocket.send_json({
                        "type": "config_updated",
                        "mode": cfg["mode"],
                        "source_lang": cfg["source_lang"],
                        "target_lang": cfg["target_lang"],
                    })
                continue

            if not ready_sent:
                await websocket.send_json({"type": "ready", "mode": cfg["mode"]})
                ready_sent = True

            if isinstance(msg, dict):
                text_chunk = msg.get("text", "")
                request_id = msg.get("request_id")
            else:
                text_chunk = raw
                request_id = None

            if not text_chunk or not text_chunk.strip():
                continue

            try:
                translated = await _translate_with_extras(
                    text_chunk, cfg["source_lang"], cfg["target_lang"], cfg["mode"]
                )
                await websocket.send_json({
                    "type": "translation",
                    "original": text_chunk,
                    "translated": translated,
                    "request_id": request_id,
                })
            except Exception as e:
                await websocket.send_json({
                    "type": "error",
                    "message": str(e),
                    "request_id": request_id,
                })

    except WebSocketDisconnect:
        pass  # normal client disconnect
    except asyncio.CancelledError:
        pass
    except Exception as e:
        logger.exception("WebSocket error: %s", e)
        try:
            await websocket.close()
        except Exception:
            pass


# ============ Subtitle / A-B comparison API ============

@app.get("/conference/{room_id}/srt")
async def conference_srt(room_id: str, target_lang: str = "zh", infer: bool = False):
    """Export a room's bilingual transcript as a downloadable SRT file."""
    room = room_manager._rooms.get(room_id)
    if room is None:
        raise HTTPException(status_code=404, detail=f"room not found: {room_id}")
    record = await room_manager.save_transcript(room)
    rows = transcript_from_room(record)
    if infer:
        rows = infer_speakers(rows)
    srt = build_bilingual_srt(rows, target_lang=target_lang)
    return Response(
        content=srt,
        media_type="application/x-subrip; charset=utf-8",
        headers={"Content-Disposition": f'attachment; filename="{room_id}.srt"'},
    )


@app.get("/conference/{room_id}/transcript")
async def conference_transcript(room_id: str):
    """Return the raw bilingual transcript JSON for a room."""
    room = room_manager._rooms.get(room_id)
    if room is None:
        raise HTTPException(status_code=404, detail=f"room not found: {room_id}")
    return await room_manager.save_transcript(room)


class ABRequest(BaseModel):
    text: str
    source_lang: str = "en"
    target_lang: str = "zh"
    providers: list[str] = []
    terms: list[str] = []


@app.post("/ab/compare")
async def ab_compare(request: ABRequest):
    """Compare the same sentence across cloud providers (quality + latency)."""
    from aquila.infrastructure.translators.cloud_providers import PROVIDERS

    wanted = request.providers or list(PROVIDERS.keys())
    texts: dict[str, str] = {}
    latencies: dict[str, float] = {}
    for name in wanted:
        provider = PROVIDERS.get(name)
        if provider is None:
            continue
        started = time.perf_counter()
        try:
            texts[name] = await provider(request.text, request.source_lang, request.target_lang)
        except Exception as exc:
            texts[name] = f"[失败] {exc}"
        latencies[name] = (time.perf_counter() - started) * 1000
    if not texts:
        raise HTTPException(status_code=400, detail="no valid providers")
    return compare_translations(request.text, texts, latencies, request.terms)


# ============ History API ============

@app.get("/history")
async def get_history(limit: int = 50, offset: int = 0):
    """查询翻译历史（最新在前）。"""
    return {"items": history_store.list(limit=limit, offset=offset)}


@app.delete("/history")
async def clear_history():
    """清空翻译历史。"""
    return {"deleted": history_store.clear()}


# ============ Glossary API ============

class GlossaryTerm(BaseModel):
    source: str
    target: str
    source_lang: str = "en"
    target_lang: str = "zh"


@app.get("/glossary")
async def get_glossary(source_lang: str | None = None, target_lang: str | None = None):
    """查询术语表，可按语言对过滤。"""
    return {"items": glossary_store.list(source_lang, target_lang)}


@app.post("/glossary")
async def add_glossary_term(term: GlossaryTerm):
    """新增术语（同一原文+译文+语言对去重）。"""
    try:
        row = glossary_store.add(
            term.source, term.target, term.source_lang, term.target_lang
        )
    except ValueError as e:
        raise HTTPException(status_code=400, detail=str(e))
    # Cached translations may contain the old rendering of this term.
    await asyncio.gather(cloud_translator.cache.clear(), offline_translator.cache.clear())
    return {"term": row}


@app.delete("/glossary/{term_id}")
async def delete_glossary_term(term_id: int):
    """删除术语。"""
    if not glossary_store.delete(term_id):
        raise HTTPException(status_code=404, detail="术语不存在")
    await asyncio.gather(cloud_translator.cache.clear(), offline_translator.cache.clear())
    return {"deleted": term_id}


@app.post("/glossary/reload")
async def reload_glossary():
    """重新加载术语掩码（外部改库后手动触发）。"""
    glossary_store._load_masks()
    await asyncio.gather(cloud_translator.cache.clear(), offline_translator.cache.clear())
    return {"ok": True, "count": len(glossary_store.list())}


# ============ TTS API Endpoints ============

@app.post("/tts")
async def synthesize_speech(request: TTSRequest):
    """
    TTS 语音合成 API

    Args:
        text: 要合成语音的文本
        provider: TTS 服务提供商 (webspeech/edge/volcengine/aliyun/baidu/azure)
        voice: 音色 ID
        credentials: 服务商凭证

    provider 由请求显式指定，不修改全局状态，避免并发请求互相污染。
    失败时返回 4xx/5xx，而不是 200 + JSON，防止前端把错误体当音频播放。
    """
    # webspeech 由浏览器负责，服务端没有可返回的音频。
    if request.provider == "webspeech":
        raise HTTPException(status_code=400, detail="webspeech is handled client-side")
    if request.provider not in tts_manager.providers:
        raise HTTPException(status_code=400, detail=f"unknown TTS provider: {request.provider}")

    try:
        audio_data = await tts_manager.synthesize(
            request.text,
            request.voice,
            request.credentials,
            provider_name=request.provider,
            prosody=Prosody.from_request(request.prosody),
        )
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"TTS synthesis failed: {e}")

    if not audio_data:
        raise HTTPException(
            status_code=502,
            detail="TTS synthesis failed: invalid credentials or provider unavailable",
        )

    return Response(
        content=audio_data,
        media_type=tts_manager.content_type_for(request.provider),
    )


@app.get("/tts/voices")
async def get_voices(provider: str = "webspeech"):
    """获取指定 provider 的可用音色列表（不修改全局 provider）。"""
    try:
        voices = await tts_manager.get_voices(provider_name=provider)
        return {"provider": provider, "voices": voices}
    except Exception as e:
        raise HTTPException(status_code=500, detail=str(e))


@app.get("/tts/providers")
async def get_providers():
    """
    获取所有可用的 TTS 服务提供商
    """
    providers = [
        {"id": "webspeech", "name": "浏览器自带", "description": "无需 API Key，直接使用"},
        {"id": "edge", "name": "Edge 神经语音", "description": "微软 Edge 神经网络语音，免费无需 Key，高拟人（推荐）", "free": True},
        {"id": "volcengine", "name": "火山引擎（豆包）", "description": "字节跳动云服务，新应用有免费额度"},
        {"id": "aliyun", "name": "阿里云百炼 CosyVoice", "description": "阿里云 DashScope，每模型 1 万字符免费额度"},
        {"id": "baidu", "name": "百度 TTS", "description": "百度语音合成"},
        {"id": "azure", "name": "Azure TTS", "description": "微软 Azure 语音，每月 50 万字符免费额度"},
    ]
    return {"providers": providers}


@app.get("/tts/voices/all")
async def get_all_voices():
    """
    获取所有 TTS 服务商的音色
    """
    all_voices = await tts_manager.get_all_voices()
    return all_voices


if __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host="0.0.0.0", port=8002)