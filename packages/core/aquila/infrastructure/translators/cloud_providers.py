"""Real cloud translation providers for Aquila (infrastructure layer).

Each provider reads its credentials from environment variables and raises a
clear ``ProviderUnavailable`` when they are missing, so the caller can fall
back to the keyless MyMemory adapter and keep the zero-config demo working.

Supported providers:
  - aliyun  : Alibaba Cloud Machine Translation (RPC / HMAC-SHA256 signature)
  - baidu   : Baidu Translate (appid + salt + md5 signature)
  - doubao  : Volcengine Ark OpenAI-compatible chat completion
"""
from __future__ import annotations

import asyncio
import base64
import hashlib
import hmac
import json
import os
import uuid
from datetime import datetime, timezone
from urllib.parse import quote

import httpx


class ProviderUnavailable(RuntimeError):
    """Raised when a provider lacks credentials or configuration."""


def _env(name: str) -> str:
    return (os.environ.get(name) or "").strip()


# Language codes accepted by the demo front-end -> provider specific codes.
_ALIYUN_LANG = {
    "zh": "zh", "en": "en", "ja": "ja", "ko": "ko", "th": "th",
    "fr": "fr", "de": "de", "es": "es", "ru": "ru",
    "ar": "ar", "it": "it", "pt": "pt",
}
_BAIDU_LANG = {
    "zh": "zh", "en": "en", "ja": "jp", "ko": "kor", "th": "th",
    "fr": "fra", "de": "de", "es": "spa", "ru": "ru",
    "ar": "ara", "it": "it", "pt": "pt",
}


def _pct_encode(value: str) -> str:
    """RFC 3986 percent-encoding used by Alibaba Cloud RPC signatures."""
    return quote(str(value), safe="-_.~")


def aliyun_sign(params: dict, access_key_secret: str) -> str:
    """Build the HMAC-SHA256 signature for Alibaba Cloud RPC requests."""
    canonical = "&".join(
        f"{_pct_encode(k)}={_pct_encode(v)}"
        for k, v in sorted(params.items())
    )
    string_to_sign = f"POST&{_pct_encode('/')}&{_pct_encode(canonical)}"
    digest = hmac.new(
        f"{access_key_secret}&".encode("utf-8"),
        string_to_sign.encode("utf-8"),
        hashlib.sha256,
    ).digest()
    return base64.b64encode(digest).decode("utf-8")


def baidu_sign(appid: str, query: str, salt: str, secret: str) -> str:
    """Build the md5 signature for Baidu Translate."""
    raw = f"{appid}{query}{salt}{secret}"
    return hashlib.md5(raw.encode("utf-8")).hexdigest()


async def aliyun_translate(
    text: str, source_lang: str, target_lang: str, *, client: httpx.AsyncClient | None = None
) -> str:
    ak_id = _env("AQUILA_ALIYUN_AK_ID")
    ak_secret = _env("AQUILA_ALIYUN_AK_SECRET")
    if not ak_id or not ak_secret:
        raise ProviderUnavailable("AQUILA_ALIYUN_AK_ID / AQUILA_ALIYUN_AK_SECRET 未配置")

    params = {
        "Action": "Translate",
        "Format": "JSON",
        "Version": "2018-08-31",
        "AccessKeyId": ak_id,
        "SignatureNonce": uuid.uuid4().hex,
        "SignatureVersion": "1.1",
        "SignatureMethod": "HMAC-SHA256",
        "Timestamp": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "RegionId": _env("AQUILA_ALIYUN_REGION") or "cn-hangzhou",
        "SourceLanguage": _ALIYUN_LANG.get(source_lang, source_lang),
        "TargetLanguage": _ALIYUN_LANG.get(target_lang, target_lang),
        "Text": text,
        "Scene": "general",
    }
    params["Signature"] = aliyun_sign(params, ak_secret)

    owns_client = client is None
    client = client or httpx.AsyncClient(timeout=15.0)
    try:
        resp = await client.post("https://mt.aliyuncs.com/", data=params)
        payload = resp.json()
        if resp.status_code != 200 or "Translated" not in payload:
            raise RuntimeError(f"阿里云翻译失败: {payload}")
        return payload["Translated"]
    finally:
        if owns_client:
            await client.aclose()


