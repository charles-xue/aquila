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

    def get(self, entry_id: int) -> dict | None:
        """Return one history row by id, or None. Optional for older stores."""
        raise NotImplementedError

    def update_translated(self, entry_id: int, translated: str) -> bool:
        """Overwrite a history row's translation (user correction loop)."""
        raise NotImplementedError


class SessionStore(ABC):
    """Port for persisting completed interpreting sessions (room transcripts).

    Rooms live in memory while a conference is active; once it ends the full
    bilingual transcript is handed to this store so it survives a restart.
    """

    @abstractmethod
    def save(
        self,
        room_id: str,
        transcript: list[dict],
        participants: list[dict] | None = None,
    ) -> dict:
        ...

    @abstractmethod
    def list(self, limit: int = 50, offset: int = 0) -> list[dict]:
        ...

    @abstractmethod
    def get(self, session_id: int) -> dict | None:
        ...

    @abstractmethod
    def delete(self, session_id: int) -> bool:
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
