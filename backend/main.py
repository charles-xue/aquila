"""
Real-time Translation Demo Backend
FastAPI server with cloud and offline translation support
"""
import sys
import os

# Add current directory to path for imports
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from fastapi import FastAPI, WebSocket, WebSocketDisconnect, Body
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import HTMLResponse, Response
from pydantic import BaseModel
from typing import AsyncGenerator
import asyncio
import json

from translators import CloudTranslator, OfflineTranslator
from tts import tts_manager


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


# Get the directory of this file
BASE_DIR = os.path.dirname(os.path.abspath(__file__))
FRONTEND_DIR = os.path.join(os.path.dirname(BASE_DIR), "frontend")


@app.get("/")
async def root():
    """Serve frontend"""
    frontend_path = os.path.join(FRONTEND_DIR, "index.html")
    return HTMLResponse(open(frontend_path).read())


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


@app.websocket("/ws/translate")
async def websocket_translate(websocket: WebSocket):
    """
    WebSocket streaming translation
    
    Real-time pipeline:
    1. Client sends audio/text chunks via WebSocket
    2. Server translates each chunk in real-time
    3. Server sends back translated text
    """
    await websocket.accept()
    
    # Get parameters from client
    try:
        # First message: configuration
        config = await websocket.receive_text()
        config_data = json.loads(config)
        
        source_lang = config_data.get("source_lang", "en")
        target_lang = config_data.get("target_lang", "zh")
        mode = config_data.get("mode", "cloud")
        
        # Select translator
        translator = offline_translator if mode == "offline" else cloud_translator
        
        # Send ready signal
        await websocket.send_json({"type": "ready", "mode": mode})
        
        # Main loop: receive text chunks and translate in real-time
        while True:
            try:
                # Receive text chunk from client
                text_chunk = await websocket.receive_text()
                
                if text_chunk.strip():
                    # Translate in real-time
                    translated = await translator.translate(
                        text_chunk, source_lang, target_lang
                    )
                    
                    # Send back translated text immediately
                    await websocket.send_json({
                        "type": "translation",
                        "original": text_chunk,
                        "translated": translated,
                    })
                    
            except asyncio.CancelledError:
                break
            except Exception as e:
                await websocket.send_json({
                    "type": "error",
                    "message": str(e)
                })
                
    except WebSocketDisconnect:
        print("Client disconnected")
    except Exception as e:
        print(f"WebSocket error: {e}")
        try:
            await websocket.close()
        except:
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
    """
    try:
        # 设置 TTS provider
        if request.provider != tts_manager.current_provider:
            tts_manager.set_provider(request.provider)
        
        # 合成语音
        audio_data = await tts_manager.synthesize(
            request.text, request.voice, request.credentials
        )
        
        if audio_data:
            return Response(content=audio_data, media_type="audio/wav")
        else:
            return {"error": "TTS synthesis failed"}
            
    except Exception as e:
        return {"error": str(e)}


@app.get("/tts/voices")
async def get_voices(provider: str = "webspeech"):
    """
    获取可用音色列表
    
    Args:
        provider: TTS 服务提供商
    """
    try:
        if provider != tts_manager.current_provider:
            tts_manager.set_provider(provider)
        
        voices = await tts_manager.get_voices()
        return {"provider": provider, "voices": voices}
        
    except Exception as e:
        return {"error": str(e)}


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