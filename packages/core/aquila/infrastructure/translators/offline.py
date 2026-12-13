"""
Offline translator - Argos Translate (OpenNMT-based) local models.

The original initialize() called update_package_index() and downloaded
100-200MB models synchronously inside an async function, freezing the whole
event loop. All blocking work now runs in worker threads via asyncio.to_thread,
and initialization can be started in the background with queryable progress.
"""
import asyncio
import logging
from typing import AsyncGenerator

from aquila.domain import BaseTranslator

logger = logging.getLogger(__name__)

LANG_MAP = {"zh": "Chinese", "en": "English", "ja": "Japanese", "ko": "Korean", "th": "Thai"}


class OfflineTranslator(BaseTranslator):
    """Offline translation with non-blocking, background-capable init."""

    def __init__(self):
        self._initialized = False
        self._installed_languages = {}
        self._init_task = None
        self._status = "idle"  # idle | initializing | ready | error | unavailable
        self._progress = "not started"

    def status(self) -> dict:
        """Snapshot of initialization state for the /offline/status endpoint."""
        return {
            "status": self._status,
            "initialized": self._initialized,
            "progress": self._progress,
            "installed": dict(self._installed_languages),
        }

    def start_background_init(self) -> bool:
        """Kick off initialization in the background (no event-loop blocking)."""
        if self._init_task and not self._init_task.done():
            return False
        try:
            loop = asyncio.get_running_loop()
        except RuntimeError:
            return False
        self._init_task = loop.create_task(self.initialize())
        return True

    def _init_blocking(self) -> dict:
        """Synchronous Argos setup — MUST be run inside a worker thread."""
        import argostranslate.package  # noqa: F401

        argostranslate.package.update_package_index()
        available = argostranslate.package.get_available_packages()
        installed = {}
        for from_code, to_code in (("en", "zh"), ("zh", "en")):
            pkg = next(
                (p for p in available if p.from_code == from_code and p.to_code == to_code),
                None,
            )
            if pkg is None:
                continue
            try:
                argostranslate.package.install_from_path(pkg.download())
                installed[f"{from_code}_{to_code}"] = True
            except Exception as e:
                logger.warning("Could not install %s->%s: %s", from_code, to_code, e)
        return installed

    async def initialize(self):
        """Initialize Argos Translate without blocking the event loop."""
        if self._initialized:
            return
        if self._init_task and asyncio.current_task() is not self._init_task and not self._init_task.done():
            await self._init_task
            return

        self._status = "initializing"
        self._progress = "checking argostranslate"
        try:
            try:
                import argostranslate  # noqa: F401
            except ImportError:
                self._status = "unavailable"
                self._progress = "argostranslate not installed; using mock mode"
                logger.warning("Argos Translate not installed. Run: pip install argostranslate")
                self._initialized = True
                return

            self._progress = "updating package index and downloading models"
            installed = await asyncio.to_thread(self._init_blocking)
            self._installed_languages.update(installed)
            self._initialized = True
            self._status = "ready"
            self._progress = "ready"
        except Exception as e:
            self._status = "error"
            self._progress = f"initialization failed: {e}"
            logger.exception("Offline initialization failed: %s", e)
            # Allow mock mode so the server keeps serving.
            self._initialized = True

    async def translate(self, text: str, source_lang: str, target_lang: str) -> str:
        if not text or not text.strip():
            return ""
        # If not ready yet, start init in the background but do NOT block on the
        # (possibly minutes-long) model download — serve mock output meanwhile.
        if not self._initialized:
            self.start_background_init()
            return f"[OFFLINE] {text}"

        try:
            import argostranslate.translate

            source = LANG_MAP.get(source_lang, source_lang)
            target = LANG_MAP.get(target_lang, target_lang)
            # The actual translation is CPU-bound; keep it off the event loop.
            translated = await asyncio.to_thread(
                argostranslate.translate.translate, text, source, target
            )
            return translated
        except Exception as e:
            logger.warning("Argos Translate error: %s", e)
            return f"[OFFLINE] {text}"

    async def translate_stream(self, text_stream: AsyncGenerator[str, None],
                               source_lang: str, target_lang: str) -> AsyncGenerator[str, None]:
        async for text_chunk in text_stream:
            if text_chunk.strip():
                yield await self.translate(text_chunk, source_lang, target_lang)

    async def get_languages(self) -> list:
        return [
            {"code": "zh", "name": "中文 (离线)"},
            {"code": "en", "name": "English (离线)"},
        ]
