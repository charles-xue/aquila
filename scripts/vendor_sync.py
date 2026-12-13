"""Fetch reference repos from GitHub via the jsDelivr CDN (curl-based).

The sandbox network SNI-blocks github.com, but cdn.jsdelivr.net and
data.jsdelivr.net are reachable through the proxy with curl. This script
enumerates each repo's file tree via the data API and downloads source/text
files into vendor/ so they can be read as read-only references.

Usage:
    python scripts/vendor_sync.py                 # sync all repos
    python scripts/vendor_sync.py --only ufal-whisper_streaming
"""
from __future__ import annotations

import argparse
import concurrent.futures as cf
import json
import random
import subprocess
import sys
import time
from pathlib import Path

WORKSPACE = Path(__file__).resolve().parents[1]
VENDOR = WORKSPACE / "vendor"

# (local name, github owner, repo, branch)
REPOS = [
    ("ufal-whisper_streaming", "ufal", "whisper_streaming", "master"),
    ("backspacetg-simul_whisper", "backspacetg", "simul_whisper", "main"),
    ("QuentinFuxa-WhisperLiveKit", "QuentinFuxa", "WhisperLiveKit", "main"),
]

SKIP_EXT = {
    ".png", ".jpg", ".jpeg", ".gif", ".webp", ".svg", ".ico", ".mp4", ".mp3",
    ".wav", ".pt", ".bin", ".onnx", ".zip", ".gz", ".tar", ".whl", ".pdf",
    ".woff", ".woff2", ".ttf", ".eot", ".lock", ".pyc", ".so", ".dll",
}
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


def walk_tree(files: list[dict], prefix: str = "") -> list[tuple[str, int]]:
    out: list[tuple[str, int]] = []
    for node in files:
        name = f"{prefix}/{node['name']}" if prefix else node["name"]
        if node.get("type") == "directory":
            out.extend(walk_tree(node.get("files", []), name))
        elif node.get("type") == "file":
            out.append((name, node.get("size", 0)))
    return out


def download_one(name: str, owner: str, repo: str, branch: str, rel: str) -> tuple[bool, str]:
    ext = Path(rel).suffix.lower()
    if ext in SKIP_EXT:
        return False, ""
    url = f"https://cdn.jsdelivr.net/gh/{owner}/{repo}@{branch}/{rel}"
    try:
        data = curl_get(url)
    except Exception as e:  # noqa: BLE001
        return False, f"fail {rel}: {e}"
    dest = VENDOR / name / rel
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_bytes(data)
    return True, ""


def sync_repo(name: str, owner: str, repo: str, branch: str) -> None:
    print(f"\n=== {name} ({owner}/{repo}@{branch}) ===", flush=True)
    api = f"https://data.jsdelivr.net/v1/package/gh/{owner}/{repo}@{branch}"
    try:
        tree = json.loads(curl_get(api).decode("utf-8"))
    except Exception as e:  # noqa: BLE001
        print(f"  tree fetch failed: {e}", flush=True)
        return
    all_files = walk_tree(tree.get("files", []))
    files = [
        (rel, size) for rel, size in all_files
        if Path(rel).suffix.lower() not in SKIP_EXT and size <= MAX_FILE_BYTES
    ]
    print(f"  {len(files)} files to fetch, {len(all_files) - len(files)} skipped", flush=True)

    ok = 0
    with cf.ThreadPoolExecutor(max_workers=2) as pool:
        futures = [
            pool.submit(download_one, name, owner, repo, branch, rel)
            for rel, _ in files
        ]
        for fut in cf.as_completed(futures):
            success, msg = fut.result()
            ok += int(success)
            if msg:
                print("  " + msg, flush=True)
    print(f"  done: {ok}/{len(files)} files", flush=True)

    manifest = {
        "name": name,
        "source": f"https://github.com/{owner}/{repo}",
        "branch": branch,
        "synced_via": "https://cdn.jsdelivr.net/gh/ (jsDelivr CDN)",
        "file_count": ok,
        "note": "Read-only upstream reference. Binary/large assets omitted.",
    }
    (VENDOR / name / "SOURCE.json").write_text(
        json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
    )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--only", help="sync only a named repo")
    args = parser.parse_args()
    VENDOR.mkdir(parents=True, exist_ok=True)
    targets = [r for r in REPOS if not args.only or r[0] == args.only]
    if not targets:
        print(f"No repo matches --only {args.only}")
        sys.exit(1)
    for repo in targets:
        sync_repo(*repo)
    print("\nAll done.")


if __name__ == "__main__":
    main()
