"""IndicTrans2 machine-translation wrapper.

Supports:
  - batch mode: translate a list of complete sentences
  - streaming mode: re-translate growing partial transcripts (for live pipeline)

Uses HuggingFace `ai4bharat/indictrans2-*` models when available, with a
lightweight mock translator for offline tests and CI.
"""

from __future__ import annotations

import logging
import re
import time
from dataclasses import dataclass, field
from typing import Dict, List, Optional, Sequence

logger = logging.getLogger(__name__)

# Common IndicTrans2 language codes (Flores-200 style)
LANG_CODES = {
    "en": "eng_Latn",
    "hi": "hin_Deva",
    "bn": "ben_Beng",
    "ta": "tam_Taml",
    "te": "tel_Telu",
    "mr": "mar_Deva",
    "gu": "guj_Gujr",
    "kn": "kan_Knda",
    "ml": "mal_Mlym",
    "pa": "pan_Guru",
    "or": "ory_Orya",
    "as": "asm_Beng",
    "ur": "urd_Arab",
}


def normalize_lang(code: str) -> str:
    """Map short codes (hi, en) to IndicTrans2 / Flores codes."""
    if "_" in code:
        return code
    return LANG_CODES.get(code.lower(), code)


@dataclass
class TranslationResult:
    source_text: str
    translated_text: str
    src_lang: str
    tgt_lang: str
    latency_ms: float
    is_partial: bool = False
    created_at: float = field(default_factory=time.perf_counter)

    def to_latency_row(self) -> dict:
        return {
            "hop": "mt",
            "latency_ms": round(self.latency_ms, 2),
            "src_lang": self.src_lang,
            "tgt_lang": self.tgt_lang,
            "src_len": len(self.source_text),
            "tgt_len": len(self.translated_text),
            "is_partial": self.is_partial,
        }


# Minimal mock lexicon for offline demos (English → Hindi-ish placeholders)
_MOCK_LEXICON: Dict[str, Dict[str, str]] = {
    "hin_Deva": {
        "hello": "नमस्ते",
        "hi": "नमस्ते",
        "good morning": "सुप्रभात",
        "thank you": "धन्यवाद",
        "how are you": "आप कैसे हैं",
        "my name is": "मेरा नाम है",
        "yes": "हाँ",
        "no": "नहीं",
        "please": "कृपया",
        "sorry": "माफ़ कीजिए",
        "goodbye": "अलविदा",
        "welcome": "स्वागत है",
        "what is your name": "आपका नाम क्या है",
        "i am fine": "मैं ठीक हूँ",
        "help": "मदद",
        "water": "पानी",
        "food": "खाना",
    },
    "tam_Taml": {
        "hello": "வணக்கம்",
        "hi": "வணக்கம்",
        "thank you": "நன்றி",
        "how are you": "நீங்கள் எப்படி இருக்கிறீர்கள்",
        "goodbye": "பிரியாவிடை",
        "yes": "ஆம்",
        "no": "இல்லை",
    },
    "ben_Beng": {
        "hello": "নমস্কার",
        "thank you": "ধন্যবাদ",
        "how are you": "আপনি কেমন আছেন",
    },
}


class MockTranslator:
    """Rule-based mock for offline / CI without downloading 1B weights."""

    def translate(
        self,
        texts: Sequence[str],
        src_lang: str,
        tgt_lang: str,
    ) -> List[str]:
        src_lang = normalize_lang(src_lang)
        tgt_lang = normalize_lang(tgt_lang)
        lexicon = _MOCK_LEXICON.get(tgt_lang, {})
        out: List[str] = []
        for text in texts:
            lower = text.lower().strip()
            # Strip mock ASR markers
            lower = re.sub(r"\[mock transcript.*?\]", "hello thank you", lower)
            translated = lower
            # Longest-phrase-first substitution
            for phrase in sorted(lexicon.keys(), key=len, reverse=True):
                if phrase in translated:
                    translated = translated.replace(phrase, lexicon[phrase])
            if translated == lower:
                # No match — wrap so demos still show "translation happened"
                translated = f"[{tgt_lang}] {text}"
            out.append(translated)
        return out


