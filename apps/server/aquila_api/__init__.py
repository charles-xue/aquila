"""Aquila API application package (interfaces layer).

Importing this package bootstraps sys.path so the reusable core library
(`packages/core/aquila`) is importable without an install step.
"""
from .config import WORKSPACE_ROOT, WEB_DIR, DATA_DIR  # noqa: F401
