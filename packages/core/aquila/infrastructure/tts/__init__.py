"""
TTS module - Multiple TTS providers support (infrastructure layer).

Providers:
  - webspeech  : browser-native, handled entirely client-side (no audio bytes)
  - edge       : Microsoft Edge Neural, free & keyless (borrowed from Sirius)
  - volcengine : Volcano/ByteDance TTS (appid + token)
  - aliyun     : Alibaba Cloud DashScope CosyVoice (Bearer API key + audio URL)
  - baidu      : Baidu TTS (OAuth access_token flow)
  - azure      : Microsoft Azure Speech (SSML + subscription key)

All cloud adapters take credentials per-request; TTSManager never mutates
shared global provider state, so concurrent requests cannot pollute each other.
"""
import base64
import inspect
import logging
from urllib.parse import urlparse

from aquila.domain import BaseTTS, escape_xml_text, infer_lang_from_voice
from aquila.domain.prosody import Prosody
from .cache import AudioCache, audio_cache_from_env
from .edge import EdgeTTS
from .local import SherpaOnnxTTS

logger = logging.getLogger(__name__)

# Distinguish "caller omitted cache" (use env-configured default) from
# "caller explicitly passed cache=None" (disable caching entirely).
_CACHE_UNSET = object()


class WebSpeechTTS(BaseTTS):
    """Browser's Web Speech API — no server audio, handled client-side."""

    async def synthesize(self, text: str, voice: str = "default") -> bytes:
        return b""

    async def get_voices(self) -> list:
        return [
            {"id": "default", "name": "默认", "lang": "zh-CN"},
        ]


class VolcengineTTS(BaseTTS):
    """Volcano/ByteDance TTS — HTTP single-shot synthesis, returns WAV."""

    def __init__(self, api_key: str = None, app_id: str = None, cluster: str = None):
        self.api_key = api_key
        self.app_id = app_id
        self.cluster = cluster or "volcano_tts"
        self.endpoint = "https://openspeech.bytedance.com/api/v1/tts"

    async def synthesize(self, text: str, voice: str = "zh-CN_Female_Shanshan") -> bytes:
        if not self.api_key or not self.app_id:
            logger.warning("Volcengine TTS: missing API Key or App ID")
            return b""
        try:
            import uuid
            import httpx

            headers = {
                "Authorization": f"Bearer;{self.api_key}",
                "Content-Type": "application/json",
            }
            payload = {
                "app": {
                    "appid": self.app_id,
                    "token": self.api_key,
                    "cluster": self.cluster,
                },
                "user": {"uid": "translate-demo"},
                "audio": {
                    "voice_type": voice,
                    "encoding": "wav",
                    "speed_ratio": 1.0,
                    "volume_ratio": 1.0,
                    "pitch_ratio": 1.0,
                },
                "request": {
                    "reqid": str(uuid.uuid4()),
                    "text": text,
                    "text_type": "plain",
                    "operation": "query",
                },
            }
            async with httpx.AsyncClient(timeout=30.0) as client:
                response = await client.post(self.endpoint, json=payload, headers=headers)
                if response.status_code == 200:
                    data = response.json()
                    if data.get("code") == 3000 and data.get("data"):
                        return base64.b64decode(data["data"])
                    logger.warning("Volcengine TTS error: %s %s", data.get("code"), data.get("message"))
                else:
                    logger.warning("Volcengine TTS HTTP %s", response.status_code)
            return b""
        except Exception as e:
            logger.exception("Volcengine TTS failed: %s", e)
            return b""

    async def get_voices(self) -> list:
        return [
            {"id": "zh-CN_Female_Shanshan", "name": "杉杉（女）", "lang": "zh-CN"},
            {"id": "zh-CN_Male_Sichuan", "name": "四川（男）", "lang": "zh-CN"},
            {"id": "zh-CN_Female_Yujing", "name": "雨静（女）", "lang": "zh-CN"},
            {"id": "zh-CN_Male_Yunyang", "name": "云扬（男）", "lang": "zh-CN"},
            {"id": "en-US_Female_Luna", "name": "Luna（女）", "lang": "en-US"},
            {"id": "en-US_Male_Andrew", "name": "Andrew（男）", "lang": "en-US"},
        ]


