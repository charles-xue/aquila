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
from fastapi.responses import HTMLResponse, JSONResponse, Response, StreamingResponse
from pydantic import BaseModel

from aquila.domain.ab_compare import compare_translations
from aquila.domain.prosody import Prosody
from aquila.domain.session_context import SessionContext
from aquila.domain.subtitle import build_bilingual_srt, build_bilingual_vtt, infer_speakers, transcript_from_room
from aquila.infrastructure.translators import CloudTranslator, OfflineTranslator
from aquila.infrastructure.translators.resilient import ResilientTranslator, TranslationCache
from aquila.infrastructure.tts import tts_manager
from aquila.infrastructure.metrics import MetricsCollector
from aquila.infrastructure.summarizer import LLMSummarizer
from aquila.infrastructure.dialogue import SmallLLMDialogue
from aquila.infrastructure.storage import (
    SQLiteHistoryStore, SQLiteGlossaryStore, SQLiteSessionStore,
)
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
    # Request-scoped terminology: brands/names kept verbatim, or "src=>dst".
    # Never persisted; clamped in the domain layer. See SessionContext.
    context: object = None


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

# 流式断句 / 稳态切分端点：自包含 APIRouter，一行挂载。
from aquila_api.stream_router import router as stream_router
from aquila_api.wake_router import router as wake_router
from aquila_api.device_intent_router import router as device_intent_router
from aquila_api.wait_k_router import router as wait_k_router
from aquila_api.meeting_router import router as meeting_router
from aquila_api.voice import router as voice_router
from aquila_api.lab_router import router as lab_router
from aquila_api.quality_router import router as quality_router
from aquila_api.ops_router import router as ops_router
from aquila_api.localization_router import router as localization_router
app.include_router(stream_router)
app.include_router(wake_router)
app.include_router(device_intent_router)
app.include_router(wait_k_router)
app.include_router(meeting_router)
app.include_router(voice_router)
app.include_router(lab_router)
app.include_router(quality_router)
app.include_router(ops_router)
app.include_router(localization_router)

# Optional server-side ASR (faster-whisper, lazily loaded; "none" by default).
from aquila.infrastructure.asr import ASRManager
app.state.asr_manager = ASRManager(
    os.environ.get("AQUILA_ASR_ENGINE", "none"),
    model_size=os.environ.get("AQUILA_ASR_MODEL", "base"),
)

# Bounded in-memory store of finished /ws/voice trace reports. The voice socket
# records real per-turn events and hands the finished report here on disconnect;
# operators query it via /voice-trace/sessions.
from aquila.infrastructure.trace_store import TraceStore
voice_trace_store = TraceStore(capacity=int(os.environ.get("AQUILA_TRACE_STORE_SIZE", "50")))
app.state.trace_sink = voice_trace_store.save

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
# One collector shared by both translators; /metrics reads a single snapshot.
metrics = MetricsCollector()
cloud_translator = ResilientTranslator(
    _cloud_raw,
    cache=TranslationCache(capacity=_CACHE_SIZE),
    retries=_RETRIES,
    salt=CLOUD_PROVIDER,
    metrics=metrics,
    metrics_label=CLOUD_PROVIDER,
)
offline_translator = ResilientTranslator(
    _offline_raw, cache=TranslationCache(capacity=_CACHE_SIZE), retries=0, salt="offline",
    metrics=metrics, metrics_label="offline",
)

# Persistence: translation history + per-language-pair glossary + sessions.
history_store = SQLiteHistoryStore(DATA_DIR / "history.sqlite3")
glossary_store = SQLiteGlossaryStore(DATA_DIR / "glossary.sqlite3")
session_store = SQLiteSessionStore(DATA_DIR / "sessions.sqlite3")
summarizer = LLMSummarizer()


async def _translate_with_extras(
    text: str, source_lang: str, target_lang: str, mode: str,
    context: object = None,
):
    """Apply glossary + session context masking, translate, restore, record history."""
    # Persistent glossary first, then request-scoped context on top.
    masked, placeholders = glossary_store.apply(text, source_lang, target_lang)
    session_ctx = SessionContext.parse(context)
    ctx_masked, ctx_used = session_ctx.apply(masked)
    masked = ctx_masked

    translator = _select_translator(mode)
    raw = await translator.translate(masked, source_lang, target_lang)
    # Restore in reverse order: context tokens use a distinct prefix so the
    # two passes cannot collide, but restoring context before glossary keeps
    # the composition correct if a term overlaps.
    translated = SessionContext.restore(raw, ctx_used)
    translated = glossary_store.restore(translated, placeholders)
    history_store.add(source_lang, target_lang, text, translated, mode, CLOUD_PROVIDER)
    return translated


