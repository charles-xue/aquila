"""Orchestrate Days 10–14: fan-out → ONNX → WER → results.md.

  python scripts/run_days_10_14.py --config configs/cpu.yaml
  python scripts/run_days_10_14.py --skip-wer   # if FLEURS download is slow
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

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
logger = logging.getLogger("days10_14")


def run(cmd: list[str], timeout: int = 1800) -> int:
    logger.info("$ %s", " ".join(cmd))
    r = subprocess.run(cmd, cwd=str(ROOT), timeout=timeout)
    return r.returncode


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--config", default=str(ROOT / "configs" / "cpu.yaml"))
    parser.add_argument("--mock", action="store_true")
    parser.add_argument("--skip-wer", action="store_true")
    parser.add_argument("--skip-fanout", action="store_true")
    parser.add_argument("--skip-onnx", action="store_true")
    parser.add_argument("--max-samples", type=int, default=50)
    args = parser.parse_args()
    py = sys.executable
    mock = ["--mock"] if args.mock else []
    t0 = time.time()
    report = {
        "date": str(date.today()),
        "platform": platform.platform(),
        "config": args.config,
        "mock": args.mock,
        "steps": {},
    }

    if not args.skip_fanout:
        logger.info("=== Days 10–11: Fan-out bench ===")
        rc = run(
            [
                py,
                "-m",
                "fanout.multi_listener",
                "--config",
                args.config,
                "--bench",
                "--save-audio",
            ]
            + mock,
            timeout=1800,
        )
        report["steps"]["fanout"] = rc == 0

    if not args.skip_onnx:
        logger.info("=== Days 12–13: ONNX export + quant + Triton stage ===")
        rc = run(
            [
                py,
                "-m",
                "serving.export_onnx",
                "--size",
                "medium",
                "--quantize",
                "fp16,int8",
                "--no-real",
            ],
            timeout=600,
        )
        report["steps"]["onnx"] = rc == 0

    if not args.skip_wer:
        logger.info("=== Day 14: WER/CER (FLEURS + EN fixtures) ===")
        if args.mock:
            rc = run(
                [
                    py,
                    "-m",
                    "eval.wer_cer",
                    "--mock",
                    "--max-samples",
                    str(args.max_samples),
                ],
                timeout=600,
            )
        else:
            rc = run(
                [
                    py,
                    "-m",
                    "eval.wer_cer",
                    "--model-size",
                    "tiny",
                    "--device",
                    "cpu",
                    "--compute-type",
                    "int8",
                    "--max-samples",
                    str(args.max_samples),
                    "--english-fixtures",
                ],
                timeout=3600,
            )
        report["steps"]["wer"] = rc == 0
    else:
        report["steps"]["wer"] = "skipped"

    logger.info("=== Fill results.md ===")
    try:
        from scripts.fill_results import fill_results

        fill_results(ROOT)
        report["steps"]["results_md"] = True
    except Exception as exc:
        logger.warning("fill_results: %s", exc)
        report["steps"]["results_md"] = False

    report["wall_s"] = round(time.time() - t0, 1)
    out = ROOT / "eval" / "logs" / "days_10_14_report.json"
    out.write_text(json.dumps(report, indent=2), encoding="utf-8")
    print(json.dumps(report, indent=2))
    failed = [k for k, v in report["steps"].items() if v is False]
    if failed:
        raise SystemExit(f"Failed: {failed}")


if __name__ == "__main__":
    main()
