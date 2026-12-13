"""Aquila domain layer - abstractions and ports."""
from .translator import BaseTranslator
from .tts import BaseTTS

__all__ = ["BaseTranslator", "BaseTTS"]
