# Streaming Architecture & Latency Engineering Guide

This note summarizes how Luna Translator's open-source Go relay (`backend/community/` + `backend/providers/`) handles real-time speech-to-speech translation end to end, and how to measure reproducible latencies with your own provider credentials.

---

## 1. End-to-End Audio Pipeline

```text
Browser / iOS Mic (16 kHz mono PCM16 LE)
   │  binary WebSocket frames
   ▼
Go Relay (/ws/translate) ──► fans out up to 3 target languages concurrently
   │
   ├─► providers/lunapublic  (16 kHz PCM16 binary  -> float32 TTS -> 24 kHz PCM16)
   ├─► providers/openai      (continuous 16→24 kHz -> base64 PCM16 -> 24 kHz PCM16)
   └─► providers/aliyun      (16 kHz base64 PCM16  -> 24 kHz PCM16)
   │
   ▼
Normalized core.Event stream (source_update/done, translation_update/done, audio, audio_config)
   │
   ▼
Browser Web Audio / iOS AVAudioEngine playback + WAV archiving (/data/audio/<sessionId>/)
```

### Key Design Choices
1. **Uniform 16 kHz Client Wire Format**: Clients always capture and send `16 kHz` signed 16-bit little-endian mono PCM over binary WebSocket frames (capped at `32,000` bytes = `1.0 s` per frame). Provider-specific rate conversions happen exclusively inside the Go backend.
2. **Stateful `16 kHz → 24 kHz` Resampling (`backend/providers/openai/`)**: OpenAI Realtime expects `24 kHz` PCM16. The adapter performs continuous `3:2` linear interpolation carrying the trailing sample phase across chunk boundaries so arbitrary WebSocket chunk sizes (including odd sample counts) introduce zero clicks or sample drift.
3. **VAD Endpointing & Graceful Drain**:
   - **Web microphone controls**: WebSocket pause already sends a synthetic silent tail while leaving the session open. A normal Stop after captured audio sends 1.2 s of zeroed PCM before the `stop` frame, unless pause already flushed that turn. The browser keeps receiving final captions and audio until the relay finishes; ordinary Stop may silence live playback immediately, but keeps the final audio in history. Native clients (iOS, macOS and Android) retain their existing behavior. When adding a corresponding flush there, send silence before `stop` and wait for the relay’s terminal state, not just text completion.
   - **OpenAI Realtime**: Uses `server_vad` (`threshold: 0.5`, `prefix_padding_ms: 300`, `silence_duration_ms: 500`, `interrupt_response: false`) so speech pauses trigger incremental translation without cutting off previous translated speech. On client `stop`, if `>= 100 ms` of uncommitted audio remains, the adapter sends `input_audio_buffer.commit` + `response.create` and waits for `response.done` before emitting `state: finished`.
   - **Luna Public API**: Server-side VAD is opt-in via `LUNA_ENABLE_VAD=true` (60 s idle timeout; WebSocket pings do not reset audio activity).
   - **Maximum segment duration**: providers that only finalize on silence can keep one source segment open for minutes of continuous audio. The relay (`community/segment_cap.go`) tracks each provider stream's open segment on the input-audio clock. Once it exceeds `MAX_SEGMENT_SECONDS` (default `45`; `0` disables; `1`–`9` are raised to `10`) it emits a synthetic `source_done` at the last clause boundary (sentence/clause punctuation, else the last space; CJK text without punctuation is hard-cut at 2x the cap). The forced `segmentId` is `<providerId>-capN`, with relay-estimated `startMs`/`endMs`, and its `text` stays a prefix of the provider's running snapshot. When the provider later finalizes the utterance, its `source_done` is trimmed to the not-yet-committed tail (or dropped if empty), so text is neither lost nor duplicated. Segments that finish before the cap are forwarded unchanged. Only source captions are split; translation events are not rewritten.