class IndicTrans2:
    """IndicTrans2 MT engine with batch + streaming modes."""

    def __init__(
        self,
        model_name: str = "ai4bharat/indictrans2-en-indic-1B",
        device: str = "auto",
        src_lang: str = "eng_Latn",
        tgt_lang: str = "hin_Deva",
        max_length: int = 256,
        mock: bool = False,
    ) -> None:
        self.model_name = model_name
        self.src_lang = normalize_lang(src_lang)
        self.tgt_lang = normalize_lang(tgt_lang)
        self.max_length = max_length
        self.mock = mock or model_name in ("mock", "none", "")
        self._model = None
        self._tokenizer = None
        self._pipeline = None
        # Streaming state: last emitted translation per stream key
        self._partial_cache: Dict[str, str] = {}

        if self.mock:
            self._backend = MockTranslator()
            logger.info("IndicTrans2 running in mock mode")
            return

        self.device = self._resolve_device(device)
        self._load()

    @staticmethod
    def _resolve_device(device: str) -> str:
        if device != "auto":
            return device
        try:
            import torch

            return "cuda" if torch.cuda.is_available() else "cpu"
        except ImportError:
            return "cpu"

    @property
    def is_opus(self) -> bool:
        name = (self.model_name or "").lower()
        return "opus-mt" in name or "helsinki-nlp" in name

    @property
    def is_indictrans(self) -> bool:
        return "indictrans" in (self.model_name or "").lower()

    def _load(self) -> None:
        try:
            import torch
            from transformers import AutoModelForSeq2SeqLM, AutoTokenizer

            logger.info("Loading MT model=%s device=%s", self.model_name, self.device)
            t0 = time.perf_counter()
            # OPUS models need sacremoses sometimes; trust_remote only for IndicTrans2
            tok_kwargs = {}
            model_kwargs = {}
            if self.is_indictrans:
                tok_kwargs["trust_remote_code"] = True
                model_kwargs["trust_remote_code"] = True
            self._tokenizer = AutoTokenizer.from_pretrained(self.model_name, **tok_kwargs)
            self._model = AutoModelForSeq2SeqLM.from_pretrained(self.model_name, **model_kwargs)
            self._model.to(self.device)
            self._model.eval()
            logger.info(
                "MT model loaded in %.1f ms (opus=%s indictrans=%s)",
                (time.perf_counter() - t0) * 1000,
                self.is_opus,
                self.is_indictrans,
            )
            self._backend = None
        except Exception as exc:
            logger.warning(
                "Failed to load MT model %s (%s); falling back to mock translator",
                self.model_name,
                exc,
            )
            self.mock = True
            self._backend = MockTranslator()

    def _format_inputs(self, texts: Sequence[str], src_lang: str, tgt_lang: str) -> List[str]:
        """Format strings for the active backend (IndicTrans2 tags vs plain OPUS)."""
        formatted = []
        for t in texts:
            t = t.strip()
            if not t:
                formatted.append(t)
                continue
            if self.is_opus or not self.is_indictrans:
                # Helsinki OPUS and most Marian models take plain text
                formatted.append(t)
            elif t.startswith(src_lang) or t.startswith("<"):
                formatted.append(t)
            else:
                formatted.append(f"{src_lang} {tgt_lang} {t}")
        return formatted

    def translate_batch(
        self,
        texts: Sequence[str],
        src_lang: Optional[str] = None,
        tgt_lang: Optional[str] = None,
    ) -> List[TranslationResult]:
        """Batch translate a list of complete sentences."""
        src = normalize_lang(src_lang or self.src_lang)
        tgt = normalize_lang(tgt_lang or self.tgt_lang)
        texts = [t.strip() for t in texts]
        non_empty_idx = [i for i, t in enumerate(texts) if t]
        results: List[Optional[TranslationResult]] = [None] * len(texts)

        if not non_empty_idx:
            return [
                TranslationResult(
                    source_text=t,
                    translated_text="",
                    src_lang=src,
                    tgt_lang=tgt,
                    latency_ms=0.0,
                )
                for t in texts
            ]

        batch = [texts[i] for i in non_empty_idx]
        t0 = time.perf_counter()

        if self.mock or self._backend is not None:
            translated = self._backend.translate(batch, src, tgt)
        else:
            translated = self._hf_generate(batch, src, tgt)

        latency_ms = (time.perf_counter() - t0) * 1000
        per_item = latency_ms / max(len(batch), 1)

        for i, text, out in zip(non_empty_idx, batch, translated):
            results[i] = TranslationResult(
                source_text=text,
                translated_text=out,
                src_lang=src,
                tgt_lang=tgt,
                latency_ms=per_item,
                is_partial=False,
            )
        for i, t in enumerate(texts):
            if results[i] is None:
                results[i] = TranslationResult(
                    source_text=t,
                    translated_text="",
                    src_lang=src,
                    tgt_lang=tgt,
                    latency_ms=0.0,
                )
        return results  # type: ignore[return-value]

    def _hf_generate(self, texts: Sequence[str], src_lang: str, tgt_lang: str) -> List[str]:
        import torch

        assert self._model is not None and self._tokenizer is not None
        formatted = self._format_inputs(texts, src_lang, tgt_lang)
        inputs = self._tokenizer(
            formatted,
            return_tensors="pt",
            padding=True,
            truncation=True,
            max_length=self.max_length,
        )
        inputs = {k: v.to(self.device) for k, v in inputs.items()}

        gen_kwargs = {
            "max_length": self.max_length,
            "num_beams": 4 if self.is_opus else 5,
            "num_return_sequences": 1,
        }
        # Some IndicTrans2 tokenizers expose forced BOS for target lang
        if self.is_indictrans and hasattr(self._tokenizer, "lang_code_to_id"):
            lang_id = self._tokenizer.lang_code_to_id.get(tgt_lang)
            if lang_id is not None:
                gen_kwargs["forced_bos_token_id"] = lang_id

        with torch.no_grad():
            outputs = self._model.generate(**inputs, **gen_kwargs)
        decoded = self._tokenizer.batch_decode(
            outputs, skip_special_tokens=True, clean_up_tokenization_spaces=True
        )
        return [d.strip() for d in decoded]

    def translate(
        self,
        text: str,
        src_lang: Optional[str] = None,
        tgt_lang: Optional[str] = None,
    ) -> TranslationResult:
        return self.translate_batch([text], src_lang=src_lang, tgt_lang=tgt_lang)[0]

    def translate_partial(
        self,
        text: str,
        stream_key: str = "default",
        src_lang: Optional[str] = None,
        tgt_lang: Optional[str] = None,
    ) -> TranslationResult:
        """Streaming mode: translate a growing partial transcript.

        Re-translates the full partial each call (standard cascade S2ST
        approach). Caches last output so callers can skip TTS if unchanged.
        """
        result = self.translate(text, src_lang=src_lang, tgt_lang=tgt_lang)
        result.is_partial = True
        prev = self._partial_cache.get(stream_key)
        self._partial_cache[stream_key] = result.translated_text
        # Annotate whether text changed (useful for TTS gate)
        if prev is not None and prev == result.translated_text:
            logger.debug("Partial translation unchanged for key=%s", stream_key)
        return result

    def clear_partial(self, stream_key: str = "default") -> None:
        self._partial_cache.pop(stream_key, None)

    def translate_streaming(
        self,
        partials: Sequence[str],
        src_lang: Optional[str] = None,
        tgt_lang: Optional[str] = None,
        stream_key: str = "default",
    ) -> List[TranslationResult]:
        """Translate a sequence of growing partials (eval / bench helper)."""
        out: List[TranslationResult] = []
        for p in partials:
            out.append(
                self.translate_partial(
                    p, stream_key=stream_key, src_lang=src_lang, tgt_lang=tgt_lang
                )
            )
        self.clear_partial(stream_key)
        return out
