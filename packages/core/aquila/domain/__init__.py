"""Aquila domain layer - abstractions and ports."""
from .translator import BaseTranslator
from .tts import BaseTTS, escape_xml_text, infer_lang_from_voice
from .storage import HistoryStore, GlossaryStore, SessionStore
from .stream_segmenter import AudioFrame, Utterance, StreamSegmenter
from .stable_prefix import StablePrefixEmitter, Commit

__all__ = [
    "BaseTranslator", "BaseTTS", "escape_xml_text", "infer_lang_from_voice",
    "HistoryStore", "GlossaryStore", "SessionStore",
    "AudioFrame", "Utterance", "StreamSegmenter",
    "StablePrefixEmitter", "Commit",
]
