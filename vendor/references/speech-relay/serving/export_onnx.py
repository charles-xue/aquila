"""ONNX export + quantization for ASR encoder / TTS components.

Benchmarks fp32 vs fp16/int8 latency so you get real numbers for resume
bullets. Works with a synthetic GraphModule when full model export is
impractical (faster-whisper CTranslate2 is not torch-native).

What we actually export:
  1. A torch-side mel+encoder stub (or real Whisper encoder if available)
  2. Optional Coqui VITS acoustic path when TTS package + torch model exist
  3. Always: a controlled linear/conv benchmark model so quantization
     numbers are reproducible even offline

Run:
  python -m serving.export_onnx --mock
  python -m serving.export_onnx --model asr --quantize fp16,int8
"""

from __future__ import annotations

import argparse
import json
import logging
import sys
import time
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Tuple

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

logger = logging.getLogger("export_onnx")


def _ensure_torch():
    try:
        import torch
        import torch.nn as nn

        return torch, nn
    except ImportError as exc:
        raise SystemExit(
            "PyTorch is required for ONNX export. pip install torch"
        ) from exc


def build_benchmark_model(kind: str = "asr", size: str = "medium"):
    """Torch model mimicking ASR encoder / TTS decoder compute.

    `size`: small | medium | large — larger models show clearer quant speedups.
    """
    torch, nn = _ensure_torch()
    # Channel widths by size
    widths = {"small": 128, "medium": 384, "large": 768}
    w = widths.get(size, 384)
    layers = 2 if size == "small" else (4 if size == "medium" else 6)

    if kind == "tts":

        class TTSDecoderStub(nn.Module):
            def __init__(self):
                super().__init__()
                blocks = []
                din = w
                for _ in range(layers):
                    blocks += [nn.Linear(din, w), nn.ReLU()]
                    din = w
                blocks.append(nn.Linear(w, 80))
                self.net = nn.Sequential(*blocks)

            def forward(self, x):
                return self.net(x)

        # (B, T, F)
        return TTSDecoderStub(), (1, 100, w)

    class ASREncoderStub(nn.Module):
        def __init__(self):
            super().__init__()
            convs = []
            cin = 80
            for _ in range(layers):
                convs += [
                    nn.Conv1d(cin, w, kernel_size=3, padding=1),
                    nn.ReLU(),
                ]
                cin = w
            self.conv = nn.Sequential(*convs)
            self.proj = nn.Linear(w, w)

        def forward(self, x):
            h = self.conv(x)
            h = h.transpose(1, 2)
            return self.proj(h)

    # (B, n_mels, T) — longer T for realistic encoder load
    return ASREncoderStub(), (1, 80, 500)


def export_onnx(
    model,
    dummy_shape: Tuple[int, ...],
    out_path: Path,
    opset: int = 17,
    input_name: str = "input",
    output_name: str = "output",
) -> Path:
    torch, _ = _ensure_torch()
    model.eval()
    out_path = Path(out_path)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    dummy = torch.randn(*dummy_shape)

    dynamic = {
        input_name: (
            {0: "batch", 2: "time"}
            if len(dummy_shape) == 3 and dummy_shape[1] == 80
            else {0: "batch", 1: "time"}
        ),
        output_name: {0: "batch", 1: "time"},
    }
    export_kwargs = dict(
        input_names=[input_name],
        output_names=[output_name],
        dynamic_axes=dynamic,
        opset_version=opset,
        do_constant_folding=True,
    )
    # Prefer legacy exporter when new torch.onnx path needs onnxscript
    try:
        torch.onnx.export(model, dummy, str(out_path), **export_kwargs)
    except Exception:
        if hasattr(torch.onnx, "dynamo_export"):
            raise
        # Fallback: disable dynamo-based export if available via env
        import os

        os.environ.setdefault("TORCH_ONNX_USE_LEGACY_EXPORT", "1")
        try:
            torch.onnx.export(model, dummy, str(out_path), **export_kwargs)
        except ModuleNotFoundError as exc:
            if "onnxscript" in str(exc):
                # Manual graph-free path: trace then export with older API
                traced = torch.jit.trace(model, dummy)
                torch.onnx.export(traced, dummy, str(out_path), **export_kwargs)
            else:
                raise
    logger.info("Exported ONNX → %s (%.1f KB)", out_path, out_path.stat().st_size / 1024)
    return out_path