async def baidu_translate(
    text: str, source_lang: str, target_lang: str, *, client: httpx.AsyncClient | None = None
) -> str:
    appid = _env("AQUILA_BAIDU_APPID")
    secret = _env("AQUILA_BAIDU_SECRET")
    if not appid or not secret:
        raise ProviderUnavailable("AQUILA_BAIDU_APPID / AQUILA_BAIDU_SECRET 未配置")

    salt = str(uuid.uuid4().int % 100000)
    params = {
        "q": text,
        "from": _BAIDU_LANG.get(source_lang, source_lang),
        "to": _BAIDU_LANG.get(target_lang, target_lang),
        "appid": appid,
        "salt": salt,
        "sign": baidu_sign(appid, text, salt, secret),
    }
    owns_client = client is None
    client = client or httpx.AsyncClient(timeout=15.0)
    try:
        resp = await client.post(
            "https://fanyi-api.baidu.com/api/trans/vip/translate", data=params
        )
        payload = resp.json()
        if "trans_result" not in payload:
            code = payload.get("error_code", "unknown")
            raise RuntimeError(f"百度翻译失败: {code}")
        return "".join(item.get("dst", "") for item in payload["trans_result"])
    finally:
        if owns_client:
            await client.aclose()


async def doubao_translate(
    text: str, source_lang: str, target_lang: str, *, client: httpx.AsyncClient | None = None
) -> str:
    api_key = _env("AQUILA_DOUBAO_API_KEY")
    endpoint = _env("AQUILA_DOUBAO_ENDPOINT") or (
        "https://ark.cn-beijing.volces.com/api/v3/chat/completions"
    )
    model = _env("AQUILA_DOUBAO_MODEL") or "doubao-lite-32k"
    if not api_key:
        raise ProviderUnavailable("AQUILA_DOUBAO_API_KEY 未配置")

    names = {"zh": "中文", "en": "英语", "ja": "日语", "ko": "韩语", "th": "泰语",
             "fr": "法语", "de": "德语", "es": "西班牙语", "ru": "俄语"}
    src_name = names.get(source_lang, source_lang)
    tgt_name = names.get(target_lang, target_lang)
    body = {
        "model": model,
        "messages": [
            {
                "role": "system",
                "content": (
                    f"你是专业翻译引擎。把用户输入的{src_name}文本翻译成{tgt_name}。"
                    "只输出译文，不要解释、不要加引号。"
                ),
            },
            {"role": "user", "content": text},
        ],
        "temperature": 0,
    }
    owns_client = client is None
    client = client or httpx.AsyncClient(timeout=30.0)
    try:
        resp = await client.post(
            endpoint,
            json=body,
            headers={"Authorization": f"Bearer {api_key}"},
        )
        payload = resp.json()
        try:
            return payload["choices"][0]["message"]["content"].strip()
        except (KeyError, IndexError, TypeError):
            raise RuntimeError(f"豆包翻译失败: {payload}")
    finally:
        if owns_client:
            await client.aclose()


PROVIDERS = {
    "aliyun": aliyun_translate,
    "baidu": baidu_translate,
    "doubao": doubao_translate,
}


async def translate_with_provider(
    provider: str, text: str, source_lang: str, target_lang: str
) -> str:
    """Dispatch to a real provider; raises ProviderUnavailable if unusable."""
    fn = PROVIDERS.get(provider)
    if fn is None:
        raise ProviderUnavailable(f"未知云端 provider: {provider}")
    return await asyncio.wait_for(fn(text, source_lang, target_lang), timeout=35.0)
