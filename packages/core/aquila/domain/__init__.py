"""Aquila domain layer - abstractions and ports."""
from .translator import BaseTranslator
from .tts import BaseTTS, escape_xml_text, infer_lang_from_voice
from .storage import HistoryStore, GlossaryStore, SessionStore
from .stream_segmenter import AudioFrame, Utterance, StreamSegmenter
from .stable_prefix import StablePrefixEmitter, Commit
from .wake_word import WakeWordDetector, WakeEvent
from .langdetect import detect_language, resolve_source_lang
from .summarize import build_summary_prompt, parse_summary, extractive_summary

__all__ = [
    "BaseTranslator", "BaseTTS", "escape_xml_text", "infer_lang_from_voice",
    "HistoryStore", "GlossaryStore", "SessionStore",
    "AudioFrame", "Utterance", "StreamSegmenter",
    "StablePrefixEmitter", "Commit",
    "WakeWordDetector", "WakeEvent",
    "detect_language", "resolve_source_lang",
    "build_summary_prompt", "parse_summary", "extractive_summary",
]