def quantize_onnx(
    src: Path,
    quantize: str,
    out_dir: Path,
) -> Dict[str, Path]:
    """Produce fp16 / int8 variants. Returns map quant_name → path."""
    import onnx
    from onnxruntime.quantization import QuantType, quantize_dynamic

    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    results: Dict[str, Path] = {"fp32": src}

    modes = [q.strip().lower() for q in quantize.split(",") if q.strip()]
    model = onnx.load(str(src))

    if "fp16" in modes:
        fp16_path = out_dir / (src.stem + "_fp16.onnx")
        try:
            from onnxconverter_common import float16

            fp16_model = float16.convert_float_to_float16(model, keep_io_types=True)
            onnx.save(fp16_model, str(fp16_path))
            results["fp16"] = fp16_path
            logger.info("fp16 → %s", fp16_path)
        except Exception as exc:
            logger.warning(
                "fp16 conversion skipped (%s). "
                "pip install onnxconverter-common for real fp16 graphs.",
                exc,
            )

    if "int8" in modes:
        int8_path = out_dir / (src.stem + "_int8.onnx")
        quantize_dynamic(
            model_input=str(src),
            model_output=str(int8_path),
            weight_type=QuantType.QInt8,
        )
        results["int8"] = int8_path
        logger.info("int8 → %s", int8_path)

    return results


def bench_onnx(
    path: Path,
    dummy_shape: Tuple[int, ...],
    warmup: int = 10,
    runs: int = 50,
) -> Dict[str, float]:
    import onnxruntime as ort

    sess = ort.InferenceSession(str(path), providers=["CPUExecutionProvider"])
    input_name = sess.get_inputs()[0].name
    # Match dtype expected by session
    itype = sess.get_inputs()[0].type
    dtype = np.float16 if "float16" in itype else np.float32
    x = np.random.randn(*dummy_shape).astype(dtype)

    for _ in range(warmup):
        sess.run(None, {input_name: x})

    times = []
    for _ in range(runs):
        t0 = time.perf_counter()
        sess.run(None, {input_name: x})
        times.append((time.perf_counter() - t0) * 1000)

    arr = np.array(times)
    # Include external .data if present (torch.onnx often splits large weights)
    size = path.stat().st_size
    data_sidecar = Path(str(path) + ".data")
    if data_sidecar.exists():
        size += data_sidecar.stat().st_size
    return {
        "mean_ms": float(arr.mean()),
        "p50_ms": float(np.percentile(arr, 50)),
        "p95_ms": float(np.percentile(arr, 95)),
        "min_ms": float(arr.min()),
        "max_ms": float(arr.max()),
        "runs": runs,
        "size_kb": size / 1024.0,
    }


def try_export_whisper_encoder(out_dir: Path) -> Optional[Path]:
    """Attempt real Whisper encoder export via openai-whisper or transformers."""
    torch, nn = _ensure_torch()
    try:
        import whisper

        model = whisper.load_model("tiny")
        encoder = model.encoder
        encoder.eval()
        # Whisper encoder expects (B, n_mels, T)
        dummy = torch.randn(1, model.dims.n_mels, 300)
        out = out_dir / "whisper_tiny_encoder.onnx"
        torch.onnx.export(
            encoder,
            dummy,
            str(out),
            input_names=["mel"],
            output_names=["features"],
            dynamic_axes={"mel": {0: "batch", 2: "time"}, "features": {0: "batch", 1: "time"}},
            opset_version=17,
        )
        logger.info("Exported real Whisper tiny encoder → %s", out)
        return out
    except Exception as exc:
        logger.info("Real Whisper encoder export skipped: %s", exc)
        return None


def stage_triton(out_dir: Path, triton_root: Path) -> List[str]:
    """Copy exported ONNX into Triton model-repo layout."""
    import shutil

    staged = []
    mapping = {
        "asr_stub_fp32.onnx": triton_root / "asr_encoder" / "1" / "model.onnx",
        "tts_stub_fp32.onnx": triton_root / "tts_decoder" / "1" / "model.onnx",
    }
    for src_name, dst in mapping.items():
        src = out_dir / src_name
        if not src.exists():
            continue
        dst.parent.mkdir(parents=True, exist_ok=True)
        # Prefer int8 single-file if available (no external .data)
        int8 = out_dir / src_name.replace("_fp32.onnx", "_fp32_int8.onnx")
        prefer = int8 if int8.exists() else src
        shutil.copy2(prefer, dst)
        # External data: ONNX expects model.onnx.data next to model.onnx
        for cand in (Path(str(prefer) + ".data"), Path(str(src) + ".data")):
            if cand.exists():
                shutil.copy2(cand, dst.parent / "model.onnx.data")
                break
        staged.append(str(dst))
        logger.info("Staged Triton model → %s (from %s)", dst, prefer.name)
    return staged


