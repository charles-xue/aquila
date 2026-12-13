.PHONY: help mock-fanout mock-bench mock-onnx mock-wer mock-webrtc test install-min install-full days1-9 fixtures asr-compare pipeline-bench webrtc

help:
	@echo "speech-relay targets:"
	@echo "  make install-min   # numpy/torch/onnx/aiortc for mock demos"
	@echo "  make install-full  # full requirements.txt"
	@echo "  make test          # offline smoke tests"
	@echo "  make fixtures      # generate speech WAVs (Days 1–3)"
	@echo "  make days1-9       # full Days 1–9 pipeline (real models, CPU)"
	@echo "  make asr-compare   # VAD vs fixed ASR latency"
	@echo "  make pipeline-bench# ASR→MT→TTS hop latency"
	@echo "  make webrtc        # live demo http://localhost:8080"
	@echo "  make mock-fanout / mock-bench / mock-onnx / mock-wer / mock-webrtc"

install-min:
	pip install -U pip
	pip install numpy scipy soundfile pyyaml aiohttp av aiortc torch onnx onnxruntime onnxscript pytest

install-full:
	pip install -U pip
	pip install -r requirements.txt

test:
	python -m pytest tests/test_smoke.py -v

mock-fanout:
	python -m fanout.multi_listener --mock --save-audio

mock-bench:
	python -m eval.latency_bench --mock --repeats 20

mock-onnx:
	python -m serving.export_onnx --no-real

mock-wer:
	python -m eval.wer_cer --mock --max-samples 50

mock-webrtc:
	python -m transport.webrtc_server --mock

fixtures:
	python scripts/make_speech_fixture.py --all

days1-9:
	python scripts/run_days_1_9.py --config configs/cpu.yaml

asr-compare:
	python -m asr.cli --config configs/cpu.yaml --compare

pipeline-bench:
	python -m pipeline.cli --config configs/cpu.yaml --bench --save-audio

webrtc:
	python -m transport.webrtc_server --config configs/cpu.yaml

days10-14:
	python scripts/run_days_10_14.py --config configs/cpu.yaml --max-samples 50

fanout-bench:
	python -m fanout.multi_listener --config configs/cpu.yaml --bench --save-audio

onnx-bench:
	python -m serving.export_onnx --size medium --quantize fp16,int8 --no-real

wer:
	python -m eval.wer_cer --model-size tiny --device cpu --compute-type int8 --max-samples 50 --english-fixtures