# Bidirectional conference room manager (uses the same translation pipeline).
# On last-leave it hands the transcript to the session store for persistence.
room_manager = RoomManager(
    _translate_with_extras,
    save_session=lambda rid, transcript, roster: session_store.save(rid, transcript, roster),
)

# Earbud / companion-phone device channel.
device_registry = DeviceRegistry()


def _tts_instruction(text: str, voice: str) -> dict:
    """Cheap TTS hint pushed to devices; the client may synthesise locally."""
    return {"text": text, "voice": voice, "provider": "device-local"}


# Voice router dependencies are request-scoped through app.state so its module
# stays independently testable and does not import this interfaces-layer app.
app.state.voice_translate = _translate_with_extras
app.state.voice_tts = _tts_instruction
app.state.voice_token_validator = _token_ok if API_TOKEN else None


def _voice_dialogue(text, memory, language="zh", persona=""):
    """Chat-mode responder for /ws/voice, sharing the summarizer's LLM config."""
    return dialogue_engine.respond(text, memory, language, persona)


dialogue_engine = SmallLLMDialogue()
app.state.voice_dialogue = _voice_dialogue


def _select_translator(mode: str):
    """Pick the translator instance for a mode."""
    return offline_translator if mode == "offline" else cloud_translator


@app.get("/")
async def root():
    """Serve frontend"""
    frontend_path = WEB_DIR / "index.html"
    return HTMLResponse(frontend_path.read_text(encoding="utf-8"))


@app.get("/voice-lab")
async def voice_lab():
    """Standalone PCM16/VAD/interruption reference client for voice devices."""
    return HTMLResponse((WEB_DIR / "voice-lab.html").read_text(encoding="utf-8"))


# Standalone lab pages linked from index.html tabs. Whitelist only known files
# so this never becomes an arbitrary-file-read endpoint.
_LAB_PAGES = {
    "stream-lab", "wake-lab", "device-intent-lab", "lab", "meetings", "voice-lab",
}


@app.get("/{page}.html")
async def lab_page_html(page: str):
    if page not in _LAB_PAGES:
        raise HTTPException(status_code=404, detail="unknown lab page")
    return HTMLResponse((WEB_DIR / f"{page}.html").read_text(encoding="utf-8"))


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
    tts_cache = tts_manager.cache.stats() if tts_manager.cache is not None else None
    return {
        "cloud": {"size": len(cloud_translator.cache), "capacity": _CACHE_SIZE},
        "offline": {"size": len(offline_translator.cache), "capacity": _CACHE_SIZE},
        "tts": tts_cache,
    }


@app.post("/cache/clear")
async def cache_clear():
    """Clear both translation caches (e.g. after upstream changes)."""
    await cloud_translator.cache.clear()
    await offline_translator.cache.clear()
    if tts_manager.cache is not None:
        await tts_manager.cache.clear()
    return {"ok": True}


@app.on_event("startup")
async def on_startup():
    # Preload configured server-side ASR and local neural TTS in the background
    # so the first voice turn does not pay cold-start model loading latency.
    if app.state.asr_manager.capability().get("available"):
        asyncio.create_task(app.state.asr_manager.preload())
    local_tts = tts_manager.providers.get("local")
    if local_tts is not None and local_tts.available():
        asyncio.create_task(local_tts.preload())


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
        request.text, request.source_lang, request.target_lang, request.mode,
        context=request.context,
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
    cfg = {"source_lang": "en", "target_lang": "zh", "mode": "cloud", "context": None}
    translator = _select_translator(cfg["mode"])
    ready_sent = False

    def apply_config(data: dict):
        nonlocal translator
        for key in ("source_lang", "target_lang", "mode", "context"):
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
                    text_chunk, cfg["source_lang"], cfg["target_lang"], cfg["mode"],
                    context=cfg.get("context"),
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


