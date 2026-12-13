"""Xiaozhi-inspired voice device channel.

JSON control messages and binary audio share one WebSocket.  The first version
accepts PCM16 mono audio for server-side VAD and client-supplied STT text; it
advertises these limits explicitly instead of claiming Opus/server-ASR support.
Translation and device-local TTS reuse Aquila's existing provider pipeline.
"""
from __future__ import annotations

import asyncio
import json
import logging
import time
import uuid
from typing import Any, Awaitable, Callable

from fastapi import APIRouter, WebSocket, WebSocketDisconnect

from aquila.domain.dialogue import DialogueMemory
from aquila.domain.pcm16_vad import BufferedUtterance, Pcm16VAD
from aquila.domain.voice_session import VoiceSession, VoiceState

logger = logging.getLogger("aquila.voice")
router = APIRouter()


def _short(value: object, default: str, limit: int) -> str:
    text = str(value or default).strip()
    return (text or default)[:limit]


async def voice_socket(
    websocket: WebSocket,
    translate: Callable[..., Awaitable[str]],
    tts_resolve: Callable[[str, str], dict],
    token_validator: Callable[[str], bool] | None = None,
    respond: Callable[..., Awaitable[tuple[str, dict]]] | None = None,
    chat_enabled: bool = False,
) -> None:
    if token_validator is not None:
        token = (
            websocket.headers.get("X-Aquila-Token", "").strip()
            or websocket.headers.get("Authorization", "").removeprefix("Bearer ").strip()
            or websocket.query_params.get("token", "").strip()
        )
        if not token_validator(token):
            await websocket.accept()
            await websocket.close(code=1008, reason="invalid AQUILA_API_TOKEN")
            return

    await websocket.accept()
    send_lock = asyncio.Lock()
    session_id = ""
    session: VoiceSession | None = None
    turn: dict[str, asyncio.Task | None] = {"task": None}

    async def send_json(payload: dict[str, Any]) -> None:
        if session_id:
            payload.setdefault("session_id", session_id)
        async with send_lock:
            await websocket.send_json(payload)

    async def send_error(code: str, message: str) -> None:
        await send_json({"type": "error", "error": {"code": code, "message": message}})

    def cancel_worker() -> None:
        task = turn["task"]
        turn["task"] = None
        if task is not None and not task.done():
            task.cancel()

    try:
        first = await asyncio.wait_for(websocket.receive(), timeout=10.0)
        if first.get("type") == "websocket.disconnect":
            return
        try:
            hello = json.loads(first.get("text") or "")
        except (json.JSONDecodeError, TypeError):
            hello = None
        if not isinstance(hello, dict) or hello.get("type") != "hello":
            await send_error("invalid_hello", "First frame must be a JSON hello message")
            await websocket.close(code=1002)
            return
        if hello.get("transport", "websocket") != "websocket":
            await send_error("unsupported_transport", "Only websocket transport is supported")
            await websocket.close(code=1003)
            return

        requested = hello.get("audio_params") or {}
        audio_format = str(requested.get("format", "pcm16")).lower()
        try:
            sample_rate = int(requested.get("sample_rate", 16000))
            channels = int(requested.get("channels", 1))
            frame_duration = int(requested.get("frame_duration", 20))
        except (TypeError, ValueError):
            sample_rate, channels, frame_duration = 0, 0, 0
        if (
            audio_format != "pcm16"
            or channels != 1
            or not 8000 <= sample_rate <= 48000
            or not 10 <= frame_duration <= 1000
        ):
            await send_error(
                "unsupported_audio",
                "This build accepts PCM16 mono, 8-48 kHz; Opus requires a later codec adapter",
            )
            await websocket.close(code=1003)
            return

        session_id = uuid.uuid4().hex[:16]
        session = VoiceSession(session_id)
        vad = Pcm16VAD(sample_rate=sample_rate)
        initial = hello.get("config") or {}
        cfg = {
            "source_lang": _short(initial.get("source_lang"), "en", 32),
            "target_lang": _short(initial.get("target_lang"), "zh", 32),
            "mode": _short(initial.get("mode"), "cloud", 16),
            "voice": _short(initial.get("voice"), "default", 64),
            "context": initial.get("context"),
            "persona": _short(initial.get("persona"), "", 200),
        }
        # chat mode is only valid when the app wired a dialogue responder.
        if cfg["mode"] == "chat" and respond is None:
            cfg["mode"] = "cloud"
        if cfg["mode"] not in ("cloud", "offline", "chat"):
            cfg["mode"] = "cloud"
        # One short-term memory per voice session, shared across chat turns.
        memory = DialogueMemory()
        await send_json({
            "type": "hello",
            "transport": "websocket",
            "version": 1,
            "audio_params": {
                "format": "pcm16",
                "sample_rate": sample_rate,
                "channels": 1,
                "frame_duration": frame_duration,
            },
            "features": {
                "pcm16_vad": True,
                "client_stt": True,
                "server_asr": False,
                "opus": False,
                "barge_in": True,
                "device_local_tts": True,
                "chat": chat_enabled,
            },
            "modes": ["cloud", "offline"] + (["chat"] if chat_enabled else []),
            "state": session.state.value,
        })

        async def emit_utterance(utterance: BufferedUtterance) -> None:
            await send_json({
                "type": "vad",
                "state": "stop",
                "start": round(utterance.start, 3),
                "end": round(utterance.end, 3),
                "duration_ms": round(utterance.duration * 1000),
                "audio_bytes": utterance.audio_bytes,
                "force_cut": utterance.force_cut,
                "generation": session.generation,
            })

        async def run_turn(text: str, generation: int) -> None:
            started = time.perf_counter()
            is_chat = cfg["mode"] == "chat" and respond is not None
            try:
                route_meta: dict[str, Any] = {"route": "chat" if is_chat else "translate"}
                if is_chat:
                    answer, chat_meta = await respond(
                        text, memory, cfg["target_lang"], cfg["persona"]
                    )
                    route_meta.update(chat_meta)
                    spoken = answer
                else:
                    spoken = await translate(
                        text,
                        cfg["source_lang"],
                        cfg["target_lang"],
                        cfg["mode"],
                        context=cfg.get("context"),
                    )
                if not session.start_speaking(generation):
                    return
                latency = round((time.perf_counter() - started) * 1000, 1)
                await send_json({
                    "type": "tts", "state": "start", "generation": generation,
                    "provider": "device-local", "voice": cfg["voice"],
                })
                await send_json({
                    "type": "tts",
                    "state": "sentence_start",
                    "generation": generation,
                    "text": spoken,
                    "original": text,
                    "translated": spoken,
                    "latency_ms": latency,
                    "tts": tts_resolve(spoken, cfg["voice"]),
                    "meta": route_meta,
                })
                await send_json({
                    "type": "tts", "state": "stop", "reason": "eos",
                    "generation": generation,
                })
                session.finish(generation)
            except asyncio.CancelledError:
                raise
            except Exception as exc:
                logger.exception("Voice turn failed")
                if session.is_current(generation):
                    await send_error("translation_failed", str(exc))
                    session.finish(generation)
            finally:
                if turn["task"] is asyncio.current_task():
                    turn["task"] = None

        while True:
            incoming = await websocket.receive()
            if incoming.get("type") == "websocket.disconnect":
                break
            if incoming.get("bytes") is not None:
                if session.state is not VoiceState.LISTENING:
                    continue
                try:
                    was_speaking = vad.speaking
                    result = vad.feed(incoming["bytes"])
                    if not was_speaking and result.speaking:
                        await send_json({
                            "type": "vad", "state": "start",
                            "timestamp": round(result.timestamp, 3),
                            "generation": session.generation,
                        })
                    if result.utterance is not None:
                        await emit_utterance(result.utterance)
                except ValueError as exc:
                    await send_error("invalid_audio", str(exc))
                continue

            try:
                msg = json.loads(incoming.get("text") or "")
            except (json.JSONDecodeError, TypeError):
                await send_error("invalid_json", "Expected a JSON control frame")
                continue
            if not isinstance(msg, dict):
                await send_error("invalid_json", "Control frame must be a JSON object")
                continue
            kind = msg.get("type")

            if kind == "listen" and msg.get("state") in ("start", "detect"):
                was_active = session.state in (VoiceState.THINKING, VoiceState.SPEAKING)
                cancel_worker()
                generation = session.start_listening()
                vad.reset()
                if was_active:
                    await send_json({
                        "type": "tts", "state": "stop", "reason": "barge_in",
                        "generation": generation,
                    })
                await send_json({
                    "type": "listen", "state": "start", "generation": generation,
                    "mode": _short(msg.get("mode"), "manual", 16),
                    "wake_word": _short(msg.get("text"), "", 128) if msg.get("state") == "detect" else "",
                })
            elif kind == "listen" and msg.get("state") == "stop":
                tail = vad.close()
                if tail is not None:
                    await emit_utterance(tail)
                session.stop_listening()
                vad.reset()
                await send_json({
                    "type": "listen", "state": "stop", "generation": session.generation,
                })
            elif kind == "abort":
                cancel_worker()
                generation = session.abort()
                vad.reset()
                await send_json({
                    "type": "tts", "state": "stop",
                    "reason": _short(msg.get("reason"), "aborted", 64),
                    "generation": generation,
                })
                await send_json({"type": "abort", "state": "ok", "generation": generation})
            elif kind == "stt":
                text = str(msg.get("text") or "").strip()
                if not text:
                    await send_error("empty_stt", "stt.text must not be empty")
                    continue
                if len(text) > 5000:
                    await send_error("stt_too_long", "stt.text is limited to 5000 characters")
                    continue
                generation = session.begin_processing()
                if generation is None:
                    await send_error("busy", "Send listen/start or abort before a new STT turn")
                    continue
                await send_json({
                    "type": "stt", "text": text, "final": True, "generation": generation,
                })
                turn["task"] = asyncio.create_task(run_turn(text, generation))
            elif kind == "config":
                for key, default, limit in (
                    ("source_lang", "en", 32), ("target_lang", "zh", 32),
                    ("voice", "default", 64), ("persona", "", 200),
                ):
                    if key in msg:
                        cfg[key] = _short(msg[key], default, limit)
                if "mode" in msg:
                    mode = str(msg["mode"])
                    allowed = ("cloud", "offline") + (("chat",) if respond is not None else ())
                    if mode not in allowed:
                        await send_error(
                            "invalid_mode",
                            "mode must be one of: " + ", ".join(allowed),
                        )
                        continue
                    if mode != cfg["mode"]:
                        memory.clear()  # do not leak chat memory into translation or a new persona
                    cfg["mode"] = mode
                if "context" in msg:
                    cfg["context"] = msg["context"]
                await send_json({
                    "type": "config", "state": "ok",
                    "source_lang": cfg["source_lang"], "target_lang": cfg["target_lang"],
                    "mode": cfg["mode"], "voice": cfg["voice"], "persona": cfg["persona"],
                })
            elif kind == "ping":
                await send_json({"type": "pong", "time": time.time()})
            else:
                await send_error(
                    "unknown_message",
                    "Supported: listen, abort, stt, config, ping, chat-via-config",
                )

    except asyncio.TimeoutError:
        await send_error("hello_timeout", "hello must arrive within 10 seconds")
        await websocket.close(code=1008)
    except WebSocketDisconnect:
        pass
    except asyncio.CancelledError:
        raise
    except Exception:
        logger.exception("Voice WebSocket failed")
        try:
            await send_error("internal_error", "Voice session failed")
        except Exception:
            pass
    finally:
        cancel_worker()
        if session is not None:
            session.close()


@router.websocket("/ws/voice")
async def voice_endpoint(websocket: WebSocket) -> None:
    respond = getattr(websocket.app.state, "voice_dialogue", None)
    await voice_socket(
        websocket,
        websocket.app.state.voice_translate,
        websocket.app.state.voice_tts,
        getattr(websocket.app.state, "voice_token_validator", None),
        respond=respond,
        chat_enabled=respond is not None,
    )


__all__ = ["router", "voice_socket"]
