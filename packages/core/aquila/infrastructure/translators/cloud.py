"""
Cloud translator - supports multiple cloud translation APIs.
 Providers: mymemory (keyless default), google, aliyun, baidu, doubao.

Connection reuse lives here (one httpx.AsyncClient per event loop); caching,
retry and concurrency limiting live in the ResilientTranslator decorator so
there is exactly ONE cache layer — glossary invalidation can then clear it
without stale entries surviving in a second cache.
"""
import asyncio
import logging
from typing import AsyncGenerator

import httpx

from aquila.domain import BaseTranslator

logger = logging.getLogger(__name__)

# Language code mapping for MyMemory
LANG_MAP = {
    "zh": "zh-CN", "en": "en", "ja": "ja", "ko": "ko", "th": "th", "fr": "fr",
    "de": "de", "es": "es", "ru": "ru", "ar": "ar", "it": "it", "pt": "pt",
}


class CloudTranslator(BaseTranslator):
    """Cloud translator wrapper with per-loop HTTP connection reuse."""

    def __init__(self, provider: str = "mymemory"):
        self.provider = provider
        self._translator = None
        self._client = None
        self._client_loop = None
        self._setup_provider()

    def _setup_provider(self):
        if self.provider == "google":
            try:
                from googletrans import Translator
                self._translator = Translator()
            except Exception as e:
                logger.warning("Failed to initialize Google Translate: %s", e)
                self._translator = None

    def _get_client(self) -> httpx.AsyncClient:
        """Reuse one AsyncClient per event loop (recreated if the loop changes)."""
        loop = asyncio.get_running_loop()
        if self._client is None or self._client_loop is not loop or self._client.is_closed:
            self._client = httpx.AsyncClient(timeout=10.0)
            self._client_loop = loop
        return self._client

    async def aclose(self):
        """Close the shared client (call on app shutdown)."""
        if self._client is not None and not self._client.is_closed:
            await self._client.aclose()
        self._client = None
        self._client_loop = None

    async def translate(self, text: str, source_lang: str, target_lang: str) -> str:
        if not text.strip():
            return ""

        # Resolve ``auto`` to a concrete code once, so every provider receives
        # a valid language pair (MyMemory would otherwise see ``auto|zh-CN``).
        from aquila.domain import resolve_source_lang
        source_lang = resolve_source_lang(source_lang, text)

        if self.provider == "mymemory":
            result = await self._mymemory_translate(text, source_lang, target_lang)
        elif self.provider == "google":
            result = await self._google_translate(text, source_lang, target_lang)
        elif self.provider == "aliyun":
            result = await self._aliyun_translate(text, source_lang, target_lang)
        elif self.provider == "baidu":
            result = await self._baidu_translate(text, source_lang, target_lang)
        elif self.provider == "doubao":
            result = await self._doubao_translate(text, source_lang, target_lang)
        else:
            result = text
        return result

    async def _mymemory_translate(self, text: str, source_lang: str, target_lang: str) -> str:
        """MyMemory free API (1000 words/day keyless)."""
        try:
            src = LANG_MAP.get(source_lang, source_lang)
            dest = LANG_MAP.get(target_lang, target_lang)
            response = await self._get_client().get(
                "https://api.mymemory.translated.net/get",
                params={"q": text, "langpair": f"{src}|{dest}"},
            )
            data = response.json()
            if data.get("responseStatus") == 200:
                return data.get("responseData", {}).get("translatedText", text)
            logger.warning("MyMemory error: %s", data)
            return text
        except Exception as e:
            logger.warning("MyMemory Translate error: %s", e)
            return text

    async def _google_translate(self, text: str, source_lang: str, target_lang: str) -> str:
        if not self._translator:
            return text
        try:
            src = LANG_MAP.get(source_lang, source_lang)
            dest = LANG_MAP.get(target_lang, target_lang)
            loop = asyncio.get_running_loop()
            result = await loop.run_in_executor(
                None, lambda: self._translator.translate(text, src=src, dest=dest)
            )
            return result.text if result else text
        except Exception as e:
            logger.warning("Google Translate error: %s", e)
            return text

    async def _aliyun_translate(self, text: str, source_lang: str, target_lang: str) -> str:
        """Real Alibaba API when configured, else fall back to keyless MyMemory."""
        try:
            from .cloud_providers import aliyun_translate
            return await aliyun_translate(text, source_lang, target_lang)
        except Exception as e:
            logger.warning("Aliyun unavailable, falling back to MyMemory: %s", e)
            return await self._mymemory_translate(text, source_lang, target_lang)

    async def _baidu_translate(self, text: str, source_lang: str, target_lang: str) -> str:
        try:
            from .cloud_providers import baidu_translate
            return await baidu_translate(text, source_lang, target_lang)
        except Exception as e:
            logger.warning("Baidu unavailable, falling back to MyMemory: %s", e)
            return await self._mymemory_translate(text, source_lang, target_lang)

    async def _doubao_translate(self, text: str, source_lang: str, target_lang: str) -> str:
        try:
            from .cloud_providers import doubao_translate
            return await doubao_translate(text, source_lang, target_lang)
        except Exception as e:
            logger.warning("Doubao unavailable, falling back to MyMemory: %s", e)
            return await self._mymemory_translate(text, source_lang, target_lang)

    async def translate_stream(self, text_stream: AsyncGenerator[str, None],
                               source_lang: str, target_lang: str) -> AsyncGenerator[str, None]:
        async for text_chunk in text_stream:
            if text_chunk.strip():
                yield await self.translate(text_chunk, source_lang, target_lang)

    async def get_languages(self) -> list:
        return [
            {"code": "zh", "name": "中文"},
            {"code": "en", "name": "English"},
            {"code": "ja", "name": "日本語"},
            {"code": "ko", "name": "한국어"},
            {"code": "th", "name": "ไทย (泰语)"},
            {"code": "fr", "name": "Français"},
            {"code": "de", "name": "Deutsch"},
            {"code": "es", "name": "Español"},
        ]
