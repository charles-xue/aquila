"""Xiaozhi-inspired voice device channel.

JSON control messages and binary audio share one WebSocket.  PCM16 mono audio
is VAD-segmented on the server; when a server ASR engine is configured the
buffered utterance is transcribed automatically, so a device only has to stream
audio (no client-side Web Speech required).  Without a server ASR engine the
device keeps sending explicit ``stt`` frames and that capability is reported as
false during the ``hello`` handshake.  Translation / chat / device-local TTS
reuse Aquila's existing provider pipeline; Opus is still a future codec adapter.
"""
from __future__ import annotations

import asyncio
import json
import logging
import sys
import time
import uuid
from array import array
from typing import Any, Awaitable, Callable

from fastapi import APIRouter, WebSocket, WebSocketDisconnect

from aquila.domain.asr import BaseASR, Transcript
from aquila.domain.dialogue import DialogueMemory
from aquila.domain.pcm16_vad import BufferedUtterance, Pcm16VAD
from aquila.domain.voice_session import VoiceSession, VoiceState
from aquila.domain.voice_trace import (
    VoiceTrace, STAGE_ABORT, STAGE_ERROR, STAGE_MT, STAGE_STT,
    STAGE_TTS, STAGE_TTS_START, STAGE_TTS_STOP, STAGE_VAD_END, STAGE_VAD_START,
)

logger = logging.getLogger("aquila.voice")
router = APIRouter()


def _short(value: object, default: str, limit: int) -> str:
    text = str(value or default).strip()
    return (text or default)[:limit]


def _provider_name(provider: Any | None) -> str:
    """Read a provider's name whether it exposes an attr or capability()."""
    if provider is None:
        return ""
    name = getattr(provider, "name", "")
    if name:
        return str(name)
    try:
        cap = provider.capability()
        return str(cap.get("name") or "")
    except Exception:  # noqa: BLE001
        return ""


def resample_to_16k(audio: bytes, sample_rate: int) -> bytes:
    """Linear-interpolate PCM16 mono audio to 16 kHz, the rate Whisper expects.

    A no-op at 16 kHz (the common case, so the hot path stays allocation-free).
    Uses only ``array`` to keep the module dependency-free.
    """
    if sample_rate == 16000 or not audio:
        return audio
    samples = array("h")
    usable = len(audio) - (len(audio) % 2)
    if usable <= 0:
        return b""
    samples.frombytes(audio[:usable])
    if sys.byteorder != "little":
        samples.byteswap()
    source_count = len(samples)
    target_count = max(1, round(source_count * 16000 / sample_rate))
    out = array("h")
    for i in range(target_count):
        pos = i * source_count / target_count
        low = int(pos)
        high = min(low + 1, source_count - 1)
        frac = pos - low
        value = samples[low] * (1.0 - frac) + samples[high] * frac
        out.append(int(max(-32768, min(32767, value))))
    if sys.byteorder != "little":
        out.byteswap()
    return out.tobytes()


