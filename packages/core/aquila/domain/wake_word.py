"""Text-level wake-word / command detection (RealtimeSTT idea, no audio model).

RealtimeSTT (kept under ``vendor/references``) gates recording on a wake word via
the optional Porcupine / OpenWakeWord *audio* backends: it normalises the backend
name, maps several aliases to one keyword, and returns a match index / score per
chunk. Aquila stays dependency-free and its front-end uses the Web Speech API,
so audio-model wake words are not available here.

This module ports the *design*, not the audio code:

* alias normalisation -- several spoken forms map to one canonical wake word;
* match confidence   -- a per-frame score instead of a bare index;
* confirmation       -- require the wake word in ``confirm_frames`` consecutive
                        partial transcripts, so a homophone in one frame does
                        not arm the mic (false-touch guard);
* ARMED state machine -- after wake, collect a command until ``arm_timeout``.

It operates purely on text frames (partial transcripts), so it runs in the API
process and in unit tests without torch / audio libraries.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Iterable, Mapping

# Spoken aliases -> canonical wake word. Mirrors RealtimeSTT's built-in keyword
# list idea (jarvis / computer / hey siri), extended with Chinese phrases.
DEFAULT_ALIASES: dict[str, tuple[str, ...]] = {
    "jarvis": ("jarvis", "贾维斯", "佳维斯"),
    "computer": ("computer", "电脑", "计算机"),
    "translate": ("translate", "翻译", "帮我翻译", "开始翻译"),
    "hey siri": ("hey siri", "嘿 siri", "你好 siri"),
}

# Commands recognised while ARMED.
DEFAULT_COMMANDS: dict[str, tuple[str, ...]] = {
    "stop": ("stop", "停止", "结束", "取消", "别翻了"),
    "switch": ("switch", "切换", "换语言", "换一种"),
    "repeat": ("repeat", "重复", "再说一遍", "重播"),
}


def normalize_text(s: str) -> str:
    """Lowercase, keep letters/digits/CJK, collapse whitespace."""
    out: list[str] = []
    prev_space = False
    for ch in s.lower():
        if ch.isalnum() or "\u4e00" <= ch <= "\u9fff":
            out.append(ch)
            prev_space = False
        else:
            if not prev_space:
                out.append(" ")
                prev_space = True
    return "".join(out).strip()


def normalize_aliases(
    aliases: Mapping[str, Iterable[str]] | None = None,
) -> dict[str, tuple[str, ...]]:
    """Normalise a custom alias map (RealtimeSTT backend-normalisation idea)."""
    base = dict(DEFAULT_ALIASES)
    if aliases:
        for canon, forms in aliases.items():
            key = normalize_text(canon)
            norm = tuple(dict.fromkeys(normalize_text(f) for f in forms if normalize_text(f)))
            if norm:
                base[key] = norm
    return {k: tuple(dict.fromkeys(normalize_text(f) for f in v)) for k, v in base.items()}


@dataclass
class WakeEvent:
    """One emission from the detector."""

    kind: str          # "wake" | "command" | "timeout"
    word: str          # canonical wake word or command
    matched: str       # the alias/phrase actually seen
    confidence: float  # 0..1
    timestamp: float   # seconds (monotonic, supplied by caller)
    text: str = ""     # the frame that triggered it


@dataclass
class WakeWordDetector:
    """Stateful detector fed one partial transcript at a time.

    ``confirm_frames`` consecutive frames containing a wake word are required
    before arming (default 2, matching LocalAgreement-style double confirmation).
    While armed, command phrases emit command events; after ``arm_timeout``
    seconds with no command, a timeout event is emitted and the detector returns
    to listening.
    """

    wake_words: tuple[str, ...] | None = None  # restrict to these canonical words
    aliases: Mapping[str, Iterable[str]] | None = None
    commands: Mapping[str, Iterable[str]] | None = None
    confirm_frames: int = 2
    arm_timeout: float = 8.0
    state: str = field(default="listening", init=False)
    _alias_map: dict[str, tuple[str, ...]] = field(default_factory=dict, init=False)
    _cmd_map: dict[str, tuple[str, ...]] = field(default_factory=dict, init=False)
    _pending_word: str = field(default="", init=False)
    _pending_alias: str = field(default="", init=False)
    _pending_count: int = field(default=0, init=False)
    _armed_at: float = field(default=0.0, init=False)
    _armed_word: str = field(default="", init=False)

    def __post_init__(self) -> None:
        if self.confirm_frames < 1:
            raise ValueError("confirm_frames must be >= 1")
        if self.arm_timeout <= 0:
            raise ValueError("arm_timeout must be > 0")
        all_aliases = normalize_aliases(self.aliases)
        if self.wake_words:
            wanted = {normalize_text(w) for w in self.wake_words}
            self._alias_map = {k: v for k, v in all_aliases.items() if k in wanted}
        else:
            self._alias_map = all_aliases
        # Passing commands means "use exactly these" (same semantics as
        # wake_words), so a custom alias cannot collide with a built-in one.
        cmap: dict[str, tuple[str, ...]] = {}
        source = self.commands if self.commands is not None else DEFAULT_COMMANDS
        for canon, forms in source.items():
            key = normalize_text(canon)
            norm = tuple(dict.fromkeys(normalize_text(f) for f in forms if normalize_text(f)))
            if norm:
                cmap[key] = norm
        self._cmd_map = {k: tuple(dict.fromkeys(normalize_text(f) for f in v)) for k, v in cmap.items()}

    def _match(self, norm: str, table: dict[str, tuple[str, ...]]) -> tuple[str, str, float] | None:
        """Return (canonical, matched_alias, confidence) for the best match."""
        best: tuple[str, str, float] | None = None
        for canon, forms in table.items():
            for alias in forms:
                if alias and alias in norm:
                    # confidence: exact full-frame match scores higher than a mention
                    conf = 1.0 if norm == alias else min(1.0, 0.6 + 0.4 * len(alias) / max(len(norm), 1))
                    if best is None or conf > best[2]:
                        best = (canon, alias, conf)
        return best

    def feed(self, text: str, timestamp: float) -> list[WakeEvent]:
        """Feed one partial transcript frame; return zero or more events."""
        norm = normalize_text(text)
        events: list[WakeEvent] = []

        if self.state == "armed":
            if timestamp - self._armed_at > self.arm_timeout:
                events.append(WakeEvent("timeout", self._armed_word, "", 1.0, timestamp, text))
                self._reset()
                # fall through: this frame may itself contain a wake word
            else:
                cmd = self._match(norm, self._cmd_map)
                if cmd:
                    canon, alias, conf = cmd
                    events.append(WakeEvent("command", canon, alias, conf, timestamp, text))
                    self._reset()
                    return events
                return events  # armed, no command -> stay armed

        # listening: confirm the wake word across consecutive frames
        hit = self._match(norm, self._alias_map)
        if hit is None:
            self._pending_word = ""
            self._pending_alias = ""
            self._pending_count = 0
            return events
        canon, alias, conf = hit
        if canon == self._pending_word:
            self._pending_count += 1
        else:
            self._pending_word = canon
            self._pending_alias = alias
            self._pending_count = 1
        if self._pending_count >= self.confirm_frames:
            self.state = "armed"
            self._armed_at = timestamp
            self._armed_word = canon
            events.append(WakeEvent("wake", canon, alias, conf, timestamp, text))
            self._pending_count = 0
        return events

    def feed_all(self, frames: Iterable[tuple[str, float]]) -> list[WakeEvent]:
        """Convenience: feed ``(text, timestamp)`` pairs, return all events."""
        out: list[WakeEvent] = []
        for text, ts in frames:
            out.extend(self.feed(text, ts))
        return out

    def _reset(self) -> None:
        self.state = "listening"
        self._pending_word = ""
        self._pending_alias = ""
        self._pending_count = 0
        self._armed_word = ""