@app.get("/conference/{room_id}/vtt")
async def conference_vtt(room_id: str, target_lang: str = "zh", infer: bool = False):
    """Export a room's bilingual transcript as a WebVTT file for web players."""
    room = room_manager._rooms.get(room_id)
    if room is None:
        raise HTTPException(status_code=404, detail=f"room not found: {room_id}")
    record = await room_manager.save_transcript(room)
    rows = transcript_from_room(record)
    if infer:
        rows = infer_speakers(rows)
    vtt = build_bilingual_vtt(rows, target_lang=target_lang)
    return Response(
        content=vtt,
        media_type="text/vtt; charset=utf-8",
        headers={"Content-Disposition": f'attachment; filename="{room_id}.vtt"'},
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
async def get_history(
    limit: int = 50,
    offset: int = 0,
    keyword: str = "",
    source_lang: str = "",
    target_lang: str = "",
    mode: str = "",
):
    """查询翻译历史（最新在前），支持关键词 / 语言对 / 模式筛选。"""
    return {
        "items": history_store.list(
            limit=limit, offset=offset, keyword=keyword,
            source_lang=source_lang, target_lang=target_lang, mode=mode,
        ),
        "total": history_store.count(
            keyword=keyword, source_lang=source_lang,
            target_lang=target_lang, mode=mode,
        ),
    }


class CorrectionRequest(BaseModel):
    translated: str


@app.post("/history/{entry_id}/correct")
async def correct_history(entry_id: int, request: CorrectionRequest):
    """把一条错译修正为正确译文，并回写术语表、清缓存，形成纠错闭环。

    以该条历史的 原文 为 source、修正译文 为 target，按原语言对写进术语表；
    下次同样内容走 glossary 掩码时就会直接用修正译文，避免重复犯错。
    """
    corrected = (request.translated or "").strip()
    if not corrected or len(corrected) > 5000:
        raise HTTPException(status_code=400, detail="invalid translated text")
    entry = history_store.get(entry_id)
    if entry is None:
        raise HTTPException(status_code=404, detail="history entry not found")
    term = glossary_store.add(
        entry["original"], corrected,
        entry["source_lang"], entry["target_lang"],
    )
    history_store.update_translated(entry_id, corrected)
    await asyncio.gather(cloud_translator.cache.clear(), offline_translator.cache.clear())
    return {"ok": True, "term": term, "entry_id": entry_id}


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


# ============ Glossary CSV import / export ============

@app.get("/glossary/export")
async def export_glossary_csv(source_lang: str | None = None, target_lang: str | None = None):
    """Export glossary terms as UTF-8 CSV (BOM included for Excel)."""
    import csv
    import io

    items = glossary_store.list(source_lang, target_lang)
    buf = io.StringIO()
    writer = csv.writer(buf)
    writer.writerow(["source", "target", "source_lang", "target_lang"])
    for t in items:
        writer.writerow([t["source"], t["target"], t["source_lang"], t["target_lang"]])
    content = "\ufeff" + buf.getvalue()
    return Response(
        content=content,
        media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": 'attachment; filename="aquila-glossary.csv"'},
    )


class GlossaryImportRequest(BaseModel):
    csv: str
    source_lang: str = "en"
    target_lang: str = "zh"
    replace: bool = False


@app.post("/glossary/import")
async def import_glossary_csv(request: GlossaryImportRequest):
    """Import glossary terms from CSV `source,target[,source_lang,target_lang]`.

    The first row is treated as a header when it starts with `source`. Rows
    without a language pair fall back to the request defaults. Returns a
    per-row error list instead of failing the whole batch, and clears caches
    once afterwards so restored terms take effect immediately.
    """
    import csv
    import io

    rows = list(csv.reader(io.StringIO(request.csv)))
    if not rows:
        raise HTTPException(status_code=400, detail="CSV is empty")
    if rows[0] and rows[0][0].strip().lower() == "source":
        rows = rows[1:]
    added = 0
    skipped = 0
    errors: list[dict] = []
    for line_no, row in enumerate(rows, start=2):
        if not row or all(not c.strip() for c in row):
            continue
        if len(row) < 2 or not row[0].strip() or not row[1].strip():
            skipped += 1
            errors.append({"line": line_no, "reason": "缺少 source 或 target"})
            continue
        s_lang = row[2].strip() if len(row) > 2 and row[2].strip() else request.source_lang
        t_lang = row[3].strip() if len(row) > 3 and row[3].strip() else request.target_lang
        try:
            glossary_store.add(row[0].strip(), row[1].strip(), s_lang, t_lang)
            added += 1
        except ValueError as exc:
            skipped += 1
            errors.append({"line": line_no, "reason": str(exc)})
    if request.replace:
        # Replace semantics: drop terms for the affected language pairs that
        # were not present in the uploaded file.
        wanted = {
            (row[0].strip(), row[1].strip(),
             row[2].strip() if len(row) > 2 and row[2].strip() else request.source_lang,
             row[3].strip() if len(row) > 3 and row[3].strip() else request.target_lang)
            for row in rows if len(row) >= 2 and row[0].strip() and row[1].strip()
        }
        for term in list(glossary_store.list(request.source_lang, request.target_lang)):
            key = (term["source"], term["target"], term["source_lang"], term["target_lang"])
            if key not in wanted:
                glossary_store.delete(term["id"])
    glossary_store._load_masks()
    await asyncio.gather(cloud_translator.cache.clear(), offline_translator.cache.clear())
    return {
        "added": added, "skipped": skipped, "errors": errors[:50],
        "total": len(glossary_store.list()),
    }


# ============ Persisted conference sessions ============

@app.get("/sessions")
async def list_sessions(limit: int = 50, offset: int = 0):
    """List persisted conference sessions (newest first)."""
    return {"items": session_store.list(limit=limit, offset=offset)}


@app.get("/sessions/{session_id}")
async def get_session(session_id: int):
    """Return a full persisted session incl. bilingual transcript."""
    record = session_store.get(session_id)
    if record is None:
        raise HTTPException(status_code=404, detail="session not found")
    return record


@app.delete("/sessions/{session_id}")
async def delete_session(session_id: int):
    if not session_store.delete(session_id):
        raise HTTPException(status_code=404, detail="session not found")
    return {"deleted": session_id}


@app.get("/sessions/{session_id}/srt")
async def session_srt(session_id: int, target_lang: str = "zh", infer: bool = False):
    """Export a persisted session's transcript as bilingual SRT."""
    record = session_store.get(session_id)
    if record is None:
        raise HTTPException(status_code=404, detail="session not found")
    rows = transcript_from_room(record)
    if infer:
        rows = infer_speakers(rows)
    srt = build_bilingual_srt(rows, target_lang=target_lang)
    return Response(
        content=srt,
        media_type="application/x-subrip; charset=utf-8",
        headers={"Content-Disposition": f'attachment; filename="session-{session_id}.srt"'},
    )


@app.get("/sessions/{session_id}/vtt")
async def session_vtt(session_id: int, target_lang: str = "zh", infer: bool = False):
    """Export a persisted session's transcript as WebVTT."""
    record = session_store.get(session_id)
    if record is None:
        raise HTTPException(status_code=404, detail="session not found")
    rows = transcript_from_room(record)
    if infer:
        rows = infer_speakers(rows)
    vtt = build_bilingual_vtt(rows, target_lang=target_lang)
    return Response(
        content=vtt,
        media_type="text/vtt; charset=utf-8",
        headers={"Content-Disposition": f'attachment; filename="session-{session_id}.vtt"'},
    )


@app.post("/sessions/{session_id}/summary")
async def session_summary(session_id: int, language: str = "zh"):
    """Generate a meeting summary (summary / action items / decisions).

    Uses the configured doubao-compatible LLM when available and gracefully
    falls back to a deterministic extractive summary for the zero-config demo.
    """
    record = session_store.get(session_id)
    if record is None:
        raise HTTPException(status_code=404, detail="session not found")
    result = await summarizer.summarize(record.get("transcript") or [], language)
    return {"session_id": session_id, **result}


# ============ Runtime metrics ============

@app.get("/metrics")
async def runtime_metrics():
    """Cumulative cache-hit / latency / failure snapshot since process start."""
    return {
        **metrics.snapshot(),
        "cache_capacity": _CACHE_SIZE,
        "cloud_provider": CLOUD_PROVIDER,
    }


@app.get("/metrics/prometheus")
async def metrics_prometheus():
    """Prometheus text exposition of the same counters as /metrics."""
    return Response(content=metrics.prometheus(), media_type="text/plain; version=0.0.4")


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

    tts_started = time.perf_counter()
    cache_status = "bypass"
    try:
        audio_data, cache_status = await tts_manager.synthesize_with_status(
            request.text,
            request.voice,
            request.credentials,
            provider_name=request.provider,
            prosody=Prosody.from_request(request.prosody),
        )
    except Exception as e:
        metrics.record_call(
            f"tts:{request.provider}", (time.perf_counter() - tts_started) * 1000,
            False, chars_in=len(request.text or ""), kind="tts",
        )
        raise HTTPException(status_code=500, detail=f"TTS synthesis failed: {e}")

    metrics.record_call(
        f"tts:{request.provider}", (time.perf_counter() - tts_started) * 1000,
        True, chars_in=len(request.text or ""), kind="tts",
    )

    if not audio_data:
        raise HTTPException(
            status_code=502,
            detail="TTS synthesis failed: invalid credentials or provider unavailable",
        )

    return Response(
        content=audio_data,
        media_type=tts_manager.content_type_for(request.provider),
        headers={"X-TTS-Cache": cache_status},
    )


@app.post("/tts/stream")
async def synthesize_speech_stream(request: TTSRequest):
    """Progressive streaming TTS endpoint (chunked audio/mpeg).

    Streams audio chunks as soon as the upstream provider yields them (e.g.
    Edge Neural TTS WebSocket), cutting time-to-first-audio dramatically
    compared to waiting for full-sentence synthesis. Cached hits stream
    immediately; cache misses stream live and populate the cache on completion.
    """
    if request.provider == "webspeech":
        raise HTTPException(status_code=400, detail="webspeech is handled client-side")
    if request.provider not in tts_manager.providers:
        raise HTTPException(status_code=400, detail=f"unknown TTS provider: {request.provider}")
    text = (request.text or "").strip()
    if not text:
        raise HTTPException(status_code=400, detail="text must not be empty")

    prosody = Prosody.from_request(request.prosody)

    # Non-edge providers fall back to buffered single-shot streaming.
    if request.provider != "edge":
        audio_data, cache_status = await tts_manager.synthesize_with_status(
            text, request.voice, request.credentials,
            provider_name=request.provider, prosody=prosody,
        )
        if not audio_data:
            raise HTTPException(status_code=502, detail="TTS synthesis failed")
        return Response(
            content=audio_data,
            media_type=tts_manager.content_type_for(request.provider),
            headers={"X-TTS-Cache": cache_status},
        )

    from aquila.infrastructure.tts.cache import AudioCache
    from aquila.infrastructure.tts.stream import EdgeStreamTTS

    cache_key = AudioCache.make_key("edge", request.voice, text, prosody, request.credentials)
    if tts_manager.cache is not None:
        cached = await tts_manager.cache.get(cache_key)
        if cached is not None:
            return Response(
                content=cached,
                media_type="audio/mpeg",
                headers={"X-TTS-Cache": "hit"},
            )

    streamer = EdgeStreamTTS(prosody=prosody)
    if not streamer.available():
        raise HTTPException(status_code=503, detail="edge-tts is not installed")

    async def audio_chunks():
        collected = bytearray()
        started = time.perf_counter()
        ok = False
        try:
            async for chunk in streamer.stream(text, request.voice, prosody=prosody):
                if chunk:
                    collected.extend(chunk)
                    yield chunk
            ok = len(collected) > 0
            if ok and tts_manager.cache is not None:
                await tts_manager.cache.set(cache_key, bytes(collected))
        except Exception as exc:
            logger.warning("Streaming TTS error: %s", exc)
            raise
        finally:
            metrics.record_call(
                "tts:edge-stream",
                (time.perf_counter() - started) * 1000,
                ok,
                chars_in=len(text),
                kind="tts",
            )

    return StreamingResponse(
        audio_chunks(),
        media_type="audio/mpeg",
        headers={
            "X-TTS-Cache": "miss",
            "Cache-Control": "no-cache",
        },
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
    local_tts = tts_manager.providers.get("local")
    local_ready = bool(local_tts is not None and local_tts.available())
    providers = [
        {"id": "local", "name": "本地极速神经语音（Kokoro）", "description": "本地 CPU 推理，免网零延迟，中英自然拟人（免费）", "free": True, "available": local_ready},
        {"id": "edge", "name": "Edge 神经语音", "description": "微软 Edge 神经网络语音，免费无需 Key，支持泰语等多语种", "free": True, "available": True},
        {"id": "webspeech", "name": "浏览器自带", "description": "无需 API Key，直接使用", "available": True},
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