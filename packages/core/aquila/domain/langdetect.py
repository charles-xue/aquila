"""Dependency-free language guessing for the ``auto`` source language.

Design goals (Aquila is a low-cost, low-latency voice base):
- No model download, no network call, no third-party dependency.
- Deterministic and cheap enough to run on every voice fragment.
- Script-based detection for CJK/Korean/Cyrillic/Arabic, plus a small
  stop-word signal for the common Latin languages WeChat-style demos meet.

It is intentionally *approximate*: it resolves the common case where a device
sends ``source_lang="auto"`` and the translation provider would otherwise
receive a literal ``auto|zh`` language pair it cannot understand. Callers may
always pass an explicit code to bypass detection.
"""
from __future__ import annotations

import re

# Script ranges, ordered so that kana wins over generic Han (Japanese text may
# mix both, and Japanese providers need ``ja`` rather than ``zh``).
_SCRIPTS: list[tuple[str, re.Pattern[str]]] = [
    ("ja", re.compile(r"[\u3040-\u30ff]")),          # hiragana / katakana
    ("ko", re.compile(r"[\uac00-\ud7af\u1100-\u11ff]")),  # hangul
    ("th", re.compile(r"[\u0e00-\u0e7f]")),          # thai
    ("ru", re.compile(r"[\u0400-\u04ff]")),          # cyrillic
    ("ar", re.compile(r"[\u0600-\u06ff]")),          # arabic
    ("zh", re.compile(r"[\u4e00-\u9fff]")),          # han
]

# Cheap discriminators for Latin-script languages. Only the languages exposed
# in the front-end language picker are covered; anything else falls back to en.
_LATIN_HINTS: list[tuple[str, tuple[str, ...]]] = [
    ("fr", (" bonjour", " merci", " vous ", " je ", " est ", " la ", " le ")),
    ("de", (" hallo", " danke", " und ", " ist ", " der ", " die ", " das ")),
    ("es", (" hola", " gracias", " y ", " es ", " el ", " la ", " los ")),
    ("it", (" ciao", " grazie", " e ", " il ", " la ", " un ")),
    ("pt", (" olá", " obrigado", " e ", " o ", " a ", " um ")),
]

_WORD_RE = re.compile(r"[A-Za-zÀ-ÿ]+")


def detect_language(text: str, *, default: str = "en") -> str:
    """Guess a language code (``zh/ja/ko/th/ru/ar/fr/de/es/it/pt/en``).

    ``default`` is returned for empty text or when no signal is found.
    """
    if not text or not text.strip():
        return default
    sample = text[:500]

    # Strong script signals first.
    for code, pattern in _SCRIPTS:
        if pattern.search(sample):
            return code

    # Latin script: tokenise and score stop-word hints.
    lowered = f" {sample.lower()} "
    tokens = _WORD_RE.findall(sample.lower())
    latin = len(tokens)
    if not latin:
        return default
    best_code = default
    best_score = 0
    for code, hints in _LATIN_HINTS:
        score = sum(lowered.count(h) for h in hints)
        if score > best_score:
            best_code, best_score = code, score
    return best_code


def resolve_source_lang(source_lang: str, text: str, *, default: str = "en") -> str:
    """Return a concrete language code, resolving ``auto``/empty via detection."""
    code = (source_lang or "").strip().lower()
    if code in ("auto", "autodetect", "detect", ""):
        return detect_language(text, default=default)
    return code
