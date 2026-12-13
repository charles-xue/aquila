"""Per-session terminology context (the ``?context=`` idea from WhisperLiveKit).

Cloud/offline translators here have no prompt channel, so the most useful and
portable interpretation of "context" is: *keep these terms verbatim* (brands,
names, product terms), with an optional explicit target rendering.

This is a **request-scoped** overlay on top of the persistent glossary:
  - it is never written to the database, so it cannot leak between sessions;
  - it uses a distinct placeholder prefix (``AQCTX<n>ZZ`` vs glossary's
    ``AQTRM<n>ZZ``) so the two mask/restore passes cannot collide;
  - it is a pure value object — no I/O, no third-party deps, trivially testable.

Accepted input shapes::

    context=["Pixel", "张三=>Zhang San"]        # list of terms
    context="Pixel, 张三=>Zhang San"             # comma/semicolon separated

A bare term is restored verbatim (not translated). ``src=>dst`` forces a
specific target rendering. Input is untrusted: counts and lengths are clamped.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Iterable, Mapping

MAX_TERMS = 40
MAX_TERM_CHARS = 64
_SEPARATORS = (",", ";", "，", "；", "\n")
_ARROWS = ("=>", "->")


def _clamp_text(value: object, limit: int = MAX_TERM_CHARS) -> str:
    if value is None:
        return ""
    text = str(value).strip()
    return text[:limit]


@dataclass(frozen=True)
class SessionContext:
    """Parsed, clamped terminology overlay for one translation request."""

    terms: tuple[tuple[str, str], ...] = ()  # (source, target) pairs, longest source first

    @classmethod
    def parse(cls, raw: object) -> "SessionContext":
        if raw is None or raw == "" or raw == [] or raw == {}:
            return cls()
        if isinstance(raw, str):
            pieces: Iterable[object] = [raw]
            for sep in _SEPARATORS:
                pieces = [p for piece in pieces for p in str(piece).split(sep)]
        elif isinstance(raw, (list, tuple, set)):
            pieces = list(raw)
        elif isinstance(raw, Mapping):
            pieces = [f"{k}=>{v}" for k, v in raw.items()]
        else:
            return cls()

        pairs: dict[str, str] = {}
        for piece in pieces:
            if len(pairs) >= MAX_TERMS:
                break
            item = _clamp_text(piece)
            if not item:
                continue
            source, target = item, item
            for arrow in _ARROWS:
                if arrow in item:
                    left, right = item.split(arrow, 1)
                    left, right = _clamp_text(left), _clamp_text(right)
                    if left and right:
                        source, target = left, right
                    break
            # Skip terms that would collide with our own placeholder format.
            if source.startswith("AQCTX") or source.startswith("AQTRM"):
                continue
            pairs.setdefault(source, target)

        ordered = tuple(sorted(pairs.items(), key=lambda kv: -len(kv[0])))
        return cls(terms=ordered)

    def __bool__(self) -> bool:
        return bool(self.terms)

    def apply(self, text: str) -> tuple[str, dict[str, str]]:
        """Replace context terms with opaque tokens. Return (masked, token->target)."""
        if not self.terms or not text:
            return text, {}
        masked = text
        used: dict[str, str] = {}
        for index, (source, target) in enumerate(self.terms):
            if source not in masked:
                continue
            token = f"AQCTX{index}ZZ"
            masked = masked.replace(source, token)
            used[token] = target
        return masked, used

    @staticmethod
    def restore(text: str, used: Mapping[str, str]) -> str:
        if not used or not text:
            return text
        for token, target in sorted(used.items(), key=lambda kv: -len(kv[0])):
            text = text.replace(token, target)
        return text
