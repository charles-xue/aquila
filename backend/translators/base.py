"""
Base translator interface
"""
from abc import ABC, abstractmethod
from typing import AsyncGenerator


class BaseTranslator(ABC):
    """Translation engine base class"""

    @abstractmethod
    async def translate(self, text: str, source_lang: str, target_lang: str) -> str:
        """Translate a single text"""
        pass

    @abstractmethod
    async def translate_stream(self, text_stream: AsyncGenerator[str, None], 
                                source_lang: str, target_lang: str) -> AsyncGenerator[str, None]:
        """Stream translate - translate as text comes in"""
        pass

    @abstractmethod
    async def get_languages(self) -> list:
        """Get supported languages"""
        pass