class AliyunTTS(BaseTTS):
    """Alibaba Cloud DashScope CosyVoice — JSON API returning an audio URL.

    Replaces the old placeholder that posted a hard-coded "token" to the NLS
    gateway. Same approach as Sirius: Bearer API key + model/voice params.
    """

    content_type = "audio/mpeg"
    endpoint = "https://dashscope.aliyuncs.com/api/v1/services/aigc/text2audio/synthesis"

    def __init__(self, api_key: str = None, model: str = None):
        self.api_key = api_key
        self.model = model or "cosyvoice-v3-flash"

    async def synthesize(self, text: str, voice: str = "longwan") -> bytes:
        if not self.api_key:
            logger.warning("Aliyun TTS: missing DashScope API key")
            return b""
        try:
            import httpx

            payload = {
                "model": self.model,
                "input": {"text": text},
                "parameters": {"voice": voice or "longwan", "format": "mp3"},
            }
            headers = {
                "Authorization": f"Bearer {self.api_key}",
                "Content-Type": "application/json",
            }
            async with httpx.AsyncClient(timeout=30.0) as client:
                response = await client.post(self.endpoint, json=payload, headers=headers)
                if response.status_code != 200:
                    logger.warning("Aliyun TTS HTTP %s: %s", response.status_code, response.text[:200])
                    return b""
                data = response.json()
                if data.get("code") not in (None, "", "Success"):
                    logger.warning("Aliyun TTS error: %s %s", data.get("code"), data.get("message"))
                    return b""
                audio_url = (data.get("output") or {}).get("audio_url")
                if not audio_url:
                    logger.warning("Aliyun TTS: response has no audio_url")
                    return b""
                parsed = urlparse(audio_url)
                if parsed.scheme not in ("http", "https"):
                    logger.warning("Aliyun TTS: invalid audio url scheme")
                    return b""
                audio_resp = await client.get(audio_url)
                if audio_resp.status_code == 200:
                    return audio_resp.content
                logger.warning("Aliyun TTS audio download HTTP %s", audio_resp.status_code)
            return b""
        except Exception as e:
            logger.exception("Aliyun TTS failed: %s", e)
            return b""

    async def get_voices(self) -> list:
        return [
            {"id": "longwan", "name": "龙湾（男 · 自然稳重，推荐）", "lang": "zh-CN"},
            {"id": "longxiaobai", "name": "龙小白（女 · 甜美清晰）", "lang": "zh-CN"},
            {"id": "longxiaochun", "name": "龙小春（女 · 温柔）", "lang": "zh-CN"},
            {"id": "longxiaoyuan", "name": "龙小元（女 · 知性）", "lang": "zh-CN"},
        ]


class BaiduTTS(BaseTTS):
    """Baidu TTS — OAuth access_token flow then text2audio (WAV)."""

    TOKEN_URL = "https://aip.baidubce.com/oauth/2.0/token"
    TTS_URL = "http://tsn.baidu.com/text2audio"

    def __init__(self, app_id: str = None, api_key: str = None, secret_key: str = None):
        self.app_id = app_id
        self.api_key = api_key
        self.secret_key = secret_key

    async def _get_token(self, client) -> str:
        params = {
            "grant_type": "client_credentials",
            "client_id": self.api_key,
            "client_secret": self.secret_key,
        }
        resp = await client.post(self.TOKEN_URL, params=params)
        if resp.status_code != 200:
            return ""
        return resp.json().get("access_token", "")

    async def synthesize(self, text: str, voice: str = "0") -> bytes:
        if not self.api_key or not self.secret_key:
            logger.warning("Baidu TTS: missing API Key or Secret Key")
            return b""
        try:
            import httpx

            async with httpx.AsyncClient(timeout=30.0) as client:
                token = await self._get_token(client)
                if not token:
                    logger.warning("Baidu TTS: failed to obtain access_token")
                    return b""
                payload = {
                    "tex": text,
                    "tok": token,
                    "cuid": "aquila-translate-demo",
                    "lan": "zh",
                    "ctp": 1,
                    "per": int(voice) if voice.isdigit() else 0,
                    "spd": 5,
                    "pit": 5,
                    "vol": 5,
                    "aue": 3,  # WAV
                }
                response = await client.post(self.TTS_URL, data=payload)
                content_type = response.headers.get("content-type", "")
                # On error Baidu returns JSON with an error code, not audio.
                if response.status_code == 200 and "json" not in content_type and len(response.content) > 100:
                    return response.content
                logger.warning("Baidu TTS error: %s", response.text[:200])
            return b""
        except Exception as e:
            logger.exception("Baidu TTS failed: %s", e)
            return b""

    async def get_voices(self) -> list:
        return [
            {"id": "0", "name": "度小美（女）", "lang": "zh-CN"},
            {"id": "1", "name": "度小宇（男）", "lang": "zh-CN"},
            {"id": "3", "name": "度米朵（女）", "lang": "zh-CN"},
            {"id": "4", "name": "度博文（男）", "lang": "zh-CN"},
            {"id": "5", "name": "度小童（女）", "lang": "zh-CN"},
        ]


