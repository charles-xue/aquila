"""Sync read-only upstream references into vendor/.

Two transports are supported because network reachability varies:

* ``git``   — ``git clone --depth 1`` (preferred; works when the CDN API is down)
* ``cdn``   — jsDelivr data API + per-file download (no git objects, smaller tree)

Usage::

    python scripts/vendor_sync.py                 # sync every repo below
    python scripts/vendor_sync.py --only speech-relay
    python scripts/vendor_sync.py --transport cdn # force jsDelivr for all

Everything landed under vendor/ is READ-ONLY reference material. Nested ``.git``
directories are renamed to ``.git.bak-nested`` so this repo stays one git tree.
"""
from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
import time
from pathlib import Path

WORKSPACE_ROOT = Path(__file__).resolve().parents[1]
VENDOR = WORKSPACE_ROOT / "vendor"

# name, owner, repo, branch, transport
REPOS: list[tuple[str, str, str, str, str]] = [
    # --- batch 1: streaming STT / simultaneous translation (CDN) ---
    ("ufal-whisper_streaming", "ufal", "whisper_streaming", "master", "cdn"),
    ("backspacetg-simul_whisper", "backspacetg", "simul_whisper", "main", "cdn"),
    ("QuentinFuxa-WhisperLiveKit", "QuentinFuxa", "WhisperLiveKit", "main", "cdn"),
    # --- batch 2: newer references (git clone; 2026 projects) ---
    ("references/speech-to-speech", "huggingface", "speech-to-speech", "main", "git"),
    ("references/Luna-Translator", "VUILabsAI", "Luna-Translator", "main", "git"),
    ("references/Hy-SimulMT", "Tencent-Hunyuan", "Hy-SimulMT", "main", "git"),
    ("references/speech-relay", "csy20", "speech-relay", "main", "git"),
    ("references/Tomoru", "ACAne0320", "Tomoru", "main", "git"),
    ("references/StreamSpeech", "ictnlp", "StreamSpeech", "main", "git"),
    ("references/SenseVoice", "QwenAudio", "SenseVoice", "main", "git"),
]

SKIP_EXT = {
    ".png", ".jpg", ".jpeg", ".gif", ".webp", ".svg", ".ico", ".mp4", ".mp3",
    ".wav", ".pt", ".bin", ".onnx", ".zip", ".gz", ".tar", ".whl", ".pdf",
    ".woff", ".woff2", ".ttf", ".eot", ".lock", ".pyc", ".so", ".dll",
}
# Large release assets / demo media that add no reference value to a 187 MB tree.
TRIM_GLOBS = ("*.whl", "*.tar.gz", "*.mp4", "*.png", "*.svg")
MAX_FILE_BYTES = 2 * 1024 * 1024


def curl_get(url: str, timeout: int = 40, attempts: int = 8) -> bytes:
    """curl through a flaky proxy; retry transient 502/connection errors."""
    last = ""
    for i in range(attempts):
        r = subprocess.run(
            ["curl", "-sSkL", "--max-time", str(timeout), url],
            capture_output=True, timeout=timeout + 15,
        )
        if r.returncode == 0 and r.stdout:
            return r.stdout
        last = f"rc={r.returncode}: {r.stderr[:100]!r}"
        time.sleep(0.5 + i * 0.8)
    raise RuntimeError(f"curl failed after {attempts} attempts: {last}")


def write_manifest(dest: Path, owner: str, repo: str, branch: str, transport: str) -> None:
    count = sum(1 for p in dest.rglob("*") if p.is_file() and ".git.bak-nested" not in str(p))
    manifest = {
        "name": dest.name,
        "source": f"https://github.com/{owner}/{repo}",
        "branch": branch,
        "synced_via": "git clone --depth 1 (GitHub)" if transport == "git"
                      else "https://cdn.jsdelivr.net/gh/ (jsDelivr CDN)",
        "file_count": count,
        "note": "Read-only upstream reference. Binary/large release assets omitted.",
    }
    (dest / "SOURCE.json").write_text(
        json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
    )


