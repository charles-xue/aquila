# speech-relay

**Real-time speech-to-speech translation pipeline**  
`faster-whisper` · `IndicTrans2` · `Coqui TTS` · `aiortc` (WebRTC) · ONNX Runtime · `asyncio`

Live mic audio → streaming ASR → machine translation → speech synthesis → audio back to the browser. One ASR stream can fan out to N concurrent listeners with independent target languages.

```
┌─────────┐   WebRTC    ┌──────────┐   VAD    ┌─────┐   text   ┌────┐  text  ┌─────┐  PCM
│ Browser │────────────▶│ aiortc   │────────▶│ ASR │────────▶│ MT │──────▶│ TTS │──┐
│  mic    │◀────────────│ server   │◀────────┴─────┘         └────┘       └─────┘  │
└─────────┘   audio out └──────────┘                                                │
                              ▲          fan-out: same transcript → N× (MT+TTS)     │
                              └─────────────────────────────────────────────────────┘
```

## Why this project

Most “speech translation” demos stop at file-in / file-out. This repo is structured for the signal that hiring loops actually care about:

1. **Streaming** segmentation (Silero-VAD vs fixed window)
2. **Live transport** (WebRTC, not wav files)
3. **Fan-out** (one ASR → N translation targets)
4. **Measured** latency + WER (not vibes)

Resume bullets (fill `[X]` only after you measure — see `eval/results.md`):

```
Real-time Speech-to-Speech Translation Pipeline — github.com/csy20/speech-relay
faster-whisper · IndicTrans2 · Coqui TTS · aiortc (WebRTC) · ONNX Runtime · asyncio
• Built end-to-end streaming ASR→MT→TTS pipeline over WebRTC, delivering live translated
  audio with [X]ms end-to-end latency across [N] Indian languages.
• Implemented VAD-triggered segmentation (Silero-VAD) vs fixed-window flushing, reducing
  [WER/latency] by [X]% through tuned buffering strategy.
• Designed fan-out architecture serving one ASR stream to N concurrent listeners with
  independent per-user translation targets and synthesis.
• Quantized [ASR/TTS] model to ONNX Runtime fp16, cutting inference latency [X]% with
  [Y]% WER degradation.
• Built evaluation harness tracking WER/CER (FLEURS Hindi) and per-hop latency across
  the full pipeline.
```

## Repo layout

```
speech-relay/
├── asr/
│   ├── stream.py          # faster-whisper + chunked inference
│   └── vad.py             # silero-vad segmentation, flush logic
├── translate/
│   └── indictrans2.py     # MT wrapper, batch + streaming modes
├── tts/
│   ├── synth.py           # Coqui VITS / XTTS baseline
│   └── matcha.py          # flow-matching TTS (stretch)
├── transport/
│   └── webrtc_server.py   # aiortc, mic in / audio out
├── pipeline/
│   └── relay.py           # async ASR→MT→TTS + hop latency logger
├── serving/
│   ├── export_onnx.py     # ONNX export + quantization benches
│   └── triton_config/     # optional Triton model repo
├── fanout/
│   └── multi_listener.py  # one ASR stream → N translation targets
├── eval/
│   ├── latency_bench.py   # per-hop latency, VAD vs fixed
│   ├── wer_cer.py         # FLEURS / fixture WER-CER
│   └── results.md         # numbers you quote in interviews
├── demo/web_client/       # minimal HTML/JS WebRTC client
└── configs/default.yaml
```

## Build status (Days 1–14)

| Days | Deliverable | Command |
|------|-------------|---------|
| 1–3 | Real faster-whisper + Silero VAD, VAD vs fixed | `python -m asr.cli --config configs/cpu.yaml --compare` |
| 4–6 | ASR→MT→TTS hop latency + streaming MT | `python -m pipeline.cli --config configs/cpu.yaml --bench --save-audio` |
| 7–9 | Live WebRTC mic → translated audio | `python -m transport.webrtc_server --config configs/cpu.yaml` |
| 10–11 | Fan-out: 1 ASR → N MT/TTS listeners | `python -m fanout.multi_listener --config configs/cpu.yaml --bench` |
| 12–13 | ONNX fp16/int8 + Triton stage | `python -m serving.export_onnx --size medium` |
| 14 | WER/CER + writeup | `python -m eval.wer_cer --english-fixtures --max-samples 50` |

