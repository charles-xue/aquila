# Start Aquila translation server (:8002)
# Server-side ASR (local Whisper) is enabled by default so recording works
# without browser speech permission. Override the engine/model via env vars.
$env:AQUILA_ASR_ENGINE = if ($env:AQUILA_ASR_ENGINE) { $env:AQUILA_ASR_ENGINE } else { "faster-whisper" }
$env:AQUILA_ASR_MODEL  = if ($env:AQUILA_ASR_MODEL)  { $env:AQUILA_ASR_MODEL }  else { "tiny" }
$env:HF_ENDPOINT       = if ($env:HF_ENDPOINT)       { $env:HF_ENDPOINT }       else { "https://hf-mirror.com" }
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    python apps/server/main.py
} finally {
    Pop-Location
}
