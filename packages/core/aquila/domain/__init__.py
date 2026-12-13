"""Aquila domain layer - abstractions and ports."""
from .translator import BaseTranslator
from .tts import BaseTTS, escape_xml_text, infer_lang_from_voice
from .storage import HistoryStore, GlossaryStore, SessionStore
from .stream_segmenter import AudioFrame, Utterance, StreamSegmenter
from .stable_prefix import StablePrefixEmitter, Commit
from .wake_word import WakeWordDetector, WakeEvent
from .device_intent import parse_intent, parse_intents, Intent
from .wait_k import WaitKPolicy, ChunkDecision, compare_wait_k
from .langdetect import detect_language, resolve_source_lang
from .summarize import build_summary_prompt, parse_summary, extractive_summary
from .dialogue import (
    DialogueMemory, build_system_prompt, normalize_reply,
    MAX_REPLY_CHARS, MAX_HISTORY_TURNS,
)

__all__ = [
    "BaseTranslator", "BaseTTS", "escape_xml_text", "infer_lang_from_voice",
    "HistoryStore", "GlossaryStore", "SessionStore",
    "AudioFrame", "Utterance", "StreamSegmenter",
    "StablePrefixEmitter", "Commit",
    "WakeWordDetector", "WakeEvent",
    "parse_intent", "parse_intents", "Intent",
    "WaitKPolicy", "ChunkDecision", "compare_wait_k",
    "detect_language", "resolve_source_lang",
    "build_summary_prompt", "parse_summary", "extractive_summary",
    "DialogueMemory", "build_system_prompt", "normalize_reply",
    "MAX_REPLY_CHARS", "MAX_HISTORY_TURNS",
]
