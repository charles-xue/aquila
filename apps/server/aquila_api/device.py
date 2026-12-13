"""Device channel for earbud / companion-phone clients.

A device connects over ``/ws/device`` with a room id and a role (`earbud` or
`phone`). Audio frames are not transported over WebSocket here — clients post
recognised text fragments, and the server pushes back the translated text +
TTS instructions. This keeps the wire format tiny (works over BLE-to-phone
relays) while reusing the same RoomManager and glossary/history pipeline.
"""
from __future__ import annotations

import asyncio
import json
import time
from dataclasses import dataclass, field
from typing import Any

from fastapi import WebSocket, WebSocketDisconnect


@dataclass
class Device:
    ws: WebSocket
    device_id: str
    room_id: str
    role: str = "earbud"
    target_lang: str = "zh"
    voice: str = ""
    joined_at: float = field(default_factory=time.time)


class DeviceRegistry:
    """Tracks connected devices and routes translations to room peers."""

    def __init__(self) -> None:
        self._devices: dict[str, Device] = {}

    def register(self, device: Device) -> None:
        self._devices[id(device.ws)] = device

    def unregister(self, ws: WebSocket) -> None:
        self._devices.pop(id(ws), None)

    def peers(self, device: Device) -> list[Device]:
        return [
            d for d in self._devices.values()
            if d.room_id == device.room_id and id(d.ws) != id(device.ws)
        ]

    async def send(self, device: Device, payload: dict[str, Any]) -> None:
        try:
            await device.ws.send_json(payload)
        except Exception:
            pass


async def device_socket(
    websocket: WebSocket,
    registry: DeviceRegistry,
    translate,
    tts_resolve=None,
) -> None:
    """WebSocket endpoint body for ``/ws/device``.

    Handshake frame: ``{"room", "device_id", "role", "target_lang", "voice"}``.
    Text frame: ``{"type":"text","text","source_lang","mode"}``.
    """
    await websocket.accept()
    device: Device | None = None
    try:
        raw = await websocket.receive_text()
        msg = json.loads(raw)
        device = Device(
            ws=websocket,
            device_id=str(msg.get("device_id") or "anon")[:64],
            room_id=str(msg.get("room") or "default").strip()[:64] or "default",
            role=str(msg.get("role") or "earbud")[:20],
            target_lang=str(msg.get("target_lang") or "zh")[:16],
            voice=str(msg.get("voice") or "")[:64],
        )
        registry.register(device)
        await registry.send(device, {
            "type": "device_joined",
            "room": device.room_id,
            "device_id": device.device_id,
            "role": device.role,
        })

        while True:
            raw = await websocket.receive_text()
            try:
                data = json.loads(raw)
            except (json.JSONDecodeError, TypeError):
                data = {"type": "text", "text": raw}
            kind = data.get("type", "text")

            if kind == "text":
                text = str(data.get("text") or "").strip()
                if not text:
                    continue
                source_lang = str(data.get("source_lang") or "auto")[:16]
                mode = str(data.get("mode") or "cloud")
                started = time.perf_counter()
                translated = await translate(text, source_lang, device.target_lang, mode)
                latency = round((time.perf_counter() - started) * 1000, 1)
                payload = {
                    "type": "interpretation",
                    "from": device.device_id,
                    "room": device.room_id,
                    "original": text,
                    "translated": translated,
                    "target_lang": device.target_lang,
                    "latency_ms": latency,
                }
                if device.voice and tts_resolve:
                    payload["tts"] = tts_resolve(translated, device.voice)
                for peer in registry.peers(device):
                    await registry.send(peer, payload)
                await registry.send(device, {**payload, "echo": True})
            elif kind == "config":
                if data.get("target_lang"):
                    device.target_lang = str(data["target_lang"])[:16]
                if data.get("voice"):
                    device.voice = str(data["voice"])[:64]
                await registry.send(device, {
                    "type": "device_config",
                    "target_lang": device.target_lang,
                    "voice": device.voice,
                })
            elif kind == "ping":
                await registry.send(device, {"type": "pong"})
    except WebSocketDisconnect:
        pass
    except asyncio.CancelledError:
        pass
    except Exception as exc:
        try:
            await websocket.send_json({"type": "error", "message": str(exc)})
        except Exception:
            pass
    finally:
        if device is not None:
            registry.unregister(websocket)
