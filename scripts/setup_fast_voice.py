"""Download free, ultra-fast local voice models for Aquila into data/models/.

Models:
  1. sherpa-onnx-streaming-zipformer-bilingual-zh-en-2023-02-20
     True frame-by-frame streaming ASR (<50ms on CPU, Chinese + English).
  2. kokoro-int8-multi-lang-v1_1
     Natural int8 neural TTS (local CPU, zero network latency, Chinese + English).

Usage:
    python scripts/setup_fast_voice.py
"""
from __future__ import annotations

import os
import sys
import tarfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MODELS_DIR = Path(os.environ.get("AQUILA_MODELS_DIR", "") or (ROOT / "data" / "models"))

# Try direct GitHub first, then common mainland China GitHub mirrors.
MIRROR_PREFIXES = [
    "",
    "https://ghfast.top/",
    "https://gh-proxy.com/",
]

ASSETS = [
    {
        "name": "sherpa-onnx-streaming-zipformer-bilingual-zh-en-2023-02-20",
        "url": "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-streaming-zipformer-bilingual-zh-en-2023-02-20.tar.bz2",
        "check_file": "tokens.txt",
    },
    {
        "name": "kokoro-int8-multi-lang-v1_1",
        "url": "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/kokoro-int8-multi-lang-v1_1.tar.bz2",
        "check_file": "model.int8.onnx",
    },
]


def _download(url: str, dest: Path) -> bool:
    for prefix in MIRROR_PREFIXES:
        full_url = f"{prefix}{url}" if prefix else url
        print(f"Downloading {full_url} ...")
        try:
            req = urllib.request.Request(full_url, headers={"User-Agent": "aquila-setup/1.0"})
            with urllib.request.urlopen(req, timeout=60) as resp, open(dest, "wb") as out:
                total = int(resp.headers.get("Content-Length") or 0)
                done = 0
                last_pct = -1
                while True:
                    chunk = resp.read(1024 * 256)
                    if not chunk:
                        break
                    out.write(chunk)
                    done += len(chunk)
                    if total > 0:
                        pct = int(done * 100 / total)
                        if pct >= last_pct + 10 or pct == 100:
                            print(f"  {pct}% ({done // (1024 * 1024)}MB / {total // (1024 * 1024)}MB)", flush=True)
                            last_pct = pct
            if total > 0 and done < total:
                raise IOError(f"incomplete download: {done}/{total} bytes")
            if dest.stat().st_size > 1024 * 1024:
                return True
        except Exception as exc:
            print(f"  Failed ({exc}), trying next mirror...", flush=True)
            if dest.exists():
                dest.unlink(missing_ok=True)
    return False


def main() -> int:
    MODELS_DIR.mkdir(parents=True, exist_ok=True)
    for asset in ASSETS:
        target_dir = MODELS_DIR / asset["name"]
        if (target_dir / asset["check_file"]).is_file():
            print(f"[OK] Already installed: {target_dir}")
            continue
        archive = MODELS_DIR / f"{asset['name']}.tar.bz2"
        if not _download(asset["url"], archive):
            print(f"[FAIL] Could not download {asset['name']}", file=sys.stderr)
            return 1
        print(f"Extracting {archive.name} ...")
        with tarfile.open(archive, "r:bz2") as tf:
            tf.extractall(MODELS_DIR, filter="data")
        archive.unlink(missing_ok=True)
        if not (target_dir / asset["check_file"]).is_file():
            print(f"[FAIL] Expected {asset['check_file']} missing in {target_dir}", file=sys.stderr)
            return 1
        print(f"[OK] Ready: {target_dir}")
    print("\nAll local fast-voice models are ready!")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
