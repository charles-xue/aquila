"""Path configuration for the Aquila server application."""
import sys
from pathlib import Path

# apps/server/aquila_api/config.py -> parents[3] = workspace root
WORKSPACE_ROOT = Path(__file__).resolve().parents[3]
PACKAGES_CORE = WORKSPACE_ROOT / "packages" / "core"

# Make the reusable core library importable (PEP 420 style, no install needed).
if str(PACKAGES_CORE) not in sys.path:
    sys.path.insert(0, str(PACKAGES_CORE))

WEB_DIR = WORKSPACE_ROOT / "apps" / "web"
DATA_DIR = WORKSPACE_ROOT / "data"
