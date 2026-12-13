# Demo video checklist (2 minutes)

Record this for interviews. Repo: `speech-relay`.

## Setup

```bash
cd ~/Documents/dev/speech-relay
source .venv/bin/activate
```

## Shot 1 — Live WebRTC (45s)

```bash
python -m transport.webrtc_server --config configs/cpu.yaml
```

1. Open `http://localhost:8080`
2. Click **Start mic**, allow microphone
3. Speak clearly: *"Hello. Thank you very much."*
4. Pause ~0.5s (VAD end-of-speech)
5. Hear Hindi TTS back (edge-tts)
6. Show session log + mic meter in UI

## Shot 2 — Fan-out (45s)

```bash
python -m fanout.multi_listener --config configs/cpu.yaml \
  --file eval/fixtures/pipeline_demo.wav --save-audio
```

Show terminal output with **two listeners** from one ASR stream:

| Listener | Example |
|----------|---------|
| L0 Hindi | Thank you very much. → बहुत बहुत धन्यवाद. |
| L1 Spanish | Thank you very much. → Muchas gracias. |

Mention: shared ASR, concurrent asyncio MT+TTS, `parallel_efficiency ≈ 1.5`.

## Shot 3 — Numbers (30s)

Open `eval/results.md` and point at:

- E2E p50 / mean latency table
- VAD vs fixed **~24%** E2E reduction
- Fan-out table (2 languages)
- ONNX int8 TTS latency reduction
- English fixture WER

## Optional — one-liner recap for voiceover

> Real-time speech-to-speech over WebRTC: faster-whisper ASR, Silero VAD, OPUS machine translation, neural TTS, with fan-out to multiple listeners and measured hop latency.

## Do not

- Invent latency/WER numbers live
- Run `--mock` in the recorded demo
- Claim IndicTrans2/Coqui if you used the CPU profile (OPUS + edge-tts) — be precise
