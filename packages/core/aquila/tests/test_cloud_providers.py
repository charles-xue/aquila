"""Real cloud provider adapters: signature, fallback and response parsing."""
import asyncio
import hashlib
import os
import sys
import unittest
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

from aquila.infrastructure.translators import cloud_providers as cp  # noqa: E402
from aquila.infrastructure.translators.cloud import CloudTranslator  # noqa: E402


class FakeResponse:
    def __init__(self, payload, status_code=200):
        self._payload = payload
        self.status_code = status_code

    def json(self):
        return self._payload


class FakeClient:
    def __init__(self, payload, status_code=200):
        self.payload = payload
        self.status_code = status_code
        self.calls = []

    async def post(self, url, **kwargs):
        self.calls.append((url, kwargs))
        return FakeResponse(self.payload, self.status_code)

    async def aclose(self):
        pass


class CloudProviderTests(unittest.TestCase):
    def setUp(self):
        self._env = {}
        for key in (
            "AQUILA_ALIYUN_AK_ID", "AQUILA_ALIYUN_AK_SECRET", "AQUILA_ALIYUN_REGION",
            "AQUILA_BAIDU_APPID", "AQUILA_BAIDU_SECRET",
            "AQUILA_DOUBAO_API_KEY", "AQUILA_DOUBAO_ENDPOINT", "AQUILA_DOUBAO_MODEL",
        ):
            self._env[key] = os.environ.get(key)
            os.environ.pop(key, None)

    def tearDown(self):
        for key, value in self._env.items():
            if value is None:
                os.environ.pop(key, None)
            else:
                os.environ[key] = value

    def test_baidu_signature(self):
        expected = hashlib.md5(b"appidhello12345secret").hexdigest()
        self.assertEqual(cp.baidu_sign("appid", "hello", "12345", "secret"), expected)

    def test_aliyun_signature_is_stable_for_same_params(self):
        params = {"Action": "Translate", "Text": "你好 世界", "Z": "末位"}
        first = cp.aliyun_sign(params, "secret")
        self.assertEqual(first, cp.aliyun_sign(params, "secret"))
        self.assertNotEqual(first, cp.aliyun_sign(params, "other-secret"))
        self.assertNotIn(" ", first)

    def test_missing_credentials_raise_clear_error(self):
        for name in ("aliyun", "baidu", "doubao"):
            with self.subTest(provider=name):
                with self.assertRaises(cp.ProviderUnavailable):
                    asyncio.run(cp.translate_with_provider(name, "hello", "en", "zh"))

    def test_aliyun_parses_translated_field(self):
        os.environ["AQUILA_ALIYUN_AK_ID"] = "id"
        os.environ["AQUILA_ALIYUN_AK_SECRET"] = "secret"
        client = FakeClient({"Translated": "你好"})
        result = asyncio.run(cp.aliyun_translate("hello", "en", "zh", client=client))
        self.assertEqual(result, "你好")
        _, kwargs = client.calls[0]
        self.assertEqual(kwargs["data"]["Text"], "hello")
        self.assertTrue(kwargs["data"]["Signature"])

    def test_baidu_parses_trans_result(self):
        os.environ["AQUILA_BAIDU_APPID"] = "appid"
        os.environ["AQUILA_BAIDU_SECRET"] = "secret"
        client = FakeClient({"trans_result": [{"dst": "你好"}, {"dst": "世界"}]})
        result = asyncio.run(cp.baidu_translate("hello world", "en", "zh", client=client))
        self.assertEqual(result, "你好世界")
        _, kwargs = client.calls[0]
        self.assertEqual(kwargs["data"]["from"], "en")
        self.assertEqual(kwargs["data"]["to"], "zh")

    def test_doubao_parses_chat_completion(self):
        os.environ["AQUILA_DOUBAO_API_KEY"] = "sk-test"
        client = FakeClient({"choices": [{"message": {"content": " 你好 "}}]})
        result = asyncio.run(cp.doubao_translate("hello", "en", "zh", client=client))
        self.assertEqual(result, "你好")
        _, kwargs = client.calls[0]
        self.assertEqual(kwargs["headers"]["Authorization"], "Bearer sk-test")

    def test_cloud_translator_falls_back_when_provider_unconfigured(self):
        translator = CloudTranslator(provider="aliyun")
        seen = []

        async def fake_fallback(text, src, dst):
            seen.append((text, src, dst))
            return "fallback"

        translator._mymemory_translate = fake_fallback
        result = asyncio.run(translator.translate("hello", "en", "zh"))
        self.assertEqual(result, "fallback")
        self.assertEqual(seen, [("hello", "en", "zh")])


if __name__ == "__main__":
    unittest.main()