4. **Independent Text & Audio Segment Numbering**: Translated speech chunks can arrive after `translation_done` for a given utterance. Both `lunapublic` and `openai` emit audio chunks tagged with `segmentId` and computed `audioDurationMs` independently from caption finalization, preventing audio truncation when the user clicks Stop (`community/stream.go` waits for all worker goroutines to drain before closing).
5. **Zero-GPU Deployment & Memory Guardrails**: All model inference stays behind the Go relay; credentials never leave the server. Per deployment, `community/stream.go` caps concurrent sessions at `4`, session lifetime at `30 min`, and archived PCM buffers at `64 MiB` per direction.

---

## 2. Provider Capability Matrix

| Provider (`id`) | Auth Env Vars | Input PCM Sent Upstream | Output Audio Rate | Source Languages | Target Languages (Audio) | Best Fit |
| :--- | :--- | :--- | :---: | :---: | :---: | :--- |
| **`openai`** (`backend/providers/openai`) | `OPENAI_API_KEY` | `24 kHz` PCM16 (auto-resampled from `16 kHz`) | `24 kHz` | 18 languages (`en`, `zh`, `ja`, `ko`, `de`, `fr`, ...) | 18 languages (all with audio) | Global BYOK, instant self-hosting |
| **`luna`** (`backend/providers/lunapublic`) | `LUNA_API_KEY` | `16 kHz` PCM16 binary | Provider-reported (e.g. `24 kHz`) | `zh`, `en` | 19 languages (incl. Cantonese `yue` audio) | Dedicated simultaneous interpreting + hotwords |
| **`aliyun`** (`backend/providers/aliyun`) | `DASHSCOPE_API_KEY` + `DASHSCOPE_WORKSPACE_ID` | `16 kHz` PCM16 base64 | `24 kHz` | 9 languages (`zh`, `en`, `de`, `es`, `it`, `sv`, `fr`, `nl`, `da`) | 18 languages (17 with audio; `sw` text-only) | European inputs + DashScope workspaces |
| **`demo`** (built-in) | `DEMO_MODE=true` | Local fixture | `16 kHz` | `zh`, `en` | 18 languages (simulated) | Offline UI & protocol verification |

---

## 3. Reproducible Latency Measurement

Because real-world TTFT (Time to First Translated Text) and TTFA (Time to First Translated Audio) depend heavily on your geographic distance to the upstream WebSocket endpoint, network proxy, and VAD `silence_duration_ms`, Luna Translator does not publish synthetic benchmark numbers from mock servers.

To measure real end-to-end latency on your own deployment:
1. Start the backend with your chosen provider (`DEMO_MODE=false` + `OPENAI_API_KEY` or `LUNA_API_KEY`).
2. Verify adapter unit & protocol integrity (zero external network needed):
   ```sh
   go -C backend test -race ./...
   ```
3. Stream a real speech sample (for example `solutions/classroom/source-zh.wav` or your own 16 kHz mono WAV) through `/ws/translate` and record timestamps for:
   - `t0`: first speech PCM frame sent
   - `t_src`: first `source_update` / `source_done`
   - `t_txt`: first `translation_update` / `translation_done` (**TTFT** = `t_txt - t0`)
   - `t_aud`: first `audio` frame (**TTFA** = `t_aud - t0`)
   - `t_end`: `state: finished` after `stop` (**drain latency**)
4. For `luna` v3 direct API verification, see `examples/quickstart/README.en.md` and `docs/validation.md`. On the repository's verified `13.81 s` Mandarin lecture sample ([solutions/classroom/validation.md](../solutions/classroom/validation.md#live-v3-validation)), Luna v3 completed the full session (including connection setup, real-time playback streaming, and finalization) in `14.61 s` (`-text-only`, `+0.80 s` tail overhead) and `15.03 s` (`-voice michael`, `+1.22 s` tail overhead including `7.76 s` of `24 kHz` mono PCM16 translated speech).
