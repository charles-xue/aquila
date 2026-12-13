# Start Aquila translation server (:8002)
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    python apps/server/main.py
} finally {
    Pop-Location
}
