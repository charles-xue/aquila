"""
Offline translator - uses local translation models
Argos Translate (OpenNMT-based)
"""
from typing import AsyncGenerator
from aquila.domain import BaseTranslator
import asyncio


class OfflineTranslator(BaseTranslator):
    """
    Offline translator using Argos Translate
    Supports offline, privacy-preserving translation
    """

    def __init__(self):
        """Initialize offline translator"""
        self._initialized = False
        self._installed_languages = {}

    async def initialize(self):
        """Initialize Argos Translate and download language packs"""
        if self._initialized:
            return

        try:
            import argostranslate.package
            import argostranslate.translate

            # Update package index
            argostranslate.package.update_package_index()

            # Get available packages
            available_packages = argostranslate.package.get_available_packages()

            # Auto-install English <-> Chinese for demo
            lang_pairs = [
                ("en", "zh"),
                ("zh", "en"),
            ]

            for from_code, to_code in lang_pairs:
                # Try to find and install the package
                package_to_install = None
                for pkg in available_packages:
                    if pkg.from_code == from_code and pkg.to_code == to_code:
                        package_to_install = pkg
                        break

                if package_to_install:
                    try:
                        argostranslate.package.install_from_path(package_to_install.download())
                        self._installed_languages[f"{from_code}_{to_code}"] = True
                        print(f"Installed: {from_code} -> {to_code}")
                    except Exception as e:
                        print(f"Could not install {from_code}->{to_code}: {e}")

            self._initialized = True

        except ImportError:
            print("Argos Translate not installed. Run: pip install argostranslate")
            self._initialized = True  # Allow mock mode

    async def translate(self, text: str, source_lang: str, target_lang: str) -> str:
        """
        Translate text using offline Argos Translate

        Args:
            text: Text to translate
            source_lang: Source language code
            target_lang: Target language code
        
        Returns:
            Translated text
        """
        await self.initialize()

        # Try Argos Translate first
        try:
            import argostranslate.translate

            # Map language codes
            lang_map = {"zh": "Chinese", "en": "English", "ja": "Japanese"}

            source = lang_map.get(source_lang, source_lang)
            target = lang_map.get(target_lang, target_lang)

            # Get translation
            translated = argostranslate.translate.translate(text, source, target)
            return translated

        except Exception as e:
            print(f"Argos Translate error: {e}")
            # Fallback to mock
            return f"[OFFLINE] {text}"

    async def translate_stream(self, text_stream: AsyncGenerator[str, None],
                                source_lang: str, target_lang: str) -> AsyncGenerator[str, None]:
        """
        Stream translation using offline models
        Translates each chunk as it arrives
        """
        async for text_chunk in text_stream:
            if text_chunk.strip():
                translated = await self.translate(text_chunk, source_lang, target_lang)
                yield translated

    async def get_languages(self) -> list:
        """Get available languages"""
        await self.initialize()
        return [
            {"code": "zh", "name": "中文 (离线)"},
            {"code": "en", "name": "English (离线)"},
        ]