class AzureTTS(BaseTTS):
    """Microsoft Azure Speech — SSML with XML escaping + per-voice lang."""

    content_type = "audio/mpeg"

    def __init__(self, subscription_key: str = None, region: str = "eastus"):
        self.subscription_key = subscription_key
        self.region = region or "eastus"

    async def synthesize(self, text: str, voice: str = "zh-CN-XiaoxiaoNeural") -> bytes:
        if not self.subscription_key:
            logger.warning("Azure TTS: missing subscription key")
            return b""
        voice = voice or "zh-CN-XiaoxiaoNeural"
        lang = infer_lang_from_voice(voice)
        try:
            import httpx

            token_url = f"https://{self.region}.api.cognitive.microsoft.com/sts/v1.0/issueToken"
            async with httpx.AsyncClient(timeout=30.0) as client:
                token_resp = await client.post(token_url, headers={"Ocp-Apim-Subscription-Key": self.subscription_key})
                if token_resp.status_code != 200:
                    logger.warning("Azure TTS token HTTP %s", token_resp.status_code)
                    return b""
                access_token = token_resp.text

                tts_url = f"https://{self.region}.tts.speech.microsoft.com/cognitiveservices/v1"
                headers = {
                    "Authorization": f"Bearer {access_token}",
                    "Content-Type": "application/ssml+xml",
                    "X-Microsoft-OutputFormat": "audio-24khz-160kbitrate-mono-mp3",
                }
                # Escape the spoken text and voice attribute; derive xml:lang
                # from the requested voice instead of hard-coding zh-CN.
                safe_text = escape_xml_text(text)
                safe_voice = escape_xml_text(voice)
                ssml = (
                    "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' "
                    f"xml:lang='{lang}'><voice name='{safe_voice}'>{safe_text}</voice></speak>"
                )
                response = await client.post(tts_url, headers=headers, content=ssml)
                if response.status_code == 200:
                    return response.content
                logger.warning("Azure TTS HTTP %s: %s", response.status_code, response.text[:200])
            return b""
        except Exception as e:
            logger.exception("Azure TTS failed: %s", e)
            return b""

    async def get_voices(self) -> list:
        return [
            {"id": "zh-CN-XiaoxiaoNeural", "name": "晓晓（女）", "lang": "zh-CN"},
            {"id": "zh-CN-YunxiNeural", "name": "云希（男）", "lang": "zh-CN"},
            {"id": "zh-CN-YunyangNeural", "name": "云扬（男）", "lang": "zh-CN"},
            {"id": "en-US-JennyNeural", "name": "Jenny（女）", "lang": "en-US"},
            {"id": "en-GB-SoniaNeural", "name": "Sonia（女 · 英式）", "lang": "en-GB"},
            {"id": "ja-JP-NanamiNeural", "name": "七海（女）", "lang": "ja-JP"},
            {"id": "th-TH-PremwadeeNeural", "name": "Premwadee（泰语女声）", "lang": "th-TH"},
        ]


