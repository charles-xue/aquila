"""CORS and optional shared-secret gate for the Aquila HTTP/WS surface."""
import unittest

from fastapi.testclient import TestClient

from aquila_api import app as app_module


class SecurityTests(unittest.TestCase):
    def setUp(self):
        self.client = TestClient(app_module.app)
        self._token = app_module.API_TOKEN

    def tearDown(self):
        app_module.API_TOKEN = self._token

    def test_default_cors_does_not_allow_arbitrary_origins(self):
        response = self.client.get("/languages", headers={"Origin": "https://evil.example"})
        self.assertEqual(response.status_code, 200)
        self.assertNotIn("access-control-allow-origin", response.headers)

    def test_api_token_gates_translation_endpoints(self):
        app_module.API_TOKEN = "secret-token"

        denied = self.client.get("/languages")
        self.assertEqual(denied.status_code, 401)

        by_header = self.client.get(
            "/languages", headers={"X-Aquila-Token": "secret-token"}
        )
        self.assertEqual(by_header.status_code, 200)

        by_bearer = self.client.get(
            "/languages", headers={"Authorization": "Bearer secret-token"}
        )
        self.assertEqual(by_bearer.status_code, 200)

        by_query = self.client.get("/languages?token=secret-token")
        self.assertEqual(by_query.status_code, 200)

    def test_static_shell_stays_open_when_token_is_set(self):
        app_module.API_TOKEN = "secret-token"
        response = self.client.get("/")
        self.assertEqual(response.status_code, 200)
        self.assertIn("<!doctype html", response.text.lower())


if __name__ == "__main__":
    unittest.main()
