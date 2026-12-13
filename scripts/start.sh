#!/usr/bin/env bash
# Start Aquila translation server (:8002)
# Server-side ASR (local Whisper) is enabled by default so recording works
# without browser speech permission. Override via env vars before running.
set -e
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
export AQUILA_ASR_ENGINE="${AQUILA_ASR_ENGINE:-faster-whisper}"
export AQUILA_ASR_MODEL="${AQUILA_ASR_MODEL:-tiny}"
export HF_ENDPOINT="${HF_ENDPOINT:-https://hf-mirror.com}"
exec python apps/server/main.py
