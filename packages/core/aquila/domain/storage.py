"""Storage ports for Aquila (domain layer, no upper-layer imports)."""
from __future__ import annotations

from abc import ABC, abstractmethod
from typing import Optional


class HistoryStore(ABC):
    """Port for persisting translation history."""

    @abstractmethod
    def add(
        self,
        source_lang: str,
        target_lang: str,
        original: str,
        translated: str,
        mode: str,
        provider: str = "",
    ) -> dict:
        ...

    @abstractmethod
    def list(self, limit: int = 50, offset: int = 0) -> list[dict]:
        ...

    @abstractmethod
    def clear(self) -> int:
        ...


class GlossaryStore(ABC):
    """Port for a per-language-pair term glossary."""

    @abstractmethod
    def add(self, source: str, target: str, source_lang: str, target_lang: str) -> dict:
        ...

    @abstractmethod
    def list(self, source_lang: Optional[str] = None, target_lang: Optional[str] = None) -> list[dict]:
        ...

    @abstractmethod
    def delete(self, term_id: int) -> bool:
        ...

    @abstractmethod
    def apply(self, text: str, source_lang: str, target_lang: str) -> tuple[str, list[str]]:
        """Replace source terms by placeholders. Return (masked_text, placeholder_keys)."""
        ...

    @abstractmethod
    def restore(self, text: str, placeholders: list[str]) -> str:
        """Restore placeholder tokens in translated text to their target terms."""
        ...
