"""
Real-time Translation Demo Backend (interfaces layer)
FastAPI server with cloud and offline translation support
"""
import asyncio
import json
import os

from fastapi import FastAPI, WebSocket, WebSocketDisconnect, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import HTMLResponse, Response
from pydantic import BaseModel

from aquila.infrastructure.translators import CloudTranslator, OfflineTranslator
from aquila.infrastructure.tts import tts_manager
from aquila.infrastructure.storage import SQLiteHistoryStore, SQLiteGlossaryStore
from aquila_api.config import WEB_DIR, DATA_DIR
from aquila_api.rooms import RoomManager, conference_socket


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


app = FastAPI(title="实时翻译后端")

# Enable CORS
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# Initialize translators. AQUILA_CLOUD_PROVIDER selects the real backend;
# credentials come from env vars and missing ones fall back to keyless MyMemory.
CLOUD_PROVIDER = (os.environ.get("AQUILA_CLOUD_PROVIDER") or "mymemory").strip().lower()
cloud_translator = CloudTranslator(provider=CLOUD_PROVIDER)
offline_translator = OfflineTranslator()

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


def _select_translator(mode: str):
    """Pick the translator instance for a mode."""
    return offline_translator if mode == "offline" else cloud_translator


@app.get("/")
async def root():
    """Serve frontend"""
    frontend_path = WEB_DIR / "index.html"
    return HTMLResponse(frontend_path.read_text(encoding="utf-8"))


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
    result = await _translate_with_extras(
        request.text, request.source_lang, request.target_lang, request.mode
    )
    return {"translated": result}


@app.websocket("/ws/conference")
async def websocket_conference(websocket: WebSocket):
    """双向同传房间：两人各戴一端，按各自目标语言实时互译。"""
    await conference_socket(websocket, room_manager)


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
        print(f"WebSocket error: {e}")
        try:
            await websocket.close()
        except Exception:
            pass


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
    return {"term": row}


@app.delete("/glossary/{term_id}")
async def delete_glossary_term(term_id: int):
    """删除术语。"""
    if not glossary_store.delete(term_id):
        raise HTTPException(status_code=404, detail="术语不存在")
    return {"deleted": term_id}


@app.post("/glossary/reload")
async def reload_glossary():
    """重新加载术语掩码（外部改库后手动触发）。"""
    glossary_store._load_masks()
    return {"ok": True, "count": len(glossary_store.list())}


# ============ TTS API Endpoints ============

@app.post("/tts")
async def synthesize_speech(request: TTSRequest):
    """
    TTS 语音合成 API

    Args:
        text: 要合成语音的文本
        provider: TTS 服务提供商 (webspeech/volcengine/aliyun/baidu/azure)
        voice: 音色 ID
        credentials: 服务商凭证

    provider 由请求显式指定，不修改全局状态，避免并发请求互相污染。
    失败时返回 4xx/5xx，而不是 200 + JSON，防止前端把错误体当音频播放。
    """
    # webspeech 由浏览器负责，服务端没有可返回的音频。
    if request.provider == "webspeech":
        raise HTTPException(status_code=400, detail="webspeech is handled client-side")

    try:
        audio_data = await tts_manager.synthesize(
            request.text,
            request.voice,
            request.credentials,
            provider_name=request.provider,
        )
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"TTS synthesis failed: {e}")

    if not audio_data:
        raise HTTPException(
            status_code=502,
            detail="TTS synthesis failed: invalid credentials or provider unavailable",
        )

    return Response(content=audio_data, media_type="audio/wav")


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
        {"id": "volcengine", "name": "火山引擎（豆包）", "description": "字节跳动云服务"},
        {"id": "aliyun", "name": "阿里云 TTS", "description": "阿里云语音合成"},
        {"id": "baidu", "name": "百度 TTS", "description": "百度语音合成"},
        {"id": "azure", "name": "Azure TTS", "description": "微软 Azure 语音"},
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