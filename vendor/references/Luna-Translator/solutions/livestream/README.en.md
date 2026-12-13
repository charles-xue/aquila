# Livestream interpretation & OBS Browser Source overlay

[Solutions index](../README.en.md) · [中文](README.md)

## Crash-free OBS Browser Source overlay (out-of-process)

Unlike native C++ OBS translation plugins that run inside OBS and can crash your broadcast when an audio device or model runtime fails, Luna Translator runs speech-to-speech interpretation **out-of-process** in the self-hosted Go relay and pushes sanitized, read-only bilingual captions over a dedicated WebSocket (`/ws/overlay`) to a zero-dependency Browser Source (`/overlay`).

- **Built-in route**: `GET /overlay` (and `GET /api/overlay`) served directly by your Luna deployment.
- **Standalone reference file**: [`obs-overlay/index.html`](obs-overlay/index.html) (byte-for-byte identical to the embedded backend page).
- **Read-only & audio-free**: `/ws/overlay` requires a revocable `ov-...` overlay token, replays recent captions on reconnect, filters by `?lang=...`, and never exposes raw audio or provider credentials.

### Quick setup in OBS Studio (2 minutes)

1. **Start your Luna Translator deployment** (e.g., `http://localhost:8088` via `./start.sh` or `docker compose`).
2. **Sign in and create a read-only overlay token**:

   ```bash
   ACCESS_TOKEN=$(curl -sS -X POST http://localhost:8088/api/community/login \
     -H 'Content-Type: application/json' \
     -d '{"password":"YOUR_ADMIN_PASSWORD"}' | jq -r '.accessToken')

   curl -sS -X POST http://localhost:8088/api/overlay/token \
     -H "Authorization: Bearer ${ACCESS_TOKEN}"
   ```

   This returns `token`, `overlayPath` (`/overlay?token=ov-...`), and `wsPath` (`/ws/overlay?token=ov-...`).
   - Rotate token (disconnects old overlays): `POST /api/overlay/token` with `{"rotate":true}`
   - Revoke token immediately: `DELETE /api/overlay/token`

3. **Add a Browser Source in OBS Studio**:
   - **URL**: `http://localhost:8088/overlay?token=ov-YOUR_TOKEN&lang=en&fontSize=36&maxLines=2`
   - **Width**: `1920` · **Height**: `300` (lower-third banner)
   - Leave **Custom CSS** empty (transparency works automatically).
   - Want to preview layout and sizing before connecting an API key? Use `http://localhost:8088/overlay?demo=1` (or open [`obs-overlay/index.html`](obs-overlay/index.html) with `?demo=1`).

4. **Start interpreting** from the Luna Web, macOS, iOS, or Android client connected to the same deployment — live source and translated captions stream straight into OBS.

### URL query parameters

| Parameter | Default | Options / Range | Description |
| --- | --- | --- | --- |
| `token` | *(required unless `demo=1`)* | `ov-...` | Read-only overlay token from `POST /api/overlay/token`. |
| `lang` | *(all targets)* | `en`, `ja`, `ko`, `zh`, ... | Show only one target language (useful for multi-language OBS scenes). |
| `fontSize` | `34` | `16`–`96` | Translated caption font size in px (source text scales to `0.64x`). |
| `maxLines` | `2` | `1`–`6` | Maximum visible caption rows. |
| `showSource` | `1` | `1` / `0` | `1` shows bilingual source + translation; `0` shows translation only. |
| `bg` | `pill` | `pill`, `transparent`, `bar`, `chroma` | Translucent pill card, pure transparent outline text, full-width lower-third bar, or `#00b140` chroma key. |
| `align` | `bottom` | `bottom`, `top` | Anchor captions to bottom or top of the Browser Source frame. |
| `fadeSec` | `18` | `0`–`300` | Auto-fade captions after N seconds of silence (`0` disables fade). |
| `status` | `0` | `0` / `1` | `1` keeps a subtle connection status pill visible in the top-right corner. |
| `demo` | `0` | `0` / `1` | `1` runs a built-in bilingual streaming caption preview without a backend token. |

---

## Broadcasting translated audio alongside captions

- For **translated captions only**, OBS Browser Source needs no extra audio routing.
- For **independent translated audio tracks** (e.g., original presenter track + translated audio track on Twitch / YouTube Live / Bilibili), route Luna's translated audio output via a separate virtual audio device (such as BlackHole on macOS or VB-CABLE on Windows) into an independent OBS audio track and handle mixing/sync in OBS. See [Issue #61](https://github.com/VUILabsAI/Luna-Translator/issues/61) for upcoming native multi-track helpers.

Before going live, verify source-to-caption sync, pause/restart, interrupted inputs, and session rollover during long streams. [Single-stream v3 example](../classroom/README.en.md) · [Interpretation v3 audio and events](https://doc.vuilabs.cn/api-reference/realtime-interpretation/#发送音频与读取结果)
