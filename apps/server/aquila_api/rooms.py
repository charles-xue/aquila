"""Bidirectional simultaneous-interpretation rooms (interfaces layer).

Two participants join the same room, each with their own source/target
language. When one speaks, the server translates the text into *each other*
participant's target language and pushes it to them, so both sides hear the
other in their own language.
"""
from __future__ import annotations

import asyncio
import json
import time
from dataclasses import dataclass, field
from typing import Awaitable, Callable, Optional

from fastapi import WebSocket, WebSocketDisconnect

# translate(text, source_lang, target_lang, mode) -> translated text
TranslateFn = Callable[[str, str, str, str], Awaitable[str]]


@dataclass
class Participant:
    ws: WebSocket
    name: str
    source_lang: str
    target_lang: str
    mode: str = "cloud"
    joined_at: float = field(default_factory=time.time)


@dataclass
class Room:
    room_id: str
    participants: dict[int, Participant] = field(default_factory=dict)
    transcript: list[dict] = field(default_factory=list)
    lock: asyncio.Lock = field(default_factory=asyncio.Lock)


class RoomManager:
    def __init__(self, translate: TranslateFn):
        self._translate = translate
        self._rooms: dict[str, Room] = {}

    def _get_room(self, room_id: str) -> Room:
        room = self._rooms.get(room_id)
        if room is None:
            room = Room(room_id=room_id)
            self._rooms[room_id] = room
        return room

    async def _send(self, p: Participant, payload: dict) -> bool:
        try:
            await p.ws.send_json(payload)
            return True
        except Exception:
            return False

    async def join(self, room: Room, p: Participant) -> None:
        async with room.lock:
            room.participants[id(p.ws)] = p
        await self._send(p, {
            "type": "joined",
            "room": room.room_id,
            "you": {"name": p.name, "source_lang": p.source_lang, "target_lang": p.target_lang},
        })
        others = [q for k, q in room.participants.items() if k != id(p.ws)]
        await self._broadcast_presence(room)

    async def _broadcast_presence(self, room: Room) -> None:
        members = [
            {"name": p.name, "source_lang": p.source_lang, "target_lang": p.target_lang}
            for p in room.participants.values()
        ]
        for p in list(room.participants.values()):
            await self._send(p, {"type": "presence", "members": members})

    def leave(self, room: Room, ws: WebSocket) -> None:
        room.participants.pop(id(ws), None)

    async def broadcast_text(self, room: Room, sender: Participant, text: str) -> None:
        """Translate + push to every *other* participant in their own target lang."""
        async with room.lock:
            room.transcript.append({
                "at": time.time(),
                "speaker": sender.name,
                "source_lang": sender.source_lang,
                "original": text,
            })
            targets = [q for k, q in room.participants.items() if k != id(sender.ws)]

        async def deliver(receiver: Participant):
            try:
                translated = await self._translate(
                    text, sender.source_lang, receiver.target_lang, receiver.mode
                )
            except Exception as exc:
                translated = f"[翻译失败] {exc}"
            await self._send(receiver, {
                "type": "interpretation",
                "from": sender.name,
                "source_lang": sender.source_lang,
                "target_lang": receiver.target_lang,
                "original": text,
                "translated": translated,
            })

        await asyncio.gather(*(deliver(r) for r in targets), return_exceptions=True)

    async def save_transcript(self, room: Room) -> dict:
        """Return the full bilingual session record (persisted by the caller)."""
        return {"room": room.room_id, "transcript": list(room.transcript)}


async def conference_socket(websocket: WebSocket, manager: RoomManager) -> None:
    """WebSocket endpoint body for /ws/conference."""
    await websocket.accept()
    room: Optional[Room] = None
    me: Optional[Participant] = None
    try:
        # First frame must be a join config.
        raw = await websocket.receive_text()
        msg = json.loads(raw)
        room_id = str(msg.get("room") or "default").strip()[:64] or "default"
        p = Participant(
            ws=websocket,
            name=str(msg.get("name") or "匿名")[:40],
            source_lang=str(msg.get("source_lang") or "zh"),
            target_lang=str(msg.get("target_lang") or "en"),
            mode=str(msg.get("mode") or "cloud"),
        )
        room = manager._get_room(room_id)
        me = p
        await manager.join(room, p)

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
                if data.get("source_lang"):
                    me.source_lang = str(data["source_lang"])
                if data.get("mode"):
                    me.mode = str(data["mode"])
                await manager.broadcast_text(room, me, text)
            elif kind == "ping":
                await manager._send(me, {"type": "pong"})
            elif kind == "config":
                if data.get("target_lang"):
                    me.target_lang = str(data["target_lang"])
                if data.get("source_lang"):
                    me.source_lang = str(data["source_lang"])
                if data.get("mode"):
                    me.mode = str(data["mode"])
                await manager._broadcast_presence(room)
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
        if room is not None and me is not None:
            manager.leave(room, me.ws)
            await manager._broadcast_presence(room)
