"""
Cloud translator - supports multiple cloud translation APIs
豆包/阿里云/百度翻译
"""
from typing import AsyncGenerator
from aquila.domain import BaseTranslator
import asyncio
import httpx


# Language code mapping for MyMemory
LANG_MAP = {
    "zh": "zh-CN",
    "en": "en",
    "ja": "ja",
    "ko": "ko",
    "fr": "fr",
    "de": "de",
    "es": "es",
    "ru": "ru",
    "ar": "ar",
    "it": "it",
    "pt": "pt",
}


class CloudTranslator(BaseTranslator):
    """
    Cloud translator wrapper
    Supports multiple providers: mymemory, google, aliyun, baidu
    """

    def __init__(self, provider: str = "mymemory"):
        """
        Initialize cloud translator

        Args:
            provider: Translation service provider
                - "mymemory": MyMemory free API (default, no key needed)
                - "google": Google Translate
                - "aliyun": Alibaba Cloud (env AQUILA_ALIYUN_AK_ID/SECRET)
                - "baidu": Baidu Translate (env AQUILA_BAIDU_APPID/SECRET)
                - "doubao": Volcengine Ark (env AQUILA_DOUBAO_API_KEY)
        """
        self.provider = provider
        self._translator = None
        self._setup_provider()

    def _setup_provider(self):
        """Setup provider-specific configuration"""
        if self.provider == "google":
            try:
                from googletrans import Translator
                self._translator = Translator()
            except Exception as e:
                print(f"Failed to initialize Google Translate: {e}")
                self._translator = None

    async def translate(self, text: str, source_lang: str, target_lang: str) -> str:
        """
        Translate a single text
        
        Args:
            text: Text to translate
            source_lang: Source language code (e.g., "en", "zh")
            target_lang: Target language code (e.g., "en", "zh")
        
        Returns:
            Translated text
        """
        if not text.strip():
            return ""

        if self.provider == "mymemory":
            return await self._mymemory_translate(text, source_lang, target_lang)
        elif self.provider == "google":
            return await self._google_translate(text, source_lang, target_lang)
        elif self.provider == "aliyun":
            return await self._aliyun_translate(text, source_lang, target_lang)
        elif self.provider == "baidu":
            return await self._baidu_translate(text, source_lang, target_lang)
        elif self.provider == "doubao":
            return await self._doubao_translate(text, source_lang, target_lang)
        else:
            return text

    async def _mymemory_translate(self, text: str, source_lang: str, target_lang: str) -> str:
        """
        MyMemory free translation API
        Docs: https://mymemory.translated.net/doc/spec.php
        Rate limit: 1000 words/day (no key), unlimited with email
        """
        try:
            src = LANG_MAP.get(source_lang, source_lang)
            dest = LANG_MAP.get(target_lang, target_lang)
            
            lang_pair = f"{src}|{dest}"
            
            async with httpx.AsyncClient(timeout=10.0) as client:
                url = "https://api.mymemory.translated.net/get"
                params = {
                    "q": text,
                    "langpair": lang_pair
                }
                
                response = await client.get(url, params=params)
                data = response.json()
                
                if data.get("responseStatus") == 200:
                    return data.get("responseData", {}).get("translatedText", text)
                else:
                    print(f"MyMemory error: {data}")
                    return text
                    
        except Exception as e:
            print(f"MyMemory Translate error: {e}")
            return text

    async def _google_translate(self, text: str, source_lang: str, target_lang: str) -> str:
        """
        Google Translate API
        """
        if not self._translator:
            return text

        try:
            # Convert language codes
            src = LANG_MAP.get(source_lang, source_lang)
            dest = LANG_MAP.get(target_lang, target_lang)

            # Run in thread pool to avoid blocking
            loop = asyncio.get_event_loop()
            result = await loop.run_in_executor(
                None,
                lambda: self._translator.translate(text, src=src, dest=dest)
            )
            return result.text if result else text
        except Exception as e:
            print(f"Google Translate error: {e}")
            return text

    async def _aliyun_translate(self, text: str, source_lang: str, target_lang: str) -> str:
        """阿里机器翻译：有凭证走真实 API，否则降级 MyMemory（零配置可用）。"""
        try:
            from .cloud_providers import aliyun_translate
            return await aliyun_translate(text, source_lang, target_lang)
        except Exception as e:
            print(f"Aliyun 翻译不可用，降级 MyMemory: {e}")
            return await self._mymemory_translate(text, source_lang, target_lang)

    async def _baidu_translate(self, text: str, source_lang: str, target_lang: str) -> str:
        """百度翻译：有凭证走真实 API，否则降级 MyMemory（零配置可用）。"""
        try:
            from .cloud_providers import baidu_translate
            return await baidu_translate(text, source_lang, target_lang)
        except Exception as e:
            print(f"Baidu 翻译不可用，降级 MyMemory: {e}")
            return await self._mymemory_translate(text, source_lang, target_lang)

    async def _doubao_translate(self, text: str, source_lang: str, target_lang: str) -> str:
        """豆包（火山方舟）：有凭证走真实 API，否则降级 MyMemory。"""
        try:
            from .cloud_providers import doubao_translate
            return await doubao_translate(text, source_lang, target_lang)
        except Exception as e:
            print(f"Doubao 翻译不可用，降级 MyMemory: {e}")
            return await self._mymemory_translate(text, source_lang, target_lang)

    async def translate_stream(self, text_stream: AsyncGenerator[str, None],
                                source_lang: str, target_lang: str) -> AsyncGenerator[str, None]:
        """
        Stream translation - translate each text chunk as it arrives
        This enables real-time "speak while translating" experience
        """
        async for text_chunk in text_stream:
            if text_chunk.strip():
                translated = await self.translate(text_chunk, source_lang, target_lang)
                yield translated

    async def get_languages(self) -> list:
        """Get supported languages"""
        return [
            {"code": "zh", "name": "中文"},
            {"code": "en", "name": "English"},
            {"code": "ja", "name": "日本語"},
            {"code": "ko", "name": "한국어"},
            {"code": "fr", "name": "Français"},
            {"code": "de", "name": "Deutsch"},
            {"code": "es", "name": "Español"},
        ]