"""Orchestrate Days 1–9: fixtures → ASR/VAD → pipeline → latency → results.md.

  python scripts/run_days_1_9.py
  python scripts/run_days_1_9.py --mock          # wiring only
  python scripts/run_days_1_9.py --skip-webrtc   # no server start
"""

from __future__ import annotations

import argparse
import json
import logging
import platform
import subprocess
import sys
import time
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s",
)
logger = logging.getLogger("days1_9")


def run(cmd: list[str], timeout: int = 600) -> subprocess.CompletedProcess:
    logger.info("$ %s", " ".join(cmd))
    return subprocess.run(
        cmd,
        cwd=str(ROOT),
        timeout=timeout,
        capture_output=False,
    )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--config", default=str(ROOT / "configs" / "cpu.yaml"))
    parser.add_argument("--mock", action="store_true")
    parser.add_argument("--skip-webrtc", action="store_true")
    parser.add_argument("--skip-fixtures", action="store_true")
    args = parser.parse_args()
    py = sys.executable
    mock_flag = ["--mock"] if args.mock else []

    t0 = time.time()
    report: dict = {
        "date": str(date.today()),
        "platform": platform.platform(),
        "python": sys.version.split()[0],
        "config": args.config,
        "mock": args.mock,
        "steps": {},
    }

    # --- Fixtures ---
    if not args.skip_fixtures:
        logger.info("=== Generate speech fixtures ===")
        r = run([py, "scripts/make_speech_fixture.py", "--all"], timeout=180)
        report["steps"]["fixtures"] = r.returncode == 0

    # --- Days 1–3: ASR + VAD compare ---
    logger.info("=== Days 1–3: ASR + VAD compare ===")
    r = run(
        [py, "-m", "asr.cli", "--config", args.config, "--compare"] + mock_flag,
        timeout=900,
    )
    report["steps"]["asr_vad_compare"] = r.returncode == 0

    # --- Days 4–6: full pipeline bench ---
    logger.info("=== Days 4–6: pipeline bench ===")
    r = run(
        [
            py,
            "-m",
            "pipeline.cli",
            "--config",
            args.config,
            "--bench",
            "--save-audio",
        ]
        + mock_flag,
        timeout=1200,
    )
    report["steps"]["pipeline_bench"] = r.returncode == 0

    # Also latency_bench VAD vs fixed through full cascade
    logger.info("=== Latency bench (VAD vs fixed) ===")
    r = run(
        [
            py,
            "-m",
            "eval.latency_bench",
            "--config",
            args.config,
            "--modes",
            "vad,fixed",
            "--repeats",
            "3" if not args.mock else "5",
        ]
        + mock_flag,
        timeout=900,
    )
    report["steps"]["latency_bench"] = r.returncode == 0

    # --- Days 7–9: WebRTC health check ---
    if not args.skip_webrtc:
        logger.info("=== Days 7–9: WebRTC server health ===")
        import threading
        import urllib.request

        proc = subprocess.Popen(
            [
                py,
                "-m",
                "transport.webrtc_server",
                "--config",
                args.config,
                "--port",
                "8765",
            ]
            + mock_flag,
            cwd=str(ROOT),
        )
        ok = False
        try:
            for _ in range(40):
                time.sleep(0.5)
                try:
                    with urllib.request.urlopen("http://127.0.0.1:8765/health", timeout=1) as resp:
                        body = json.loads(resp.read().decode())
                        ok = bool(body.get("ok"))
                        report["webrtc_health"] = body
                        break
                except Exception:
                    if proc.poll() is not None:
                        report["webrtc_health"] = {"ok": False, "exit": proc.returncode}
                        break
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
        report["steps"]["webrtc"] = ok
        logger.info("WebRTC health: %s", ok)
    else:
        report["steps"]["webrtc"] = "skipped"

    # --- Write results.md from measured JSONs ---
    logger.info("=== Update eval/results.md ===")
    try:
        from scripts.fill_results import fill_results

        fill_results(ROOT)
        report["steps"]["results_md"] = True
    except Exception as exc:
        logger.warning("fill_results failed: %s", exc)
        report["steps"]["results_md"] = False

    report["wall_s"] = round(time.time() - t0, 1)
    out = ROOT / "eval" / "logs" / "days_1_9_report.json"
    out.write_text(json.dumps(report, indent=2), encoding="utf-8")
    logger.info("Done in %.1fs → %s", report["wall_s"], out)
    print(json.dumps(report, indent=2))

    failed = [k for k, v in report["steps"].items() if v is False]
    if failed:
        raise SystemExit(f"Failed steps: {failed}")


if __name__ == "__main__":
    main()
