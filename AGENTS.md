---
summary: Workspace rules and directory conventions for Aquila (实时翻译).
---

# Workspace Guidelines (`Aquila Monorepo`)

## Directory Layout

- `apps/`: Runnable application entrypoints.
  - `apps/server/main.py`: uvicorn entrypoint (:8002).
  - `apps/server/aquila_api/`: FastAPI app (`app.py`) and path config (`config.py`) — the interfaces layer.
  - `apps/web/index.html`: single-page frontend, served by the backend at `/`.
- `packages/core/aquila/`: Reusable Python core library (importable without install; `config.py` adds `packages/core` to `sys.path`).
  - `aquila/domain/`: abstractions / ports — `BaseTranslator`, `BaseTTS`. Must not import from upper layers.
  - `aquila/infrastructure/`: concrete adapters — `translators/` (cloud/offline) and `tts/` (providers + manager).
- `data/`: Unified runtime data (gitignored except `.gitkeep`).
- `vendor/`: Upstream third-party source, read-only (currently empty placeholder).
- `scripts/`: Cross-platform startup scripts (`start.sh`, `start_win.ps1`).
- `docs/`: Design docs including `STRUCTURE.md`.

## Dependency Direction

`apps/server/aquila_api` → `aquila.infrastructure` → `aquila.domain`. Domain stays free of upper-layer imports.

## Run & Conventions

- Start: `python apps/server/main.py` (or `scripts/start.sh` / `scripts/start_win.ps1`); serves frontend at http://localhost:8002.
- Frontend API routes must stay stable: `/translate`, `/languages`, `/tts`, `/tts/voices`, `/tts/providers`, `/ws/translate`.
- Config paths via `aquila_api.config` (`WORKSPACE_ROOT`, `WEB_DIR`, `DATA_DIR`); never hardcode absolute paths.
- Never commit secrets / API keys / runtime data under `data/`.
