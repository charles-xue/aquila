"""
TTS module - Multiple TTS providers support
"""
from abc import ABC, abstractmethod
from typing import Optional
import asyncio
import base64


class BaseTTS(ABC):
    """TTS base class"""

    @abstractmethod
    async def synthesize(self, text: str, voice: str = "default") -> bytes:
        """
        Synthesize speech from text
        
        Args:
            text: Text to synthesize
            voice: Voice ID
        
        Returns:
            Audio data ( WAV format)
        """
        pass

    @abstractmethod
    async def get_voices(self) -> list:
        """Get available voices"""
        pass


class WebSpeechTTS(BaseTTS):
    """Browser's Web Speech API - no API key needed"""
    
    async def synthesize(self, text: str, voice: str = "default") -> bytes:
        # This will be handled by frontend
        # Return a placeholder - frontend uses Web Speech API directly
        return b""

    async def get_voices(self) -> list:
        return [
            {"id": "default", "name": "默认", "lang": "zh-CN"},
            {"id": "zh-CN-XiaoxiaoNeural", "name": "晓晓", "lang": "zh-CN"},
            {"id": "zh-CN-YunxiNeural", "name": "云希", "lang": "zh-CN"},
            {"id": "en-US-JennyNeural", "name": "Jenny", "lang": "en-US"},
        ]


class VolcengineTTS(BaseTTS):
    """火山引擎 TTS (豆包 TTS) - ByteDance 语音合成"""

    def __init__(self, api_key: str = None, app_id: str = None):
        # api_key: 火山引擎 access token (页面上的 "API Key")
        # app_id:  火山引擎 App ID
        self.api_key = api_key
        self.app_id = app_id
        self.endpoint = "https://openspeech.bytedance.com/api/v1/tts"
        self.cluster = "volcano_tts"

    async def synthesize(self, text: str, voice: str = "zh-CN_Female_Shanshan") -> bytes:
        """火山引擎 TTS 合成（HTTP 单次合成，返回 WAV）"""
        if not self.api_key or not self.app_id:
            print("Volcengine TTS: 缺少 API Key 或 App ID")
            return b""

        try:
            import httpx
            import uuid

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
                    # code == 3000 表示合成成功，data 为 base64 音频
                    if data.get("code") == 3000:
                        audio_base64 = data.get("data", "")
                        if audio_base64:
                            return base64.b64decode(audio_base64)
                    else:
                        print(f"Volcengine TTS error: {data.get('code')} {data.get('message')}")
                else:
                    print(f"Volcengine TTS HTTP error: {response.status_code}")

            return b""

        except Exception as e:
            print(f"Volcengine TTS error: {e}")
            return b""

    async def get_voices(self) -> list:
        return [
            {"id": "zh-CN_Female_Shanshan", "name": "杉杉（女）", "lang": "zh-CN"},
            {"id": "zh-CN_Male_Sichuan", "name": "四川（男）", "lang": "zh-CN"},
            {"id": "zh-CN_Female_Yujing", "name": "雨静（女）", "lang": "zh-CN"},
            {"id": "zh-CN_Male_Yunyang", "name": "云扬（男）", "lang": "zh-CN"},
            {"id": "en-US_Female_Luna", "name": "Luna（女）", "lang": "en-US"},
            {"id": "en-US_Male_Andrew", "name": "Andrew（男）", "lang": "en-US"},
            {"id": "ja-JP_Female_Misaki", "name": "Misaki（女）", "lang": "ja-JP"},
            {"id": "ko-KR_Female_Soyeon", "name": "Soyeon（女）", "lang": "ko-KR"},
        ]


class AliyunTTS(BaseTTS):
    """阿里云 TTS"""
    
    def __init__(self, access_key_id: str = None, access_key_secret: str = None):
        self.access_key_id = access_key_id or "your-access-key-id"
        self.access_key_secret = access_key_secret or "your-access-key-secret"
        self.endpoint = "https://nls-gateway-cn-shanghai.aliyuncs.com/stream/v1/tts"
        
    async def synthesize(self, text: str, voice: str = "xiaoyun") -> bytes:
        """阿里云 TTS 合成"""
        try:
            import httpx
            
            # 阿里云 TTS 需要签名等复杂流程，这里简化处理
            # 实际需要使用阿里云 SDK
            headers = {
                "Content-Type": "application/json"
            }
            
            payload = {
                "appkey": "appkey",
                "text": text,
                "token": "token",
                "voice": voice,
                "format": "wav",
                "sample_rate": 24000,
                "speech_rate": 0,
                "pitch_rate": 0
            }
            
            async with httpx.AsyncClient(timeout=30.0) as client:
                response = await client.post(
                    self.endpoint,
                    json=payload,
                    headers=headers
                )
                
                if response.status_code == 200:
                    return response.content
            
            return b""
            
        except Exception as e:
            print(f"Aliyun TTS error: {e}")
            return b""

    async def get_voices(self) -> list:
        return [
            {"id": "xiaoyun", "name": "云小云（女）", "lang": "zh-CN"},
            {"id": "xiaogang", "name": "阿刚（男）", "lang": "zh-CN"},
            {"id": "ruoxi", "name": "若曦（女）", "lang": "zh-CN"},
            {"id": "xiaoyuan", "name": "小媛（女）", "lang": "zh-CN"},
            {"id": "en-US_Charlotte", "name": "Charlotte", "lang": "en-US"},
            {"id": "en-US_Jason", "name": "Jason", "lang": "en-US"},
        ]


