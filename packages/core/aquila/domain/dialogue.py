"""Pure domain logic for the voice agent's chat mode.

Chat mode is the second route of the shared voice kernel (the first being
translation).  It is deliberately designed around a *small* text LLM and a
low-cost contract:

  - a short, spoken-style system prompt (no long reasoning, no markdown);
  - a bounded short-term memory (last N turns AND a character budget), so a
    long conversation never grows the prompt without limit;
  - reply normalization that strips markdown/control noise and clamps length,
    because a long answer costs more on both the LLM and the TTS side.

No I/O and no third-party imports here: the actual LLM call lives in
infrastructure.  This keeps prompt/memory/normalization trivially testable.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Iterable, Mapping

MAX_REPLY_CHARS = 240          # ~ a few spoken sentences; caps TTS cost too
MAX_HISTORY_TURNS = 4          # recent turns kept verbatim
MAX_HISTORY_CHARS = 1200       # hard ceiling on serialized history
MAX_USER_CHARS = 2000          # clamp untrusted STT text before prompt build


def _text(value: object) -> str:
    return str(value or "").strip()


def build_system_prompt(persona: str = "", language: str = "zh") -> str:
    """Build a compact system prompt tuned for short spoken answers.

    ``persona`` is untrusted device config, so it is clamped.  The fixed part
    enforces the low-cost behaviour regardless of what the caller supplies.
    """
    lang_name = {"zh": "中文", "en": "English"}.get(language, language or "中文")
    safe_persona = _text(persona)[:200]
    base = (
        f"你是一个通过语音对话的助手，请用{lang_name}回答。"
        "要求：回答简短、口语化，通常1-3句话；直接说结论，不要使用markdown、"
        "列表、标题、表格或表情符号；不要复述用户的问题；不要说「作为AI」之类的开场白。"
    )
    if safe_persona:
        base += f"\n角色设定：{safe_persona}"
    return base


# Markdown / decoration noise that reads badly when spoken aloud.
_STRIP_MARKERS = ("**", "__", "~~", "`", "#", ">", "```")


def normalize_reply(raw: str, max_chars: int = MAX_REPLY_CHARS) -> str:
    """Turn an LLM reply into a clean, TTS-friendly spoken string.

    Removes markdown emphasis and leading list/bullet decoration, collapses
    blank lines and whitespace, and clamps to ``max_chars`` without cutting a
    sentence in half when a sentence boundary is available.
    """
    text = _text(raw)
    if not text:
        return ""
    for marker in _STRIP_MARKERS:
        text = text.replace(marker, "")

    cleaned_lines: list[str] = []
    for line in text.splitlines():
        line = line.strip()
        if not line:
            continue
        # Drop leading list bullets / numbered markers.
        for prefix in ("- ", "* ", "+ ", "• "):
            if line.startswith(prefix):
                line = line[len(prefix):].strip()
                break
        if line[:2] in ("1.", "2.", "3.", "4.", "5.", "6.", "7.", "8.", "9."):
            line = line[2:].strip()
        if line:
            cleaned_lines.append(line)
    text = " ".join(cleaned_lines)

    limit = max(1, int(max_chars))
    if len(text) <= limit:
        return text
    head = text[:limit]
    # Prefer the last sentence/clause boundary in the trailing 40% of the slice.
    floor = int(limit * 0.6)
    boundary = -1
    for token in ("。", "！", "？", ". ", "! ", "? ", "；", ";"):
        pos = head.rfind(token)
        if pos >= floor:
            boundary = pos + len(token)
            break
    return (head[:boundary] if boundary > 0 else head).strip()


@dataclass
class DialogueMemory:
    """Bounded short-term memory for one voice conversation.

    Stores recent ``(user, assistant)`` turns verbatim and applies both a turn
    count and a character budget.  Oldest turns are dropped first.  ``build``
    yields an OpenAI-compatible ``messages`` list ready for the chat endpoint.
    """

    system_prompt: str = ""
    turns: list[tuple[str, str]] = field(default_factory=list)
    max_turns: int = MAX_HISTORY_TURNS
    max_chars: int = MAX_HISTORY_CHARS

    def __post_init__(self) -> None:
        self.max_turns = max(0, int(self.max_turns))
        self.max_chars = max(0, int(self.max_chars))
        self._trim()

    def _size(self) -> int:
        return sum(len(u) + len(a) for u, a in self.turns)

    def _trim(self) -> None:
        while len(self.turns) > self.max_turns:
            self.turns.pop(0)
        while self.turns and self._size() > self.max_chars:
            self.turns.pop(0)

    def add(self, user: str, assistant: str) -> None:
        """Append a completed turn, then enforce both budgets."""
        u = _text(user)[:MAX_USER_CHARS]
        a = _text(assistant)[:MAX_REPLY_CHARS]
        if not u and not a:
            return
        self.turns.append((u, a))
        self._trim()

    def build(self, user_text: str, *, user_template: str | None = None) -> list[dict[str, str]]:
        """Build a chat-completions message list for the next user utterance."""
        messages: list[dict[str, str]] = []
        system = _text(self.system_prompt)
        if system:
            messages.append({"role": "system", "content": system})
        for user, assistant in self.turns:
            messages.append({"role": "user", "content": user})
            messages.append({"role": "assistant", "content": assistant})
        content = _text(user_text)[:MAX_USER_CHARS]
        if user_template:
            content = user_template.replace("{text}", content)
        messages.append({"role": "user", "content": content})
        return messages

    def clear(self) -> None:
        self.turns.clear()


__all__ = [
    "MAX_REPLY_CHARS", "MAX_HISTORY_TURNS", "MAX_HISTORY_CHARS", "MAX_USER_CHARS",
    "build_system_prompt", "normalize_reply", "DialogueMemory",
]