async def voice_socket(
    websocket: WebSocket,
    translate: Callable[..., Awaitable[str]],
    tts_resolve: Callable[[str, str], dict],
    token_validator: Callable[[str], bool] | None = None,
    respond: Callable[..., Awaitable[tuple[str, dict]]] | None = None,
    chat_enabled: bool = False,
    asr: BaseASR | None = None,
    trace_sink: Callable[[str, dict], None] | None = None,
    opus: Any | None = None,
    stream_tts: Any | None = None,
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
    trace: VoiceTrace | None = None
    turn: dict[str, asyncio.Task | None] = {"task": None, "asr": None}

    async def send_json(payload: dict[str, Any]) -> None:
        if session_id:
            payload.setdefault("session_id", session_id)
        async with send_lock:
            await websocket.send_json(payload)

    async def send_error(code: str, message: str) -> None:
        await send_json({"type": "error", "error": {"code": code, "message": message}})

    def audio_frame(generation: int, seq: int, chunk: bytes) -> bytes:
        """Frame server-synthesised audio: 'ATTS' + generation + seq + payload."""
        gen = generation & 0xFFFF
        seq = seq & 0xFFFF
        return b"ATTS" + gen.to_bytes(2, "big") + seq.to_bytes(2, "big") + chunk

    def cancel_worker() -> None:
        # A late ASR transcript must never outlive a barge-in either.
        for key in ("task", "asr"):
            task = turn[key]
            turn[key] = None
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
        if channels != 1 or not 8000 <= sample_rate <= 48000 or not 10 <= frame_duration <= 1000:
            await send_error(
                "unsupported_audio",
                "Mono audio, 8-48 kHz and 10-1000 ms frames are required",
            )
            await websocket.close(code=1003)
            return
        opus_ready = False
        if audio_format == "opus":
            try:
                opus_ready = bool(opus is not None and opus.available)
            except Exception:  # noqa: BLE001
                opus_ready = False
            if not opus_ready:
                await send_error(
                    "unsupported_audio",
                    "Opus requested but no Opus engine is available; use pcm16",
                )
                await websocket.close(code=1003)
                return
        elif audio_format != "pcm16":
            await send_error(
                "unsupported_audio",
                "Only pcm16 and opus audio formats are supported",
            )
            await websocket.close(code=1003)
            return

        session_id = uuid.uuid4().hex[:16]
        session = VoiceSession(session_id)
        if trace_sink is not None:
            trace = VoiceTrace(session_id)
        vad = Pcm16VAD(sample_rate=sample_rate)
        initial = hello.get("config") or {}

        def asr_ready() -> bool:
            if asr is None:
                return False
            try:
                # Stubs expose available(); the real ASRManager exposes capability().
                probe = getattr(asr, "available", None)
                if callable(probe):
                    return bool(probe())
                cap = asr.capability()
                return bool(cap.get("available"))
            except Exception:  # noqa: BLE001 - never break handshake on probe error
                logger.warning("ASR capability probe failed", exc_info=True)
                return False

        def asr_name() -> str:
            if asr is None:
                return ""
            try:
                probe = getattr(asr, "capability", None)
                if callable(probe):
                    return str(probe().get("name") or "")
                return str(getattr(asr, "name", ""))
            except Exception:  # noqa: BLE001
                return ""

        server_asr_ready = asr_ready()
        cfg = {
            "source_lang": _short(initial.get("source_lang"), "en", 32),
            "target_lang": _short(initial.get("target_lang"), "zh", 32),
            "mode": _short(initial.get("mode"), "cloud", 16),
            "voice": _short(initial.get("voice"), "default", 64),
            "context": initial.get("context"),
            "persona": _short(initial.get("persona"), "", 200),
            # Devices may explicitly opt out and keep sending client STT frames.
            "server_asr": server_asr_ready
            and str(initial.get("server_asr", "true")).lower() not in ("false", "0", "no"),
            # 'device' keeps the zero-bandwidth instruction path (default);
            # 'server' streams synthesised MP3 chunks back over binary frames.
            "tts_delivery": _short(initial.get("tts_delivery"), "device", 16),
        }
        stream_ready = bool(
            stream_tts is not None
            and cfg["tts_delivery"] == "server"
            and stream_tts.available()
        )
        if cfg["tts_delivery"] not in ("device", "server"):
            cfg["tts_delivery"] = "device"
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
                "format": "opus" if opus_ready else "pcm16",
                "sample_rate": sample_rate,
                "channels": 1,
                "frame_duration": frame_duration,
            },
            "features": {
                "pcm16_vad": True,
                "client_stt": True,
                "server_asr": server_asr_ready,
                "asr_engine": asr_name() if server_asr_ready else "",
                "opus": opus_ready,
                "opus_engine": _provider_name(opus) if opus_ready and opus is not None else "",
                "server_stream_tts": stream_ready,
                "tts_delivery": cfg["tts_delivery"],
                "barge_in": True,
                "device_local_tts": True,
                "chat": chat_enabled,
            },
            "modes": ["cloud", "offline"] + (["chat"] if chat_enabled else []),
            "state": session.state.value,
        })

        async def emit_utterance(utterance: BufferedUtterance) -> None:
            if trace is not None:
                trace.event(STAGE_VAD_END, generation=session.generation)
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
                if trace is not None:
                    trace.event(STAGE_MT, generation=generation, latency_ms=latency)
                    trace.event(STAGE_TTS_START, generation=generation)
                if stream_ready:
                    # Server streams synthesised MP3 chunks back to the device.
                    # A barge-in cancels this task and bumps generation, so a
                    # late chunk can never be pushed after the user interrupts.
                    await send_json({
                        "type": "tts", "state": "start", "generation": generation,
                        "provider": stream_tts.name, "voice": cfg["voice"],
                        "delivery": "server",
                    })
                    seq = 0
                    total = 0
                    first = True
                    async for chunk in stream_tts.stream(spoken, cfg["voice"]):
                        if not session.is_current(generation) or not chunk:
                            return
                        if first:
                            first_ms = round((time.perf_counter() - started) * 1000, 1)
                            await send_json({
                                "type": "tts", "state": "sentence_start",
                                "generation": generation,
                                "text": spoken, "original": text, "translated": spoken,
                                "latency_ms": latency, "first_chunk_ms": first_ms,
                                "tts": {"provider": stream_tts.name, "content_type": "audio/mpeg"},
                                "meta": route_meta,
                            })
                            first = False
                        async with send_lock:
                            await websocket.send_bytes(audio_frame(generation, seq, chunk))
                        seq += 1
                        total += len(chunk)
                    if not session.is_current(generation):
                        return
                    if first:  # provider yielded no audio
                        await send_json({
                            "type": "tts", "state": "sentence_start",
                            "generation": generation,
                            "text": spoken, "original": text, "translated": spoken,
                            "latency_ms": latency,
                            "tts": tts_resolve(spoken, cfg["voice"]), "meta": route_meta,
                        })
                    await send_json({
                        "type": "tts", "state": "stop", "reason": "eos",
                        "generation": generation, "chunks": seq, "audio_bytes": total,
                    })
                else:
                    # Default: zero-bandwidth device-local instruction.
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
                if trace is not None:
                    trace.event(STAGE_TTS_STOP, generation=generation)
                session.finish(generation)
            except asyncio.CancelledError:
                raise
            except Exception as exc:
                logger.exception("Voice turn failed")
                if trace is not None:
                    trace.event(STAGE_ERROR, generation=generation, code="translation_failed")
                if session.is_current(generation):
                    await send_error("translation_failed", str(exc))
                    session.finish(generation)
            finally:
                if turn["task"] is asyncio.current_task():
                    turn["task"] = None

        async def asr_turn(utterance: BufferedUtterance, generation: int) -> None:
            """Transcribe one buffered utterance, then feed the shared turn router."""
            try:
                if not session.is_current(generation) or asr is None:
                    return
                audio = resample_to_16k(utterance.audio, sample_rate)
                language = cfg["source_lang"]
                transcript: Transcript = await asr.transcribe(
                    audio,
                    language="auto" if language in ("auto", "") else language,
                )
                # A barge-in during a slow transcription makes this result stale.
                if not session.is_current(generation):
                    return
                text = (transcript.text or "").strip()[:5000]
                if not text:
                    if trace is not None:
                        trace.event(STAGE_ERROR, generation=generation, code="asr_empty")
                    await send_error("asr_empty", "Server ASR returned no text")
                    session.finish(generation)
                    return
                if trace is not None:
                    trace.event(STAGE_STT, generation=generation, chars=len(text))
                await send_json({
                    "type": "stt", "text": text, "final": True,
                    "source": "server_asr", "generation": generation,
                    "asr": {
                        "engine": asr_name(),
                        "language": transcript.language,
                        "confidence": round(transcript.confidence, 4),
                        "duration_ms": round(transcript.duration_ms, 1),
                    },
                })
                await run_turn(text, generation)
            except asyncio.CancelledError:
                raise
            except Exception as exc:
                logger.exception("Server ASR turn failed")
                if session.is_current(generation):
                    await send_error("asr_failed", str(exc))
                    session.finish(generation)
            finally:
                if turn["asr"] is asyncio.current_task():
                    turn["asr"] = None

        async def handle_utterance(utterance: BufferedUtterance) -> None:
            await emit_utterance(utterance)
            if not (cfg["server_asr"] and server_asr_ready and asr is not None):
                return  # client-STT mode: device sends an explicit stt frame
            generation = session.begin_processing()
            if generation is None:
                return
            if turn["asr"] is not None and not turn["asr"].done():
                turn["asr"].cancel()
            turn["asr"] = asyncio.create_task(asr_turn(utterance, generation))

        while True:
            incoming = await websocket.receive()
            if incoming.get("type") == "websocket.disconnect":
                break
            if incoming.get("bytes") is not None:
                if session.state is not VoiceState.LISTENING:
                    continue
                try:
                    audio_bytes = incoming["bytes"]
                    if opus_ready and audio_bytes:
                        try:
                            audio_bytes = opus.decode(audio_bytes, sample_rate=sample_rate)
                        except Exception as exc:  # noqa: BLE001
                            await send_error("opus_decode_failed", str(exc))
                            continue
                    if not audio_bytes:
                        continue
                    was_speaking = vad.speaking
                    result = vad.feed(audio_bytes)
                    if not was_speaking and result.speaking:
                        if trace is not None:
                            trace.event(STAGE_VAD_START, generation=session.generation)
                        await send_json({
                            "type": "vad", "state": "start",
                            "timestamp": round(result.timestamp, 3),
                            "generation": session.generation,
                        })
                    if result.utterance is not None:
                        await handle_utterance(result.utterance)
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
                    await handle_utterance(tail)
                session.stop_listening()
                vad.reset()
                await send_json({
                    "type": "listen", "state": "stop", "generation": session.generation,
                })
            elif kind == "abort":
                cancel_worker()
                generation = session.abort()
                if trace is not None:
                    trace.event(STAGE_ABORT, generation=generation,
                                reason=_short(msg.get("reason"), "aborted", 64))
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
                if trace is not None:
                    trace.event(STAGE_STT, generation=generation, chars=len(text))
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
                if "server_asr" in msg and server_asr_ready:
                    cfg["server_asr"] = str(msg["server_asr"]).lower() not in ("false", "0", "no")
                await send_json({
                    "type": "config", "state": "ok",
                    "source_lang": cfg["source_lang"], "target_lang": cfg["target_lang"],
                    "mode": cfg["mode"], "voice": cfg["voice"], "persona": cfg["persona"],
                    "server_asr": cfg["server_asr"],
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
        if trace is not None and trace_sink is not None and trace.events:
            try:
                trace_sink(session_id, trace.report())
            except Exception:  # noqa: BLE001 - tracing must never break the socket
                logger.warning("Failed to persist voice trace", exc_info=True)
        if session is not None:
            session.close()


_opus_manager: Any | None = None


def _get_opus_manager():
    """Lazily build one Opus manager; avoids touching app.py during wiring."""
    global _opus_manager
    if _opus_manager is None:
        from aquila.infrastructure.opus import OpusManager
        _opus_manager = OpusManager("auto")
    return _opus_manager


_stream_tts_instance: Any | None = None


def _get_stream_tts():
    """Lazily build one Edge streaming TTS instance."""
    global _stream_tts_instance
    if _stream_tts_instance is None:
        from aquila.infrastructure.tts.stream import EdgeStreamTTS
        _stream_tts_instance = EdgeStreamTTS()
    return _stream_tts_instance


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
        asr=getattr(websocket.app.state, "asr_manager", None),
        trace_sink=getattr(websocket.app.state, "trace_sink", None),
        opus=(
            _get_opus_manager()
            if getattr(websocket.app.state, "opus_manager", "__unset__") == "__unset__"
            else websocket.app.state.opus_manager
        ),
        stream_tts=(
            _get_stream_tts()
            if getattr(websocket.app.state, "stream_tts", "__unset__") == "__unset__"
            else websocket.app.state.stream_tts
        ),
    )


__all__ = ["router", "voice_socket", "resample_to_16k"]
