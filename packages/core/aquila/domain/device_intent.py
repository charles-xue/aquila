"""Text-level device-control intent parsing (xiaozhi-esp32 MCP idea, parse only).

78/xiaozhi-esp32 (MIT, kept read-only under vendor) drives real devices through
JSON control frames -- ``hello/listen/abort/stt/tts`` on the transport side and
MCP ``tools/call`` for device actions (volume, light, motor, GPIO). Aquila is a
software translation demo with no hardware; it must never execute device
commands.

This module ports ONLY the *intent structure*: from a transcript fragment,
recognise a user's device-control intent and emit a structured, MCP-style
instruction dict (namespace / method / arguments / confidence / evidence).
It is pure text in, dict out -- no I/O, no execution, no side effects. Callers
may choose to display, log or forward the instruction; this module never does.
"""

from __future__ import annotations

import re
from dataclasses import dataclass, field
from typing import Iterable, Mapping

# device -> (canonical action, spoken forms). Chinese-first, English aliases kept.
DEVICE_ACTIONS: dict[str, dict[str, tuple[str, ...]]] = {
    "volume": {
        "up": ("音量调大", "声音大点", "大声点", "调高音量", "volume up", "louder"),
        "down": ("音量调小", "声音小点", "小声点", "调低音量", "volume down", "quieter"),
        "set": ("音量设为", "音量调到", "set volume"),
        "mute": ("静音", "闭麦", "mute", "静音一下"),
    },
    "light": {
        "on": ("开灯", "把灯打开", "亮起来", "lights on", "turn on the light"),
        "off": ("关灯", "把灯关掉", "熄灯", "lights off", "turn off the light"),
        "set": ("亮度调到", "灯光调到", "set brightness"),
    },
    "aircon": {
        "on": ("开空调", "打开空调", "空调开着"),
        "off": ("关空调", "关闭空调", "把空调关了"),
        "set": ("空调调到", "温度设为", "温度调到", "set temperature"),
    },
    "media": {
        "pause": ("暂停", "暂停播放", "停一下", "pause"),
        "resume": ("继续播放", "接着放", "resume"),
        "next": ("下一首", "下一个", "next"),
        "prev": ("上一首", "上一个", "previous"),
    },
}

# Numeric argument patterns: percent, degrees, level, generic number.
_NUM_RE = re.compile(r"(-?\d+(?:\.\d+)?)\s*(%|％|度|级|格)?")
_LEVEL_WORDS = {"大": "high", "小": "low", "高": "high", "低": "low"}


def normalize(s: str) -> str:
    """Lowercase, strip spaces/punctuation for alias matching."""
    return re.sub(r"[\s，。！？,.!?、；;：:]+", "", (s or "").lower())


def _extract_number(text: str) -> tuple[float | None, str | None]:
    m = _NUM_RE.search(text)
    if not m:
        return None, None
    try:
        val = float(m.group(1))
    except ValueError:
        return None, None
    return val, (m.group(2) or None)


@dataclass
class Intent:
    """A parsed device-control instruction. NEVER executed by this module."""

    namespace: str            # e.g. "volume", "light"
    method: str               # e.g. "up", "set", "off"
    arguments: dict = field(default_factory=dict)
    confidence: float = 0.0   # 0..1
    evidence: str = ""        # the matched spoken form
    raw_text: str = ""

    def to_dict(self) -> dict:
        return {
            "namespace": self.namespace,
            "method": self.method,
            "arguments": dict(self.arguments),
            "confidence": round(self.confidence, 3),
            "evidence": self.evidence,
            "raw_text": self.raw_text,
            "executable": False,  # parse-only: never claim it can drive hardware
        }


def parse_intent(text: str) -> Intent | None:
    """Parse one transcript fragment into a device-control intent.

    Returns ``None`` when no device/action form is recognised. Picks the
    highest-confidence match when several forms appear. Confidence = base by
    match length (longer spoken forms are less likely accidental) + a small
    bonus when a numeric argument is present for ``set`` actions.
    """
    raw = (text or "").strip()
    if not raw:
        return None
    norm = normalize(raw)
    best: Intent | None = None
    best_score = 0.0
    for device, actions in DEVICE_ACTIONS.items():
        for action, forms in actions.items():
            for form in forms:
                nf = normalize(form)
                if not nf or nf not in norm:
                    continue
                # Longer forms give higher confidence; raw ASCII forms slightly
                # lower to avoid over-trusting a short "up"/"next".
                base = min(0.95, 0.55 + 0.04 * len(nf))
                intent = Intent(
                    namespace=device,
                    method=action,
                    confidence=base,
                    evidence=form,
                    raw_text=raw,
                )
                if action == "set":
                    val, unit = _extract_number(raw)
                    if val is not None:
                        if device == "aircon":
                            intent.arguments["temperature"] = val
                        else:
                            intent.arguments["value"] = val
                        if unit:
                            intent.arguments["unit"] = unit
                        intent.confidence = min(1.0, base + 0.05)
                    else:
                        # Word-level level e.g. "声音大点" already covered by
                        # action "up"; a set with no number is weak.
                        intent.confidence = max(0.3, base - 0.1)
                score = intent.confidence
                if score > best_score:
                    best_score = score
                    best = intent
    if best is not None:
        best.confidence = round(min(1.0, best.confidence), 3)
    return best


def parse_intents(fragments: Iterable[str]) -> list[dict]:
    """Parse several fragments, dropping unrecognised / low-confidence ones."""
    out: list[dict] = []
    for frag in fragments:
        intent = parse_intent(frag)
        if intent is not None and intent.confidence >= 0.5:
            out.append(intent.to_dict())
    return out


__all__ = [
    "DEVICE_ACTIONS",
    "Intent",
    "normalize",
    "parse_intent",
    "parse_intents",
]
