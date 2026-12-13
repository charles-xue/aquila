# Model Providers & Realtime Protocol

[简体中文](providers.md) · **English**

Luna Translator's open-source community edition ships the Web client, iOS client, and Go relay backend. Model credentials always stay on the Go backend and are never exposed to browsers or mobile clients.

---

## Option 1: Luna Public API (Recommended — Dedicated Interpreting)

API docs & key access: https://simultrans.lunalabs.cn/api-docs (**14 input languages, 19 output languages**, including Cantonese `yue` audio, structured terminology hotwords, and optional VAD; join [Issue #90](https://github.com/VUILabsAI/Luna-Translator/issues/90) to compare providers and contribute benchmark datasets).

```dotenv
DEMO_MODE=false
LUNA_API_KEY=your-luna-api-key
LUNA_WS_URL=wss://simultrans.lunalabs.cn/v1/realtime/translate
LUNA_ENABLE_VAD=false
LUNA_HOTWORDS='[{"source":"West Lake","target":"西湖"}]'
```

- Adapter location: `backend/providers/lunapublic/`. Sends `action=start` (`source_lang`, `target_lang`, `enable_tts=true`, `tts_backend=lunasi-tts-sc`, `voice_mode=preset`, `voice=avery`), streams `16 kHz` mono PCM16 binary frames (max 1 s per frame), and finishes with `action=finish`.
- The [Luna Public API](https://simultrans.lunalabs.cn/api-docs) supports **14 input languages and 19 output languages** (including Cantonese `yue` text + audio).
- `LUNA_HOTWORDS` accepts up to 20 structured `{"source","target"}` pairs (1–50 characters each).

- `MAX_SEGMENT_SECONDS` (all providers, default `45`) bounds how long one live source caption segment can stay open during continuous non-silent audio. `0` disables the cap; `1`–`9` are raised to `10`. See `docs/engineering-streaming.md`.

---

## Option 2: OpenAI Realtime API (Global BYOK)

Any developer with an OpenAI API key can run real-time speech-to-speech translation locally in under a minute without a GPU.

### 1. Configure `.env`

```dotenv
DEMO_MODE=false
OPENAI_API_KEY=sk-...
# Optional overrides (defaults shown below)
OPENAI_REALTIME_MODEL=gpt-realtime
OPENAI_REALTIME_VOICE=alloy
OPENAI_TRANSCRIBE_MODEL=gpt-4o-mini-transcribe
OPENAI_REALTIME_URL=wss://api.openai.com/v1/realtime
```

### 2. Start the workspace

```sh
./start.sh
# or directly with Docker Compose:
docker compose up --build -d --wait
```

When `DEMO_MODE=false` and `OPENAI_API_KEY` is set:
- The Go backend registers the `openai` provider automatically and advertises it via `GET /api/config`.
- If `LUNA_API_KEY` is empty, `defaultProvider` automatically becomes `openai`.
- If both `LUNA_API_KEY` and `OPENAI_API_KEY` are configured, users can switch providers in the Web/iOS workspace settings.

### How the OpenAI Realtime adapter works (`backend/providers/openai/`)
- **Audio resampling**: Community Web and iOS clients stream `16 kHz` mono PCM16 little-endian audio. The adapter continuously upsamples `16 kHz → 24 kHz` PCM16 (exact `3:2` ratio carrying sample state across chunk boundaries) before sending `input_audio_buffer.append`.
- **Session setup**: Connects to the GA OpenAI Realtime WebSocket endpoint (`wss://api.openai.com/v1/realtime?model=...`) with `Authorization: Bearer <OPENAI_API_KEY>` (respecting `MODEL_HTTPS_PROXY` / `HTTPS_PROXY`) and sends a `session.update` configuring `server_vad`, parallel source transcription (`gpt-4o-mini-transcribe`), and strict simultaneous-interpreter instructions.
- **Output streaming**: Emits `audio_config` at `24000 Hz`, streams `source_update`/`source_done` and `translation_update`/`translation_done` captions, and relays `24 kHz` PCM16 translated speech frames (`audio`) that are also archived as `output-<lang>.wav`.
- **Supported languages**:
  - **Source**: `zh`, `en`, `ja`, `ko`, `de`, `fr`, `ru`, `pt`, `es`, `it`, `ar`, `id`, `vi`, `th`, `tr`, `nl`, `sv`, `da`
  - **Target (text + speech)**: `zh`, `en`, `ja`, `ko`, `de`, `fr`, `ru`, `pt`, `es`, `it`, `ar`, `id`, `vi`, `th`, `ms`, `ur`, `tr`, `sw`
- **Custom gateways / Azure OpenAI**: Override `OPENAI_REALTIME_URL` with any OpenAI Realtime-compatible `wss://` endpoint.

---

## Option 3: Google Gemini Live API (Global BYOK)

Any developer with a Gemini API key can run real-time speech-to-speech translation with the `gemini-4-live-translate` model.

```dotenv
DEMO_MODE=false
GEMINI_API_KEY=...
# Optional overrides (defaults shown below)
GEMINI_LIVE_MODEL=gemini-4-live-translate
GEMINI_LIVE_VOICE=
GEMINI_LIVE_URL=wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent
```

When `DEMO_MODE=false` and `GEMINI_API_KEY` is set, the Go backend registers the `gemini` provider (label `Gemini Live`) and advertises it via `GET /api/config`. It becomes the default provider when no earlier provider (`luna`, `openai`) is ready.

### How the Gemini Live adapter works (`backend/providers/gemini/`)
- **Session setup**: Opens the `BidiGenerateContent` WebSocket (the key is sent as the `key` query parameter and is never logged or included in errors) and sends a `setup` message with `generationConfig.translationConfig.targetLanguageCode` and top-level `inputAudioTranscription` / `outputAudioTranscription`. Audio is sent only after `setupComplete`.
- **One session per target language**: Gemini translates into a single target language per session, so the relay opens one upstream session per requested target.
- **Audio**: Community clients' `16 kHz` mono PCM16 is forwarded as-is (`audio/pcm;rate=16000`, no resampling). Translated speech arrives as `24 kHz` PCM16 (`audio_config` is `24000 Hz`). On stop the adapter sends `audioStreamEnd` and drains: it waits for a short idle window (3 s), or a longer first-response grace (8 s) if audio was sent after the last finished turn, never beyond a 30 s maximum. A generation still incomplete at the maximum, or cut off by a normal close before `turnComplete`, is reported as an error rather than a clean finish. `echoTargetLanguage` is `false`, so when the input is already in the target language Gemini may stay silent (no translated audio or captions) instead of repeating it.
- **Captions**: `inputTranscription` / `outputTranscription` chunks become `source_update` / `translation_update`, and are committed as `source_done` / `translation_done` at `turnComplete` or `interrupted` (`generationComplete` does not close a segment, and an interrupted segment keeps its ID until `turnComplete` or the next generation; remaining drafts are flushed when the drain ends). A malformed JSON frame is reported as a sanitized protocol error; unknown fields are ignored.
- **Voice**: By default Gemini mirrors each speaker's voice. Set `GEMINI_LIVE_VOICE` (for example `Kore`) to use one preset voice for every speaker. Gemini Live Translate supports translation-specific system instructions at setup but not tools; this adapter currently sets none. `GEMINI_LIVE_URL` may use `ws://` only for loopback hosts because the key travels in the query string; upstream error text is scrubbed of the key before it is surfaced.
- **Languages**: Source language is auto-detected; Luna codes are mapped to BCP-47 (`zh` → `zh-Hans`, `pt` → `pt-BR`). Targets: `zh`, `en`, `ja`, `ko`, `de`, `fr`, `ru`, `pt`, `es`, `it`, `ar`, `id`, `vi`, `th`, `ms`, `ur`, `tr`, `sw`.

---

## Option 4: Alibaba Cloud Bailian (`backend/providers/aliyun/` & `qwenasr/`)

```dotenv
DEMO_MODE=false
DASHSCOPE_API_KEY=your-dashscope-key
DASHSCOPE_WORKSPACE_ID=your-workspace-id
DASHSCOPE_REGION=cn-beijing
ENABLE_BAILIAN_TRANSLATE=true
```

- Enables `qwen3.5-livetranslate-flash-realtime` for translation (`zh`, `en`, `de`, `es`, `it`, `sv`, `fr`, `nl`, `da` inputs; 18 targets, with `sw` as text-only).
- Also powers optional independent source ASR (`qwen3-asr-flash-realtime`) alongside Luna and cosine-similarity scoring (`text-embedding-v4`).

---

## Browser / iOS to Backend Protocol (`/ws/translate`)

1. `POST /api/community/login` exchanges the workspace password for a 12-hour HMAC-signed Bearer token.
2. `POST /api/consumer/ws/session` with `{"provider": "<id>"}` issues a 30-second one-time ticket and `sessionId`.
3. Connect to `/ws/translate` on the same origin and send the initial JSON frame:
   ```json
   {"type": "start", "sessionId": "...", "ticket": "...", "provider": "openai", "sourceLanguage": "en", "targetLanguages": ["zh"]}
   ```
4. Stream binary `16 kHz` mono PCM16 little-endian audio frames. Send `{"type": "stop"}` to flush the final segment and wait for `{"type": "state", "state": "finished"}`.
5. Each deployment allows up to 4 concurrent sessions, 30 minutes per session, up to 3 simultaneous target languages per session, and 64 MiB audio archive per direction.

For streaming internals, audio resampling details, and latency measurement methodology, see [Streaming Architecture & Latency Guide](engineering-streaming.md).