def sync_git(name: str, owner: str, repo: str, branch: str) -> None:
    print(f"\n=== {name} ({owner}/{repo}@{branch}) [git] ===", flush=True)
    dest = VENDOR / name
    tmp = VENDOR / (name + ".sync-tmp")
    if tmp.exists():
        shutil.rmtree(tmp)
    try:
        result = subprocess.run(
            ["git", "clone", "--depth", "1", "--branch", branch,
             f"https://github.com/{owner}/{repo}.git", str(tmp)],
            capture_output=True, text=True, timeout=600,
        )
    except subprocess.TimeoutExpired:
        print("  clone timed out", flush=True)
        return
    if result.returncode != 0 or not (tmp / ".git").is_dir():
        print(f"  clone failed: {result.stderr[-300:]}", flush=True)
        shutil.rmtree(tmp, ignore_errors=True)
        return
    nested = tmp / ".git.bak-nested"
    if nested.exists():
        shutil.rmtree(nested)
    (tmp / ".git").rename(nested)
    if dest.exists():
        shutil.rmtree(dest)
    tmp.rename(dest)
    for pattern in TRIM_GLOBS:
        for path in dest.rglob(pattern):
            if path.is_file() and ".git.bak-nested" not in str(path):
                path.unlink()
    write_manifest(dest, owner, repo, branch, "git")
    print(f"  done: {sum(1 for p in dest.rglob('*') if p.is_file())} files", flush=True)


def walk_tree(files: list[dict], prefix: str = "") -> list[tuple[str, int]]:
    out: list[tuple[str, int]] = []
    for node in files:
        rel = f"{prefix}/{node['name']}" if prefix else node["name"]
        if node.get("type") == "directory":
            out.extend(walk_tree(node.get("files", []), rel))
        elif node.get("type") == "file":
            out.append((rel, node.get("size", 0)))
    return out


def download_one(name: str, owner: str, repo: str, branch: str, rel: str) -> tuple[bool, str]:
    if Path(rel).suffix.lower() in SKIP_EXT:
        return False, ""
    url = f"https://cdn.jsdelivr.net/gh/{owner}/{repo}@{branch}/{rel}"
    try:
        data = curl_get(url)
    except Exception as exc:  # noqa: BLE001
        return False, f"fail {rel}: {exc}"
    dest = VENDOR / name / rel
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_bytes(data)
    return True, ""


def sync_cdn(name: str, owner: str, repo: str, branch: str) -> None:
    print(f"\n=== {name} ({owner}/{repo}@{branch}) [cdn] ===", flush=True)
    api = f"https://data.jsdelivr.net/v1/package/gh/{owner}/{repo}@{branch}"
    try:
        tree = json.loads(curl_get(api).decode("utf-8"))
    except Exception as exc:  # noqa: BLE001
        print(f"  tree fetch failed: {exc}", flush=True)
        return
    all_files = walk_tree(tree.get("files", []))
    files = [(rel, size) for rel, size in all_files
             if Path(rel).suffix.lower() not in SKIP_EXT and size <= MAX_FILE_BYTES]
    print(f"  {len(files)} files to fetch, {len(all_files) - len(files)} skipped", flush=True)

    from concurrent.futures import ThreadPoolExecutor, as_completed
    ok = 0
    with ThreadPoolExecutor(max_workers=2) as pool:
        futures = [pool.submit(download_one, name, owner, repo, branch, rel) for rel, _ in files]
        for fut in as_completed(futures):
            success, msg = fut.result()
            ok += int(success)
            if msg:
                print("  " + msg, flush=True)
    write_manifest(VENDOR / name, owner, repo, branch, "cdn")
    print(f"  done: {ok}/{len(files)} files", flush=True)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--only", help="sync only a named repo (substring match)")
    parser.add_argument("--transport", choices=["auto", "git", "cdn"], default="auto")
    args = parser.parse_args()
    VENDOR.mkdir(parents=True, exist_ok=True)
    targets = [r for r in REPOS if not args.only or args.only in r[0]]
    if not targets:
        print(f"No repo matches --only {args.only}")
        sys.exit(1)
    for name, owner, repo, branch, transport in targets:
        chosen = transport if args.transport == "auto" else args.transport
        if chosen == "git":
            sync_git(name, owner, repo, branch)
        else:
            sync_cdn(name, owner, repo, branch)
    print("\nAll done.")


if __name__ == "__main__":
    main()
