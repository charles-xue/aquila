"""
Real-time Translation Demo Backend (interfaces layer)
FastAPI server with cloud and offline translation support
"""
import asyncio
import json

from fastapi import FastAPI, WebSocket, WebSocketDisconnect, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import HTMLResponse, Response
from pydantic import BaseModel

from aquila.infrastructure.translators import CloudTranslator, OfflineTranslator
from aquila.infrastructure.tts import tts_manager
from aquila_api.config import WEB_DIR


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

# Initialize translators
cloud_translator = CloudTranslator(provider="mymemory")
offline_translator = OfflineTranslator()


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
    if request.mode == "offline":
        result = await offline_translator.translate(request.text, request.source_lang, request.target_lang)
    else:
        result = await cloud_translator.translate(request.text, request.source_lang, request.target_lang)
    
    return {"translated": result}


def _select_translator(mode: str):
    """Pick the translator instance for a mode."""
    return offline_translator if mode == "offline" else cloud_translator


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
                translated = await translator.translate(
                    text_chunk, cfg["source_lang"], cfg["target_lang"]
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