class BaiduTTS(BaseTTS):
    """百度 TTS"""
    
    def __init__(self, app_id: str = None, api_key: str = None, secret_key: str = None):
        self.app_id = app_id or "your-app-id"
        self.api_key = api_key or "your-api-key"
        self.secret_key = secret_key or "your-secret-key"
        
    async def synthesize(self, text: str, voice: str = "0") -> bytes:
        """百度 TTS 合成"""
        try:
            import httpx
            
            # 百度 TTS API
            url = "http://tsn.baidu.com/text2audio"
            
            payload = {
                "tex": text,
                "tok": "token",  # 需要OAuth获取
                "cuid": "cuid",
                "lan": "zh",
                "ctp": 1,
                "per": int(voice) if voice.isdigit() else 0,
                "spd": 5,
                "pit": 5,
                "vol": 5,
                "aue": 3  # 3 = WAV
            }
            
            async with httpx.AsyncClient(timeout=30.0) as client:
                response = await client.post(url, data=payload)
                
                if response.status_code == 200 and len(response.content) > 1000:
                    # 返回的是音频内容
                    return response.content
            
            return b""
            
        except Exception as e:
            print(f"Baidu TTS error: {e}")
            return b""

    async def get_voices(self) -> list:
        return [
            {"id": "0", "name": "度小美（女）", "lang": "zh-CN"},
            {"id": "1", "name": "度小宇（男）", "lang": "zh-CN"},
            {"id": "3", "name": "度米朵（女）", "lang": "zh-CN"},
            {"id": "4", "name": "度博文（男）", "lang": "zh-CN"},
            {"id": "5", "name": "度小童（女）", "lang": "zh-CN"},
            {"id": "103", "name": "度小娇（女）", "lang": "zh-CN"},
        ]


class AzureTTS(BaseTTS):
    """微软 Azure TTS"""
    
    def __init__(self, subscription_key: str = None, region: str = "eastus"):
        self.subscription_key = subscription_key or "your-subscription-key"
        self.region = region
        
    async def synthesize(self, text: str, voice: str = "zh-CN-XiaoxiaoNeural") -> bytes:
        """Azure TTS 合成"""
        try:
            import httpx
            
            # 获取 token
            token_url = f"https://{self.region}.api.cognitive.microsoft.com/sts/v1.0/issueToken"
            token_headers = {
                "Ocp-Apim-Subscription-Key": self.subscription_key
            }
            
            async with httpx.AsyncClient(timeout=30.0) as client:
                # 获取访问 token
                token_response = await client.post(token_url, headers=token_headers)
                if token_response.status_code != 200:
                    return b""
                    
                access_token = token_response.text
                
                # 调用 TTS API
                tts_url = f"https://{self.region}.tts.speech.microsoft.com/cognitiveservices/v1"
                
                headers = {
                    "Authorization": f"Bearer {access_token}",
                    "Content-Type": "application/ssml+xml",
                    "X-Microsoft-OutputFormat": "riff-24khz-16bit-mono-pcm"
                }
                
                ssml = f"""
                <speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='zh-CN'>
                    <voice name='{voice}'>
                        {text}
                    </voice>
                </speak>
                """
                
                response = await client.post(tts_url, headers=headers, content=ssml)
                
                if response.status_code == 200:
                    return response.content
            
            return b""
            
        except Exception as e:
            print(f"Azure TTS error: {e}")
            return b""

    async def get_voices(self) -> list:
        return [
            {"id": "zh-CN-XiaoxiaoNeural", "name": "晓晓（女）", "lang": "zh-CN"},
            {"id": "zh-CN-YunxiNeural", "name": "云希（男）", "lang": "zh-CN"},
            {"id": "zh-CN-YunyangNeural", "name": "云扬（男）", "lang": "zh-CN"},
            {"id": "zh-CN-XiaoxuanNeural", "name": "晓萱（女）", "lang": "zh-CN"},
            {"id": "en-US-JennyNeural", "name": "Jenny（女）", "lang": "en-US"},
            {"id": "en-US-GuyNeural", "name": "Guy（男）", "lang": "en-US"},
            {"id": "ja-JP-NanamiNeural", "name": "七海（女）", "lang": "ja-JP"},
            {"id": "ko-KR-SunHiNeural", "name": "Sun-Hi（女）", "lang": "ko-KR"},
        ]


# TTS Provider 管理
class TTSManager:
    """TTS provider manager"""
    
    def __init__(self):
        self.providers = {
            "webspeech": WebSpeechTTS(),
            "volcengine": VolcengineTTS(),
            "aliyun": AliyunTTS(),
            "baidu": BaiduTTS(),
            "azure": AzureTTS(),
        }
        self.current_provider = "webspeech"
        
    def set_provider(self, provider_name: str):
        """设置 TTS provider"""
        if provider_name in self.providers:
            self.current_provider = provider_name

    def _build_provider(self, name: str, credentials: dict):
        """按请求携带的凭证构造 provider；无凭证时回退到默认实例"""
        credentials = credentials or {}
        if name == "volcengine":
            return VolcengineTTS(
                api_key=credentials.get("api_key"),
                app_id=credentials.get("app_id"),
            )
        if name == "aliyun":
            return AliyunTTS(
                access_key_id=credentials.get("access_key_id"),
                access_key_secret=credentials.get("access_key_secret"),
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

    async def synthesize(self, text: str, voice: str = "default",
                         credentials: dict = None) -> bytes:
        """合成语音"""
        provider = self._build_provider(self.current_provider, credentials)
        if provider:
            return await provider.synthesize(text, voice)
        return b""
    
    async def get_voices(self) -> list:
        """获取可用音色"""
        provider = self.providers.get(self.current_provider)
        if provider:
            return await provider.get_voices()
        return []
    
    async def get_all_voices(self) -> dict:
        """获取所有 provider 的音色"""
        result = {}
        for name, provider in self.providers.items():
            try:
                result[name] = await provider.get_voices()
            except:
                result[name] = []
        return result


# 全局 TTS manager
tts_manager = TTSManager()