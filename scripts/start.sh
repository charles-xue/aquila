#!/usr/bin/env bash
# Start Aquila translation server (:8002)
set -e
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
exec python apps/server/main.py