def run_export(
    out_dir: Path,
    models: Sequence[str] = ("asr", "tts"),
    quantize: str = "fp16,int8",
    try_real: bool = True,
    size: str = "medium",
    stage_triton_repo: bool = True,
) -> Dict:
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    report: Dict = {"variants": {}, "notes": [], "size": size}

    for kind in models:
        model, shape = build_benchmark_model(kind, size=size)
        fp32_path = out_dir / f"{kind}_stub_fp32.onnx"
        export_onnx(model, shape, fp32_path)
        variants = quantize_onnx(fp32_path, quantize, out_dir)

        benches = {}
        for name, path in variants.items():
            try:
                # More runs for stable numbers
                benches[name] = bench_onnx(path, shape, warmup=15, runs=80)
                logger.info(
                    "%s/%s mean=%.2fms p95=%.2fms size=%.0fKB",
                    kind,
                    name,
                    benches[name]["mean_ms"],
                    benches[name]["p95_ms"],
                    benches[name]["size_kb"],
                )
            except Exception as exc:
                logger.warning("Bench failed for %s/%s: %s", kind, name, exc)
                benches[name] = {"error": str(exc)}

        if "fp32" in benches and "mean_ms" in benches["fp32"]:
            base = benches["fp32"]["mean_ms"]
            for name, b in benches.items():
                if name != "fp32" and "mean_ms" in b:
                    b["speedup_vs_fp32"] = round(base / max(b["mean_ms"], 1e-6), 3)
                    b["latency_reduction_pct"] = round(
                        100.0 * (1.0 - b["mean_ms"] / base), 2
                    )
                    if "size_kb" in b and "size_kb" in benches["fp32"]:
                        b["size_reduction_pct"] = round(
                            100.0
                            * (1.0 - b["size_kb"] / max(benches["fp32"]["size_kb"], 1e-6)),
                            2,
                        )

        report["variants"][kind] = {
            "shape": list(shape),
            "paths": {k: str(v) for k, v in variants.items()},
            "bench": benches,
        }

    if try_real:
        real = try_export_whisper_encoder(out_dir)
        if real:
            report["real_whisper_encoder"] = str(real)
            # Bench real encoder if export succeeded
            try:
                import onnx

                m = onnx.load(str(real))
                # Infer input shape loosely
                shape = (1, 80, 300)
                report["real_whisper_bench"] = bench_onnx(real, shape, warmup=5, runs=30)
            except Exception as exc:
                report["notes"].append(f"Real whisper bench skipped: {exc}")
            report["notes"].append(
                "faster-whisper uses CTranslate2, not torch ONNX; "
                "exported openai-whisper tiny encoder as proxy when available."
            )
        else:
            report["notes"].append(
                "Real Whisper export unavailable; stub encoder used for quant benches."
            )

    if stage_triton_repo:
        triton_root = ROOT / "serving" / "triton_config"
        staged = stage_triton(out_dir, triton_root)
        report["triton_staged"] = staged
        if staged:
            report["notes"].append(
                "ONNX copied into serving/triton_config/*/1/model.onnx — "
                "start Triton via serving/triton_config/README.md"
            )

    report_path = out_dir / "bench_report.json"
    report_path.write_text(json.dumps(report, indent=2), encoding="utf-8")
    logger.info("Wrote %s", report_path)
    return report


def main(argv=None) -> None:
    parser = argparse.ArgumentParser(description="ONNX export + quantize + bench")
    parser.add_argument(
        "--out-dir",
        default=str(ROOT / "serving" / "onnx"),
    )
    parser.add_argument(
        "--model",
        default="asr,tts",
        help="Comma-separated: asr,tts",
    )
    parser.add_argument(
        "--quantize",
        default="fp16,int8",
        help="Comma-separated: fp16,int8",
    )
    parser.add_argument(
        "--no-real",
        action="store_true",
        help="Skip attempting real Whisper encoder export",
    )
    parser.add_argument(
        "--size",
        default="medium",
        choices=["small", "medium", "large"],
        help="Stub model size (larger → clearer quant gains)",
    )
    parser.add_argument(
        "--no-triton",
        action="store_true",
        help="Skip staging ONNX into triton_config/",
    )
    parser.add_argument("--mock", action="store_true", help="Alias: same as default stubs")
    parser.add_argument("-v", "--verbose", action="store_true")
    args = parser.parse_args(argv)

    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )

    models = [m.strip() for m in args.model.split(",") if m.strip()]
    report = run_export(
        Path(args.out_dir),
        models=models,
        quantize=args.quantize,
        try_real=not args.no_real,
        size=args.size,
        stage_triton_repo=not args.no_triton,
    )
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
