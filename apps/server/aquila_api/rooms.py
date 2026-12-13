"""Bidirectional simultaneous-interpretation rooms (interfaces layer).

Two participants join the same room, each with their own source/target
language. When one speaks, the server translates the text into *each other*
participant's target language and pushes it to them, so both sides hear the
other in their own language.
"""
from __future__ import annotations

import asyncio
import json
import logging
import time
from dataclasses import dataclass, field
from typing import Awaitable, Callable, Optional

from fastapi import WebSocket, WebSocketDisconnect

logger = logging.getLogger("aquila.rooms")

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
    # Everyone who ever joined, so a persisted session keeps the full roster
    # even after participants disconnect.
    roster: list[dict] = field(default_factory=list)


class RoomManager:
    def __init__(self, translate: TranslateFn, save_session=None):
        self._translate = translate
        self._rooms: dict[str, Room] = {}
        # Optional callback(room_id, transcript, participants) -> None, wired
        # by the API layer to persist a room once its last participant leaves.
        self._save_session = save_session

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
            room.roster.append({
                "name": p.name,
                "source_lang": p.source_lang,
                "target_lang": p.target_lang,
            })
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

    async def broadcast_text(
        self, room: Room, sender: Participant, text: str, speaker: str | None = None,
    ) -> None:
        """Translate + push to every *other* participant in their own target lang.

        ``speaker`` is an optional explicit attribution (the portable half of
        diarization). It defaults to the sender's display name, so older
        clients that never send it are unchanged.
        """
        from aquila.domain.speaker import normalize_speaker, speaker_color

        label = normalize_speaker(speaker, fallback=sender.name)
        label_color = speaker_color(label)
        entry = {
            "at": time.time(),
            "speaker": label,
            "source_lang": sender.source_lang,
            "original": text,
            "interpretations": {},
        }
        async with room.lock:
            room.transcript.append(entry)
            targets = [q for k, q in room.participants.items() if k != id(sender.ws)]

        async def deliver(receiver: Participant):
            try:
                translated = await self._translate(
                    text, sender.source_lang, receiver.target_lang, receiver.mode
                )
            except Exception as exc:
                translated = f"[翻译失败] {exc}"
            # Keep per-target translations in the transcript so SRT export and
            # session replay are truly bilingual, not source-only.
            entry["interpretations"][receiver.target_lang] = translated
            await self._send(receiver, {
                "type": "interpretation",
                "from": sender.name,
                "speaker": label,
                "speaker_color": label_color,
                "source_lang": sender.source_lang,
                "target_lang": receiver.target_lang,
                "original": text,
                "translated": translated,
            })

        await asyncio.gather(*(deliver(r) for r in targets), return_exceptions=True)

    async def fanout_to_languages(
        self, room: Room, sender: Participant, text: str,
        target_langs: list[str], speaker: str | None = None,
    ) -> dict:
        """Fan one utterance out to N target languages concurrently.

        Uses ``aquila.domain.fanout`` so one listener's translation failure
        never aborts the others, plus an overlap efficiency stat. Unlike
        ``broadcast_text`` (one target per *other* participant), this translates
        to every requested language and pushes each rendering to whichever
        participant subscribes to that language — an earpiece/feed broadcasting
        to many multilingual displays. The caller always gets a structured
        summary via the ``fanout_result`` frame, so it works even with no
        matching participants in the room.
        """
        from aquila.domain.fanout import (
            FanoutTarget, fanout_translate, concurrency_stats,
        )
        from aquila.domain.speaker import normalize_speaker, speaker_color

        label = normalize_speaker(speaker, fallback=sender.name)
        color = speaker_color(label)
        langs: list[str] = []
        for lg in target_langs or []:
            lg = str(lg).strip()[:32]
            if lg and lg not in langs:
                langs.append(lg)
            if len(langs) >= 16:  # bound N-way work per utterance
                break
        if not langs:
            return {"texts": {}, "failures": {}, "results": [],
                    "stats": concurrency_stats([])}

        mode = sender.mode

        async def translate(one_text: str, src: str, dst: str) -> str:
            return await self._translate(one_text, src, dst, mode)

        targets = [FanoutTarget(target_lang=lg, listener_id=lg) for lg in langs]
        results = await fanout_translate(
            text, targets, translate, source_lang=sender.source_lang
        )
        texts = {r.target_lang: r.text for r in results if r.ok and r.text}
        failures = {r.target_lang: r.error for r in results if not r.ok}

        async def deliver(target_lang: str, translated: str) -> None:
            for p in list(room.participants.values()):
                if id(p.ws) == id(sender.ws):
                    continue
                if p.target_lang == target_lang:
                    await self._send(p, {
                        "type": "interpretation",
                        "from": sender.name,
                        "speaker": label,
                        "speaker_color": color,
                        "source_lang": sender.source_lang,
                        "target_lang": target_lang,
                        "original": text,
                        "translated": translated,
                        "fanout": True,
                    })

        await asyncio.gather(
            *(deliver(lg, t) for lg, t in texts.items()),
            return_exceptions=True,
        )
        return {
            "texts": texts,
            "failures": failures,
            "results": [
                {"target_lang": r.target_lang, "ok": r.ok,
                 "latency_ms": r.latency_ms, "error": r.error}
                for r in results
            ],
            "stats": concurrency_stats(results),
        }

    async def save_transcript(self, room: Room) -> dict:
        """Return the full bilingual session record (persisted by the caller)."""
        return {"room": room.room_id, "transcript": list(room.transcript)}

    async def close_room(self, room: Room) -> None:
        """Persist + drop an empty room so its transcript survives restarts."""
        if room.participants or not room.transcript:
            return
        participants = list(room.roster)
        if self._save_session is not None:
            try:
                self._save_session(room.room_id, list(room.transcript), participants)
            except Exception as exc:  # persistence must never break a socket teardown
                logger.warning("failed to persist room %s: %s", room.room_id, exc)
        self._rooms.pop(room.room_id, None)

    def snapshot_participants(self, room: Room) -> list[dict]:
        return [
            {"name": p.name, "source_lang": p.source_lang, "target_lang": p.target_lang}
            for p in room.participants.values()
        ]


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
                # Optional explicit speaker label; defaults to the join name.
                speaker = data.get("speaker")
                await manager.broadcast_text(room, me, text, speaker=speaker)
            elif kind == "fanout":
                # One utterance -> N languages concurrently (multi-listener
                # broadcast). "target_langs" may be a list or a comma string.
                text = str(data.get("text") or "").strip()
                if not text:
                    continue
                langs = data.get("target_langs") or []
                if isinstance(langs, str):
                    langs = [s.strip() for s in langs.split(",")]
                if data.get("source_lang"):
                    me.source_lang = str(data["source_lang"])
                result = await manager.fanout_to_languages(
                    room, me, text, list(langs), speaker=data.get("speaker")
                )
                await manager._send(me, {
                    "type": "fanout_result", "original": text, **result,
                })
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
            await manager.close_room(room)
