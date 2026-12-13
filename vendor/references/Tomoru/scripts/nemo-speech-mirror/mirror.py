import hashlib
import json
import os
import sys
import tempfile
import urllib.request
from pathlib import Path

from modelscope_hub.api import HubApi

UPSTREAM = "NVIDIA/NeMo-Speech.cpp"
REPO = "ACAne0320/NeMo-Speech.cpp"
HERE = Path(__file__).parent


def fetch(url, dest=None):
    headers = {"User-Agent": "tomoru-nemo-speech-mirror"}
    if url.startswith("https://api.github.com/") and os.environ.get("GITHUB_TOKEN"):
        headers["Authorization"] = "Bearer " + os.environ["GITHUB_TOKEN"]
    with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=600) as r:
        if dest is None:
            return r.read()
        with open(dest, "wb") as f:
            while chunk := r.read(1 << 20):
                f.write(chunk)


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while chunk := f.read(1 << 20):
            h.update(chunk)
    return h.hexdigest()


def releases(tag):
    if tag:
        return [json.loads(fetch(f"https://api.github.com/repos/{UPSTREAM}/releases/tags/{tag}"))]
    found = json.loads(fetch(f"https://api.github.com/repos/{UPSTREAM}/releases?per_page=100"))
    return [r for r in found if not r["prerelease"] and not r["draft"]]


def mirrored(asset):
    return "cuda" not in asset["name"]


def download(release, work):
    tag = release["tag_name"]
    assets = [a for a in release["assets"] if mirrored(a)]
    for a in assets:
        print(f"{tag}: download {a['name']}", flush=True)
        fetch(a["browser_download_url"], work / a["name"])
        if (work / a["name"]).stat().st_size != a["size"]:
            sys.exit(f"{tag}/{a['name']}: size differs from the release")
        digest = a.get("digest") or ""
        if not digest.startswith("sha256:"):
            sys.exit(f"{tag}/{a['name']}: GitHub gives no sha256 digest")
        if sha256(work / a["name"]) != digest.removeprefix("sha256:"):
            sys.exit(f"{tag}/{a['name']}: checksum differs from GitHub's digest")
    sums = work / "SHA256SUMS"
    if sums.exists():
        for line in sums.read_text().splitlines():
            want, name = line.split(maxsplit=1)
            name = name.lstrip("*")
            if (work / name).exists() and sha256(work / name) != want:
                sys.exit(f"{tag}/{name}: checksum differs from SHA256SUMS")
    return assets


def modelscope_readme():
    text = (HERE / "README.md").read_text() + "\n" + (HERE / "README_zh.md").read_text()
    return text.replace("[中文](README_zh.md)\n\n", "").replace("[English](README.md)\n\n", "")


def main():
    tag = sys.argv[1] if len(sys.argv) > 1 else ""
    api = HubApi(token=os.environ["MODELSCOPE_API_TOKEN"])
    if not api.repo_exists(REPO, "model"):
        api.create_repo(REPO, "model", visibility="public", license="apache-2.0",
                        description="Mirror of NVIDIA/NeMo-Speech.cpp GitHub releases, CUDA builds excluded")
    remote = {f.path: f.size for f in api.list_repo_files(REPO, "model")}
    todo = [r for r in releases(tag)
            if any(remote.get(f"{r['tag_name']}/{a['name']}") != a["size"] for a in r["assets"] if mirrored(a))]
    if not todo:
        print("every release is mirrored")
        return
    with tempfile.TemporaryDirectory(prefix="nemo-speech-mirror-") as tmp:
        for r in todo:
            work = Path(tmp) / r["tag_name"]
            work.mkdir()
            assets = download(r, work)
            api.upload_folder(REPO, "model", work, path_in_repo=r["tag_name"],
                              commit_message=f"Mirror {UPSTREAM} {r['tag_name']}")
            remote = {f.path: f.size for f in api.list_repo_files(REPO, "model")}
            for a in assets:
                if remote.get(f"{r['tag_name']}/{a['name']}") != a["size"]:
                    sys.exit(f"{r['tag_name']}/{a['name']}: missing or the wrong size on ModelScope")
            print(f"{r['tag_name']}: mirrored {len(assets)} files", flush=True)
        root = Path(tmp) / "root"
        root.mkdir()
        (root / "README.md").write_text(modelscope_readme())
        newest = releases("")[0]["tag_name"]
        fetch(f"https://raw.githubusercontent.com/{UPSTREAM}/{newest}/LICENSE", root / "LICENSE")
        api.upload_folder(REPO, "model", root, commit_message=f"README and LICENSE as of {newest}")


if __name__ == "__main__":
    main()
