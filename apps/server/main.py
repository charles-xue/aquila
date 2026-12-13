"""Aquila server entrypoint.

Run from workspace root:
    python apps/server/main.py
"""
import os
import sys
import logging
from pathlib import Path

# Structured logging with a single consistent format across all modules.
logging.basicConfig(
    level=os.environ.get("AQUILA_LOG_LEVEL", "INFO").upper(),
    format="%(asctime)s %(levelname)s %(name)s | %(message)s",
)

# Ensure apps/server is on sys.path so `aquila_api` is importable when run directly.
SERVER_DIR = Path(__file__).resolve().parent
if str(SERVER_DIR) not in sys.path:
    sys.path.insert(0, str(SERVER_DIR))

from aquila_api.app import app  # noqa: E402


if __name__ == "__main__":
    import uvicorn

    uvicorn.run(app, host="0.0.0.0", port=8002)
