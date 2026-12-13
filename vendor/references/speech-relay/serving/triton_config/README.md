# Triton model repository

Optional Day 12–13 stretch: serve exported ONNX models via NVIDIA Triton.

## Layout

```
triton_config/
├── asr_encoder/
│   ├── config.pbtxt
│   └── 1/
│       └── model.onnx    # copy from ../onnx/asr_stub_fp32.onnx
└── tts_decoder/
    ├── config.pbtxt
    └── 1/
        └── model.onnx    # copy from ../onnx/tts_stub_fp32.onnx
```

## Setup

```bash
# 1. Export ONNX stubs
python -m serving.export_onnx --no-real

# 2. Stage model versions
mkdir -p serving/triton_config/asr_encoder/1 serving/triton_config/tts_decoder/1
cp serving/onnx/asr_stub_fp32.onnx serving/triton_config/asr_encoder/1/model.onnx
cp serving/onnx/tts_stub_fp32.onnx serving/triton_config/tts_decoder/1/model.onnx

# 3. Run Triton
docker run --rm -p8000:8000 -p8001:8001 -p8002:8002 \
  -v "$PWD/serving/triton_config:/models" \
  nvcr.io/nvidia/tritonserver:24.01-py3 \
  tritonserver --model-repository=/models
```

## Sanity check

```bash
curl -s localhost:8000/v2/health/ready
curl -s localhost:8000/v2/models/asr_encoder | jq .
```

The live WebRTC pipeline does **not** require Triton — ONNX Runtime local
inference is the default optimization path.