**One-shot:** `make days1-9` · `make days10-14`  
**Numbers:** **[eval/results.md](eval/results.md)** · **Demo:** **[DEMO.md](DEMO.md)**

CPU profile (`configs/cpu.yaml`): `faster-whisper tiny/int8` · OPUS-MT (en-hi / en-es) · `edge-tts`.  
GPU profile (`configs/default.yaml`): larger whisper · IndicTrans2 · Coqui/edge.

## Quick start (real models, CPU)

```bash
cd ~/Documents/dev/speech-relay
python3 -m venv .venv && source .venv/bin/activate
pip install -U pip
pip install -r requirements.txt

# Generate speech fixtures
python scripts/make_speech_fixture.py

# Days 1–3
python -m asr.cli --config configs/cpu.yaml --file eval/fixtures/hello_thanks.wav
python -m asr.cli --config configs/cpu.yaml --compare

# Days 4–6
python -m pipeline.cli --config configs/cpu.yaml --file eval/fixtures/pipeline_demo.wav --save-audio
python -m pipeline.cli --config configs/cpu.yaml --bench

# Days 7–9
python -m transport.webrtc_server --config configs/cpu.yaml
# open http://localhost:8080 → Start mic → speak English → hear Hindi
```

## Mock mode (no model downloads)

```bash
python -m fanout.multi_listener --mock --save-audio
python -m eval.latency_bench --mock --repeats 10
python -m transport.webrtc_server --mock
```

## Full stack (GPU / IndicTrans2 + Coqui)

```bash
pip install -r requirements.txt
pip install TTS  # Coqui, optional

# Edit configs/default.yaml for GPU models, then:
python -m transport.webrtc_server --config configs/default.yaml
python -m eval.wer_cer --max-samples 200   # FLEURS hi_in (Days 12–14)
```

### Config knobs (`configs/default.yaml`)

| Section | Key knobs |
|---------|-----------|
| `vad.mode` | `vad` or `fixed` — A/B for latency + WER |
| `asr.model_size` | `tiny` / `base` / `small` / … |
| `mt.model_name` | IndicTrans2 HF id, or `mock` |
| `tts.backend` | `coqui` / `matcha` / `mock` |
| `fanout.targets` | list of `{lang, tts_lang, label}` |
| `webrtc.port` | default `8080` |

## Build order (2 weeks)

| Days | Focus | Commands |
|------|--------|----------|
| 1–3 | ASR + VAD | `latency_bench`, compare `vad` vs `fixed` |
| 4–6 | MT + TTS + pipeline | `pipeline.relay`, hop CSV |
| 7–9 | WebRTC | `webrtc_server` + `demo/web_client` |
| 10–11 | Fan-out | `multi_listener` two languages |
| 12–13 | ONNX / Triton | `export_onnx`, optional Triton |
| 14 | Eval + writeup | `wer_cer`, fill `results.md`, record demo |

## Evaluation

See **[eval/results.md](eval/results.md)** for tables to fill after measuring.

```bash
python -m eval.latency_bench --mock --repeats 20
python -m eval.wer_cer --max-samples 200
python -m serving.export_onnx --no-real
```

**Do not invent `[X]` numbers.** Interviewers will ask how you measured them.

## WebRTC demo video checklist

1. `python -m transport.webrtc_server` (or `--mock` for dry run)
2. Browser → `http://localhost:8080`
3. Start mic → speak English → hear translated speech
4. Second terminal: `python -m fanout.multi_listener --mic --duration 30` for dual-language fan-out
5. Record 2 minutes: UI + terminal latency logs

## Design notes

- **Segmentation owns latency.** VAD flush on silence reduces dead air vs fixed 1 s windows; max-speech force-flush avoids stuck buffers.
- **Cascade S2ST.** ASR→MT→TTS is simpler to swap and evaluate per hop than end-to-end speech MT. Streaming MT re-translates partials when `mt.streaming: true`.
- **Fan-out cost model.** ASR is shared; MT+TTS scale with listeners — matches multi-user product constraints.
- **ONNX honesty.** `faster-whisper` is CTranslate2 under the hood. Export path quantizes a torch encoder stub (or openai-whisper encoder if available). Say this clearly when discussing serving.

## License

MIT