class TTSManager:
    """TTS provider manager. Providers are built per-request from credentials."""

    def __init__(self, cache: AudioCache | None = _CACHE_UNSET):
        self.providers = {
            "webspeech": WebSpeechTTS(),
            "local": SherpaOnnxTTS(),
            "edge": EdgeTTS(),
            "volcengine": VolcengineTTS(),
            "aliyun": AliyunTTS(),
            "baidu": BaiduTTS(),
            "azure": AzureTTS(),
        }
        self.current_provider = "webspeech"
        # Explicit cache=None disables caching; omission uses the env-configured
        # cache. Kept optional so existing callers/tests are unaffected.
        self.cache = audio_cache_from_env() if cache is _CACHE_UNSET else cache

    def set_provider(self, provider_name: str):
        if provider_name in self.providers:
            self.current_provider = provider_name

    def _build_provider(self, name: str, credentials: dict) -> BaseTTS:
        credentials = credentials or {}
        if name == "edge":
            return self.providers["edge"]
        if name == "local":
            return self.providers["local"]
        if name == "volcengine":
            return VolcengineTTS(
                api_key=credentials.get("api_key"),
                app_id=credentials.get("app_id"),
                cluster=credentials.get("cluster"),
            )
        if name == "aliyun":
            return AliyunTTS(
                api_key=credentials.get("api_key") or credentials.get("access_key_id"),
                model=credentials.get("model"),
            )
        if name == "baidu":
            return BaiduTTS(
                app_id=credentials.get("app_id"),
                api_key=credentials.get("api_key"),
                secret_key=credentials.get("secret_key"),
            )
        if name == "azure":
            return AzureTTS(
                subscription_key=credentials.get("subscription_key"),
                region=credentials.get("region") or "eastus",
            )
        return self.providers.get(name)

    def content_type_for(self, name: str) -> str:
        provider = self.providers.get(name)
        return provider.content_type if provider else "audio/wav"

    async def synthesize(self, text: str, voice: str = "default",
                         credentials: dict = None,
                         provider_name: str = None,
                         prosody: Prosody = None) -> bytes:
        """Synthesize via the explicitly named provider; no global mutation.

        ``prosody`` (rate/volume/pitch) is only forwarded to providers whose
        synthesize() accepts it (currently Edge), so legacy cloud providers
        keep working unchanged. Audio is served from the content-addressed
        cache when available; use ``synthesize_with_status`` to learn whether
        a given result was a hit.
        """
        audio, _ = await self.synthesize_with_status(
            text, voice, credentials, provider_name, prosody
        )
        return audio

    async def synthesize_with_status(
        self, text: str, voice: str = "default",
        credentials: dict = None,
        provider_name: str = None,
        prosody: Prosody = None,
    ) -> tuple[bytes, str]:
        """Synthesize and report cache status: ``hit`` / ``miss`` / ``bypass``.

        ``bypass`` means caching does not apply (webspeech has no server audio,
        or an empty text was requested). Only real non-empty audio is cached.
        """
        name = provider_name or self.current_provider
        if name == "webspeech" or not (text or "").strip():
            return b"", "bypass"

        key = AudioCache.make_key(name, voice, text, prosody, credentials)
        if self.cache is not None:
            hit = await self.cache.get(key)
            if hit is not None:
                return hit, "hit"

        provider = self._build_provider(name, credentials)
        if not provider:
            return b"", "miss"
        accepts_prosody = "prosody" in inspect.signature(
            provider.synthesize
        ).parameters
        if accepts_prosody:
            audio = await provider.synthesize(text, voice, prosody=prosody)
        else:
            audio = await provider.synthesize(text, voice)
        if audio and self.cache is not None:
            await self.cache.set(key, audio)
        return audio, "miss"

    async def get_voices(self, provider_name: str = None) -> list:
        name = provider_name or self.current_provider
        provider = self._build_provider(name, None)
        if provider:
            return await provider.get_voices()
        return []

    async def get_all_voices(self) -> dict:
        result = {}
        for name, provider in self.providers.items():
            try:
                result[name] = await provider.get_voices()
            except Exception as e:
                logger.warning("get_voices failed for %s: %s", name, e)
                result[name] = []
        return result


# Global TTS manager (stateless per request)
tts_manager = TTSManager()
