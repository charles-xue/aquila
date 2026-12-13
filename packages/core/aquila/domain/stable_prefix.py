"""LocalAgreement-style stable-prefix emitter for streaming ASR hypotheses.

Self-contained reimplementation of the core policy from ufal/whisper_streaming
(kept under vendor/references): a streaming ASR engine re-transcribes a growing
audio window on every chunk, producing a new full hypothesis each time.
Emitting the latest hypothesis verbatim causes text to flicker and be rewritten.
The LocalAgreement policy commits only the *longest common prefix* of two
consecutive hypotheses — text that two independent passes agree on is stable.

Aquila already has VAD endpointing (:mod:`stream_segmenter`) and pluggable
translators; this module adds the missing "don't emit unstable words" layer and
can sit between incremental ASR output and ``translate_stream``.

Pure Python, token-agnostic (works on chars or words), no third-party deps.

Usage::

    emitter = StablePrefixEmitter(tokenize=char_tokens)
    for hyp in ["你好世界", "你好世界你", "你好世界你好"]:
        committed = emitter.update(hyp)
        if committed:
            send(committed.text)
    tail = emitter.finalize()   # flush the remaining buffered text at EOS
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Callable, Iterable, Sequence


def char_tokens(text: str) -> list[str]:
    """Default tokenizer: one token per (non-whitespace) character."""
    return [c for c in text if not c.isspace()]


def word_tokens(text: str) -> list[str]:
    """Whitespace tokenizer for space-delimited languages."""
    return text.split()


@dataclass
class Commit:
    """A run of tokens that became stable and can be emitted."""

    tokens: list[str]
    text: str
    reason: str  # "agreement" | "finalize"


@dataclass
class StablePrefixEmitter:
    """Commit only the stable prefix of consecutive ASR hypotheses.

    State mirrors the reference "hypothesis buffer": ``_committed`` holds all
    tokens already emitted; ``_buffer`` holds the full most-recent hypothesis,
    so the uncommitted tail is never lost between updates.

    Parameters
    ----------
    tokenize:
        Function turning a hypothesis string into a token list.
    joiner:
        String used to join committed tokens back into text ("" for chars,
        " " for words).
    max_ngram:
        Max n-gram length used to suppress re-emitted repetitions at the tail
        (mirrors the reference implementation's 5-gram guard).
    """

    tokenize: Callable[[str], list[str]] = char_tokens
    joiner: str = ""
    max_ngram: int = 5

    _committed: list[str] = field(default_factory=list, repr=False)
    _buffer: list[str] = field(default_factory=list, repr=False)
    _has_buffer: bool = field(default=False, repr=False)

    @staticmethod
    def _common_prefix(a: Sequence[str], b: Sequence[str]) -> list[str]:
        n = 0
        for x, y in zip(a, b):
            if x != y:
                break
            n += 1
        return list(a[:n])

    def _strip_repeated_tail(self, fresh: list[str]) -> list[str]:
        """Drop a leading n-gram that merely echoes the committed tail.

        Streaming ASR sometimes re-appends the last few words of what it just
        produced. If ``fresh`` starts with an n-gram equal to the tail of
        ``_committed``, that n-gram is a repeat and must not be emitted twice
        (e.g. committed ``...你好世界`` + fresh ``世界你`` -> emit only ``你``).
        """
        limit = min(self.max_ngram, len(self._committed), len(fresh))
        for i in range(limit, 0, -1):
            if self._committed[-i:] == fresh[:i]:
                return fresh[i:]
        return fresh

    def _apply(self, current: list[str]) -> Commit | None:
        if not self._has_buffer:
            # First hypothesis establishes a baseline; nothing to agree with.
            self._buffer = current
            self._has_buffer = True
            return None

        prefix = self._common_prefix(self._buffer, current)
        emitted = len(self._committed)
        fresh = prefix[emitted:] if len(prefix) > emitted else []
        fresh = self._strip_repeated_tail(fresh)

        self._committed = prefix
        self._buffer = current  # keep the FULL new hypothesis, tail included
        if not fresh:
            return None
        return Commit(tokens=fresh, text=self.joiner.join(fresh), reason="agreement")

    def update(self, hypothesis: str) -> Commit | None:
        """Feed a full (growing-window) hypothesis; return newly stable text."""
        return self._apply(self.tokenize(hypothesis))

    def update_tokens(self, tokens: Iterable[str]) -> Commit | None:
        """Like :meth:`update` but accepts an already-tokenized hypothesis."""
        return self._apply(list(tokens))

    def finalize(self) -> Commit | None:
        """Flush remaining uncommitted tail at end-of-stream.

        At EOS there is no further hypothesis to agree with, so whatever remains
        in the last hypothesis beyond the committed prefix is emitted as-is.
        """
        remaining = self._buffer[len(self._committed):] if self._has_buffer else []
        self._committed = list(self._buffer)
        self._has_buffer = False
        if not remaining:
            return None
        return Commit(tokens=list(remaining), text=self.joiner.join(remaining), reason="finalize")

    def reset(self) -> None:
        self._committed = []
        self._buffer = []
        self._has_buffer = False

    @property
    def committed_text(self) -> str:
        """Text committed so far (useful for debugging / tests)."""
        return self.joiner.join(self._committed)


__all__ = ["StablePrefixEmitter", "Commit", "char_tokens", "word_tokens"]
