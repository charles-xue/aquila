"""Translator adapters (infrastructure layer)."""
from aquila.domain import BaseTranslator
from .cloud import CloudTranslator
from .offline import OfflineTranslator

__all__ = ["BaseTranslator", "CloudTranslator", "OfflineTranslator"]
