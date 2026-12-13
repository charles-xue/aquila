# LunaAudioHelper ⇄ Electron main protocol

`LunaAudioHelper` is a native macOS process (SwiftPM, macOS 13+) that does all
audio I/O for the desktop app:

- **Capture**: microphone (AUHAL, chosen device UID), system audio
  (ScreenCaptureKit, `excludesCurrentProcessAudio = true`), or both.
- **Playback**: the translated TTS. It must be played **by the helper process
  itself**, so SCK's `excludesCurrentProcessAudio` removes it from the system
  capture (verified by `selftest-echo`, see below).
- **Captions island**: a SwiftUI overlay at the top of the screen (around the
  notch, or a top-centre pill on displays without one), driven by
  `island.update` / `island.config`; user actions come back as `island.action`.

In socket mode the helper is an **accessory app** (`NSApplication`,
`.accessory` activation policy: no Dock icon, no menu bar, never activates):
AppKit/SwiftUI run on the main thread's NSApplication run loop, and the
socket reader, capture and playback keep their own threads/queues as before.
The CLI self-tests below stay headless (no NSApplication), except
`island-demo`.

Electron main owns a Unix domain socket, spawns
`LunaAudioHelper --socket <path>`, and the helper connects as a client. A
single connection is used. When it closes, the helper stops everything and
exits with code 0. SIGTERM/SIGINT close the socket, which leads to the same exit.
stdout is unused in socket mode. stderr carries human-readable logs.

## Framing

```
frame   = length:u32 big-endian | type:u8 | payload[length]
length  = payload byte count (the type byte is NOT counted), max 8 MiB
```

| type | direction | payload |
|------|-----------|---------|
| `0x01` | both | UTF-8 JSON object (commands, replies, events) |
| `0x02` | helper → main | `origin:u8` + exactly **2560 bytes** PCM16LE mono 16 kHz (80 ms) |
| `0x03` | main → helper | PCM16LE mono TTS chunk at the current playback rate (any length; odd trailing byte is carried over) |

### Uplink (`0x02`)

- The format matches mobile `UPLINK_FRAME_BYTES` = 2560 (mobile/src/session/realtimeTransport.ts).
- `origin`: always the real source, in every mode: `1` = system, `2` =
  microphone. These are the backend's dual-source split byte
  (backend/server/server.go: `inputOrigins[payload[0]-1]`). There is no
  "single"/`0` origin, so a frame (including a tail flushed while stopping or
  switching sources) never depends on the consumer's idea of the active mode.
  - Single-source WebSocket: the consumer (Electron/page, per session mode)
    strips the origin byte and sends the 2560 bytes.
  - Dual-source WebSocket: forward the payload unchanged (`[1|2] + PCM`).
- Frames are only sent once every requested source has started (after the
  `start` reply's permission checks), so a failed `start` uplinks nothing.
- Each origin is re-chunked separately, so every frame is exactly 2560 bytes. On
  `stop`, the partial tail of each origin is zero-padded to one final full frame.

### Playback (`0x03`)

PCM16LE mono at the rate set by the last `play` / `setPlaybackFormat` command
(default **24000**, the mobile `audio` event default). Chunks are queued
back-to-back with no gaps. If the queue runs dry, playback resumes as soon as
the next chunk arrives. Base64 decoding of the backend `audio` event happens in
Electron. The helper only receives raw bytes.

Playback commands and `0x03` chunks are processed in arrival order on the
socket reader thread. A `play` header therefore always applies to the chunks
that follow it, and `clearPlayback` drops only what came before it.

## JSON control (`0x01`)

Every command may carry an `id` (number or string). When it does, the helper
answers with a reply: `{"id":…, "ok":true, "result":{…}}` or
`{"id":…, "ok":false, "error":"<message>", "code":"<code>"}`. Events have an
`event` field and no `id`.

### Commands (main → helper)

Canonical names are listed first. The aliases used by `desktop/app/src/protocol.ts` are also accepted.

| cmd (alias) | fields | effect / reply `result` |
|---|---|---|
| `start` (`startCapture`) | `source`: `mic`\|`system`\|`dual` (aliases `microphone`, `both`; default `mic`), `inputDevice?`: CoreAudio UID (absent/`"default"` = system default; an unknown UID falls back to the default with `inputDeviceFallback:true`), `excludePids?`: `number[]` apps to exclude from system capture, `echoCancellation?`: bool (default `false`; capability `echoCancellation`): capture the microphone through Apple Voice Processing I/O ("system AEC", see below) instead of the raw AUHAL path | Restarts capture if it is already running. Checks every permission **before** starting any source: Microphone (blocks on the TCC prompt if undetermined, emitting `permissionPending` first), then Screen Recording (preflight; if missing, shows the system prompt and fails with `screen_recording_permission`). Emits `started` and replies with the same object. The reply can therefore take as long as the user leaves the TCC prompt open. System audio (第7条): ScreenCaptureKit's start (shareable content + `startCapture`) is bounded at 30 s; past that the late start is abandoned (it takes its generation before stopping the previous stream, so it can never install a stream or deliver audio later, and a hung stop that returns late only clears its own stream, never a newer one) and the start fails with `system_capture_timeout`, so the control queue never stays stuck. |
| `stop` (`stopCapture`) | — | Flushes the padded tails, emits `stopped` if capture was running, and replies `{}`. A ScreenCaptureKit stop that hangs for 3 s is logged and abandoned (第7条); the stop still completes. |
| `listDevices` | — | Replies `{inputs, outputs, defaultInput, defaultOutput}`. Without `id`, it emits the `devices` event instead. Answered on the device queue, never behind a capture start / stop (第7条: a stuck capture no longer makes the devices unreadable). |
| `play` (`setPlaybackFormat`) | `sampleRate` (8000–192000, default 24000), `volume?` 0–1 | Sets the rate of the following `0x03` chunks. Audio already queued keeps playing: every chunk is resampled to one fixed 48 kHz player format, so a rate change never truncates the queue. Only `clearPlayback` drops it. |
| `clearPlayback` | — | Drops all queued or playing TTS immediately (barge-in, segment replaced). |
| `setOutput` (`setOutputDevice`) | `device` (alias `deviceId`): UID or `null`/absent for the system default | Binds the player to that output device. Fails with `device_not_found` if the UID is unknown. |
| `setVolume` | `volume` 0–1 | Sets the player volume. |
| `ping` | — | Replies `{pong:true, queuedMs, outputLost, echoCancellation}` (`echoCancellation`: the running capture's microphone is echo-cancelled), where `queuedMs` is the TTS scheduled but not yet played and `outputLost` is the UID playback is paused for (`null` when healthy, see Output routing). |
| `island.update` | `snapshot`: DesktopCaptionSnapshot (below) | Replaces the captions/status of the island and the bottom subtitles. Replies `{}`. Bursts are coalesced: only the newest snapshot is rendered. |
| `island.config` | `visible` (required bool), `clickThrough?` bool, `fontScale?` number (clamped to 0.75–2.0), `display?` `source`\|`translation`\|`bilingual`, `locale?` `zh-Hans`\|`zh-Hant`\|`en`\|`ja`\|`ko`, `surface?` `island`\|`subtitles`\|`both`, `subtitles?` object (see Bottom subtitles), `previewHold?` bool (capability `captionPreviewHold`, see Preview hold), `pinned?` bool (capability `islandPin`, see Island pin), `width?` `narrow`\|`standard`\|`wide` (capability `islandWidth`, island width), `captionsOff?` bool (capability `captionsOff`, see Captions off), `mainWindowAway?` bool (capability `captionTapReturn`, see Return to the meeting), `autoHide?` bool (capability `islandAutoHide`, see Island auto-hide), `placement?` `top`\|`topLeft`\|`topRight` (capability `islandPlacement`, see Island placement), `screen?` `"main"`\|CGDisplay UUID (capability `islandScreen`, see Island display), `meetingMini?` object (capability `meetingMini`, see Meeting mini window), `appMenu?` bool (capability `islandAppMenu`: ⚙ on the opened island, see `showAppMenu`) | Shows/hides the chosen caption surface(s) and changes their settings; absent optional fields keep their value. `previewHold` / `pinned` / `mainWindowAway` must be JSON booleans and `width` a known preset; anything else is ignored (never an error). `locale` is the language of both surfaces' fixed labels (see Labels); an unknown `locale` is ignored. `clickThrough` / `fontScale` are island-only, `display` is shared. An unknown `surface` or a malformed `subtitles` is ignored (never an error); an unknown `display` is still `bad_command`. Replies `{visible}`. |
| `island.exitFullscreen` | `displayId`: CGDirectDisplayID, `sessionId`: current caption session | Capability `subtitleScreenFullscreen`. Exits the selected live presentation on that display. Replies `{}`. |
| `qr.scanScreens` | `excludePids?`: `number[]` apps whose windows are left out (Electron passes its own pid, so Luna's window never hides a code behind it; the helper always leaves itself out) | Capability `qrScreen` (macOS 14+ only; macOS 13 fails with `unsupported`). Takes one still image of every display with `SCScreenshotManager` and decodes QR codes with Vision on this Mac. Replies `{payloads: string[]}` (reading order, de-duplicated, control characters removed, at most 8, each ≤ 2048 chars). The images stay in the helper's memory and are discarded when the reply is sent. Without the Screen & System Audio Recording grant it shows the system prompt (first time only) and fails with `screen_recording_permission`; other failures are `qr_scan_failed`. Runs off the control queue, so it never delays a capture start or stop. |
| `terms.analyze` | `rows`: up to 32 `{text, language?, nameSpellings?}` (`text` ≤ 2000 chars; `language` a dictionary code or `"auto"`; `nameSpellings` the Chinese names of a sentence that is only a list of names, each ≤ 4 chars) | Capability `sessionTerms` (会后确认, batch 2). Tags personal, place and organization names in each finished source sentence with NLTagger on this Mac (port of the App's SessionTermRecognition.m; for `"auto"` the App's NLLanguageRecognizer thresholds). Replies `{results: [{language, terms: string[], entities: [{text, kind: "person" \| "place" \| "organization"}], romanizations: {name: "lin zhi ning"}}]}`, one per row in order (`language` `""` when an `"auto"` row is not recognized confidently; romanizations for Chinese personal names the tagger found or `nameSpellings` gave). Nothing is stored or sent anywhere; the page builds the dictionary candidates. Runs off the control queue. |

Device objects: `{uid, name, transport, isDefault, channels}`; outputs add
`listening`: `headphones`\|`speakers`\|`unknown` (same classification as Output
routing: data source / jack first, then transport and name), which tells the
built-in speakers from the headphone jack (both `transport:"built_in"`). `transport` is
one of `built_in`, `bluetooth`, `bluetooth_le`, `usb`, `hdmi`, `displayport`,
`airplay`, `virtual`, `aggregate`, `unknown`.

### Events (helper → main)

| event | fields |
|---|---|
| `ready` | `version` (`0.2.0`), `pid`, `uplink:{sampleRate:16000, frameBytes:2560}`, `playbackSampleRate`, `capabilities: ["island","subtitles","subtitleStyle","echoCancellation","qrScreen","captionPreviewHold","subtitleOpacity","islandPin","islandWidth","subtitleMoveHint","captionsOff","subtitleHoverUnlock","subtitleAutoSize","bilingualHold","captionTapReturn","islandAutoHide","meetingMini","islandPlacement","islandScreen","captionLanguages","sessionTerms","subtitleScreens","islandAppMenu"]` (`qrScreen` only on macOS 14+; `captionPreviewHold` … `subtitleMoveHint` from desktop 1.0.10(11), `captionsOff` and `subtitleHoverUnlock` from the 2026-11-17 fixes, `subtitleAutoSize` from the 2026-11-17 screen-size adaptation, `bilingualHold` and `captionTapReturn` from the 2026-11-18 decisions (N5, N10); each listed only once its behaviour ships; names in `LunaAudioCore.HelperCapability`). A helper without `"echoCancellation"` ignores `start.echoCancellation`. Sent once, right after connecting. A helper whose `ready` lacks `"subtitles"` cannot show the bottom subtitles; one without `"subtitleStyle"` ignores the subtitle style fields (alignment, maxLines, width, backdropOpacity); one without `"qrScreen"` does not know `qr.scanScreens`; one without `"captionPreviewHold"` ignores `previewHold` (Electron falls back to the one-shot `subtitles.preview`); one without `"subtitleOpacity"` ignores `subtitles.opacity`; one without `"islandPin"` ignores `pinned` and still opens on hover; one without `"islandWidth"` ignores `width`; one without `"subtitleMoveHint"` ignores `subtitles.moveHint` (no hint, no `subtitlesMoveHintSeen`); one without `"captionsOff"` ignores `captionsOff` (Electron hides it with `visible:false`) and switches ✕ on 底部 to the island; one without `"subtitleHoverUnlock"` offers no 解锁 on locked subtitles (only `subtitlesLockChanged:true`); one without `"subtitleAutoSize"` uses the fixed 30 pt base and 60 % column on every screen (Electron may label 字号 100 % as 「自动（随屏幕）」 only with it). One without `"bilingualHold"` ignores `subtitles.bilingualHold` and keeps the fixed 2.5 s hold. One without `"captionTapReturn"` ignores `mainWindowAway` (a tap on the closed island always opens it) and never sends `subtitlesClicked`. One without `"islandAutoHide"` (第19条, 2026-11-18) ignores `autoHide`, never sends `islandAutoHideChanged` and keeps the old 窄 (closed island only); Electron then keeps the session-long hard hide (`hide` → `visible:false`). One without `"islandPlacement"` (第22条, 2026-11-18) ignores `placement` and keeps the island at top centre; Electron then offers no position choice. One without `"islandScreen"` (第22条 M17, 2026-11-19) ignores `screen`, keeps the island on the menu-bar display and sends no `displays` event; Electron then offers no 显示在. One without `"captionLanguages"` (多语言字幕, 2026-11-20) ignores `rows[].translations` and shows the primary translation alone; Electron then strips the field and the page offers no 同时显示语言. One without `"sessionTerms"` (会后确认, batch 2) does not know `terms.analyze`; Electron then answers the page's analyzeSessionTerms with `unsupported` and the finished page shows no 本场热词 card. One without `"subtitleScreens"` (Mac 多屏字幕, 2026-11-23) ignores `subtitles.screens` and shows one copy of the bottom subtitles; Electron then offers only the single 显示在. One without `"islandAppMenu"` (第29条, 2026-11-24) ignores `appMenu` and shows no ⚙ on the island. Electron sends each of these fields only to a helper that lists its capability. There is no `islandCollapse` / mini capability yet (deferred). |
| `displays` | `displays: [{id, uuid, name, main}]` (capability `islandScreen`): every connected display, menu-bar display first: `id` = CGDirectDisplayID (Electron `Display.id`), `uuid` = CGDisplay UUID (upper-case; stable across reconnects), `name` = `NSScreen.localizedName`, `main` = it has the menu bar. Sent once right after `ready` and again on every screen-parameter change that alters the list (a resolution change alone sends nothing). Not forwarded to the page; built by `LunaAudioCore.ScreenSelection.displaysEvent`. |
| `started` | `source`, `sampleRate`, `frameBytes`. Mic and dual mode add `inputDevice`, `inputDeviceName`, `inputDeviceFallback` and `echoCancellation` (bool: the microphone really runs through VPIO). When AEC was asked for but could not start, the raw microphone runs instead and `echoCancellationError` (`aec_failed`) says so; with AEC on, `aecOutputDevice` is the output VPIO is bound to. System and dual mode add `excludedPids` and `unlistedPids` (see the limitation below). |
| `stopped` | — |
| `permissionPending` | `source` (`microphone`). The pending `start` is waiting for the user to answer the TCC prompt. |
| `level` | `origin` (`microphone`\|`system`), `rms` (0–1), `dbfs`. Sent every 2 uplink frames (160 ms) per origin. |
| `devices` | Same shape as the `listDevices` result. |
| `devicesChanged` | Sent whenever the input/output device list or a default device changes (CoreAudio listeners, debounced ~250 ms, duplicates suppressed). Also carries the new list (`inputs`, `outputs`, `defaultInput`, `defaultOutput`), so no `listDevices` round-trip is needed. |
| `outputDeviceLost` | `device`: UID. The output the TTS was playing on disappeared; playback is **paused** (see Output routing). |
| `island.action` | `action`: `pause`\|`resume`\|`stop`\|`toggleTts`\|`openMain`\|`setDisplay`; `display` (only with `setDisplay`). A user click on the island (or 原文/译文/双语, and since 第9条 暂停/继续, 结束 and 离开会议, on the bottom subtitles' hover bar). The helper changes nothing itself except showing the chosen display immediately (on both surfaces); the page applies the action and sends the next snapshot. The bottom subtitles add the `subtitles…` actions listed under Bottom subtitles; the island adds the shell-local actions listed under Island actions handled by Electron. |
| `subtitleFullscreenExited` | `screen`: display UUID, `sessionId`: current caption session. Electron remembers the dismissal for this session and restores it after helper restart. |
| `systemQuit` | — (#2). macOS asked the helper to terminate (logout, 「退出并重新打开」 after a privacy change, `tell application … to quit`). Sent once from `applicationShouldTerminate`, which then answers `.terminateNow` at once (no capture teardown on the main thread). Optional `reason` (`logout` / `restart` / `shutdown`, from the Apple Event's `kAEQuitReason`; absent for a plain quit such as 「退出并重新打开」). Electron quits the whole app on it (relaunching only when the screen grant flipped while running and no `reason` is set) and never restarts the helper afterwards. Electron must **not** treat a plain exit code 0 as a system quit (the helper also exits 0 when the socket closes). Built by `LunaAudioCore.HelperEventMessage.systemQuit`. |
| `watchdogAbort` | `stalledSeconds` (#4). The main-thread watchdog is about to `abort()` (see § Main-thread watchdog). Electron marks the coming exit as a watchdog restart; it is not forwarded to the page. Built by `LunaAudioCore.HelperEventMessage.watchdogAbort`. |
| `captureRecovering` | `source:"system"`, `code`, `message`, `delayMs`. SCK stopped on its own; it is restarted after `delayMs`. Uplink of the microphone (dual) continues. |
| `captureRecovered` | `source:"system"`. The restart succeeded; system frames flow again. |
| `error` | `code`, `message`, `context?`, `captureLost?`. `captureLost:true` means capture stopped for good (a `stopped` event follows). |

Error codes: `aec_failed` / `aec_unavailable` (only inside `started.echoCancellationError` or from the CLI), `screen_recording_permission`, `microphone_permission`,
`no_input_device`, `no_display`, `device_not_found`, `system_capture_failed`, `system_capture_timeout` (第7条: ScreenCaptureKit did not start within 30 s),
`coreaudio`, `bad_json`, `bad_command`, `unknown_command`, `bad_frame`,
`internal`.

### System AEC (`echoCancellation`)

`VoiceProcessingCapture` opens a `kAudioUnitSubType_VoiceProcessingIO` unit:
the requested microphone (or the default) on input element 1, the current
default output on output element 0 (VPIO always opens both). Both client
formats are mono Float32 48 kHz (VPIO fails to initialize, -10875, unless the
two rates match); the mic side is converted to the 16 kHz uplink like the raw
path. AGC is turned off (`kAUVoiceIOProperty_VoiceProcessingEnableAGC = 0`) so
levels stay close to the raw path, and on macOS 14+ other-audio ducking is set
to `{advanced: false, level: min}`. VPIO still ducks other apps a little (about
4 dB measured) while it runs; this process's own TTS is not ducked.

The translated speech keeps playing through `TTSPlayer` (headphones-first
routing unchanged). Measured on macOS 26.3 (Mac Studio speakers, USB mic,
`LunaAudioHelper selftest-aec --volume 1 --trials 3`), VPIO cancels audio that
another process or another AVAudioEngine plays on the default output about as
well as audio rendered through its own output bus (the `reference` route,
`PlaybackRing`). Run the self-test again on older macOS before relying on it
there: if only the `reference` route is cancelled, TTS has to be routed into
`PlaybackRing` while AEC is on.

The mic and the AEC output device follow the system default output; when TTS
plays on an explicitly chosen non-default output, VPIO's reference may not
contain it. The Web asks for AEC (through Electron) only when the microphone and
the speaker are both built in (no headphones / external device), where the two
coincide.

### System-audio recovery

When SCK stops on its own (`SCStreamDelegate didStopWithError`), the helper
restarts it with the same `excludePids`: delays 0.5 s, 1 s, 2 s, 4 s, at most
4 restarts per 60 s (`RestartPolicy`). Each attempt is announced with
`captureRecovering`, a success with `captureRecovered`. When the restarts are
used up, or the failure is a revoked Screen Recording grant, the helper emits
`error` (`context:"system"`, `captureLost:true`), stops the whole capture (in
dual mode the microphone too) and emits `stopped`.

### Output routing (headphones first)

- `setOutput` with a UID: TTS plays on that device only.
- `setOutput` with `null` / never called: TTS follows the **current** system
  default output. The device is looked up whenever playback (re)starts; it is
  no longer pinned to the default seen at startup. A later default change is
  followed only when it cannot be macOS falling back from headphones to the
  room: from a speaker-type device to anything, or from anything to
  headphones. A default that moves off headphones (or an unclassified device)
  to speakers / a display is treated as a loss, even while the headphones are
  still listed, because CoreAudio does not order "default changed" against
  "device removed". Kinds come from the output data source (`hdpn` / `ispk`
  / `espk`), the jack state, the transport (HDMI / DisplayPort / AirPlay =
  speakers; Bluetooth / USB = headphones) and the device name.
  Consequence: a user who deliberately switches the macOS output from
  headphones to the speakers mid-session also gets `outputDeviceLost`; the
  page confirms and calls `setOutput`.
- The device TTS is bound to (the selected one, or the default at playback
  start) is **lost** when it disappears, reports `DeviceIsAlive = 0`, or was
  headphones and now reports speakers: on Intel Macs (the helper is
  universal) and some USB interfaces the headphone jack and the speakers are
  one CoreAudio device with one UID, so pulling the plug only changes its
  data source / jack state, which the helper watches on the bound device.
  On loss the helper drops the queued audio, emits
  `outputDeviceLost {device}`, and **pauses**: every following `0x03` chunk
  is discarded. It never re-routes to the built-in speakers (or whatever
  macOS falls back to) by itself. A new `setOutput` (any value, including
  `null` = the current default after the user confirmed it) resumes playback.
  `ping.outputLost` shows the paused state.

A failed `start` leaves nothing running. In `dual` mode, a missing Screen
Recording grant does not fall back to mic-only. Electron decides what to do.

## Captions island

`island.update.snapshot` is the core bridge's `DesktopCaptionSnapshot`
(packages/core/src/desktopBridge.ts):

```
{ sessionId: string,
  status: 'idle'|'connecting'|'recording'|'paused'|'processing'|'finished'|'error',
  elapsedMs: number, display: 'source'|'translation'|'bilingual', ttsEnabled: boolean,
  rows: [ { id, source, translation, sourceDone, translationDone,
            origin?: 'system'|'microphone', synthetic?: boolean,
            speaker?: string,
            translations?: [ { language, label, text, done } ] } ],  // newest last, at most 6
  kind?: 'solo'|'conversation'|'meeting',
  microphone?: 'on'|'off'|'locked'|'requested' }   // meeting only
```

Several languages (多语言字幕, capability `captionLanguages`; 快速同传 with 同时显示语言): the newest
two rows may carry `translations`, every translation language shown together, primary first (its `text` is
the row's `translation`), then up to 2 extra languages in the order the user picked them (at most 3 entries;
`language` a language code, `label` the page's short tag in the UI language, ≤ 16 characters, `text` the
newest ≤ 2000 characters, `done` bool). Decoding is lenient: a malformed entry is skipped, an empty `text`
with `done:false` is 翻译中…, and a row whose `translations` has fewer than two entries is a plain row.
`display: 'source'` shows no translation at all. The island strip (closed) shows one line per language,
each with its label: 原文 (bilingual) → primary → extras, at most 4 lines; the closed island's height (and
the bottom subtitles' top clearance, `IslandViewModel.closedMaxHeight`) grows by one line per extra
language seen in the snapshot. The opened cards stack the same lines. The bottom subtitles keep the
primary at the user's 字号 and 行数 and add each extra language below it at 0.73 × the primary size, one
line each, showing its newest characters (`SubtitleLines.extras`); a pending extra keeps its line of
height. When the window would take more than half of the screen height, extras are hidden from the last
picked one first (a small 「+N」 shows how many) before the primary loses lines
(`SubtitleLayout.effectiveLayout`). The bilingual hold (`BilingualHold`) still looks only at the primary
translation. The fade signature includes the extras.

Meeting (`kind: 'meeting'`, newer pages): `status` `recording` / `paused` means
my microphone is open / closed while the meeting goes on, so the timer keeps
ticking and the bottom subtitles keep showing captions (no 已暂停 pill).
`microphone` (absent: derived from the status) drives a capsule in the island
header (已开麦 / 已闭麦 / 全体禁言中 / 已举手, the iOS PiP wording, 会议中 as the
opened status) and the microphone button: 关麦 sends `pause`, 开麦 and 举手 send
`resume` (the page turns it into a 举手 request while everyone is muted), and
it is disabled while the hand is up. The opened island shows 离开会议 (sends
`stop`, single tap: the page answers with its leave confirmation; Electron
brings the window forward) and 返回会议 (`openMain`) instead of 暂停 / 结束.
The bottom-subtitle hover bar gets the microphone button after 对齐 and is
`meetingBarExtraWidth` (40 pt) wider in a meeting. Unknown `kind` /
`microphone` values are ignored; `microphone` is dropped for other kinds.

`speaker` (meeting speaker name) is trimmed and capped at 64 characters; an
empty string is treated as absent. Only the bottom subtitles show it, as
「名字：」 before the line; the island ignores it.

Decoding is lenient so that a newer page never breaks an older helper:
unknown `status` → `idle`, unknown `display` → `bilingual`, rows that are not
objects or have no `id` (string or number) are skipped, and only the newest 6
rows are kept. A snapshot that is not an object is `bad_command`.

Display: `snapshot.display` is authoritative. `island.config.display` and a
click on 原文/译文/双语 (island or bottom subtitles) apply immediately to both
surfaces; for 1.5 s after a click, a snapshot that still carries another value,
or a config that still carries the pre-click value, does not flip it back. A
config's own display change only shields itself from stale snapshots (it never
marks the previous value stale, so switching away and straight back applies).

UI (SwiftUI, derived from SaySo's notch island; SaySo black palette with the
Luna green #7fbf80 for primary actions):

- **Closed** (top centre; see Island placement for 左上 / 右上): a pill around the notch (or a top-centre pill on a display without
  one; the island sits on the menu-bar screen — `NSScreen.screens.first`, or a chosen display, see Island display — so
  with an external main display it is a pill there and the notch stays unused) with the status dot (red
  #F55A5A pulsing while recording, orange when paused) + elapsed time (ticks
  locally while `recording`), the display mode and a TTS indicator; below it a
  caption strip: the newest source (`source`), the newest translation
  (`translation`), or source + translation of the newest row (`bilingual`).
  Long lines keep their newest characters visible.
- **Opened** (click, or hover for 0.6 s; closes on an outside click, or when
  the pointer leaves after a hover-open): buttons 暂停/继续, 结束 (second tap
  within 3 s confirms), 原文/译文/双语, 译音 (toggleTts), 打开主窗口
  (openMain); caption cards (#181818) with an origin badge 电脑声音/麦克风 and a
  star that highlights the card in yellow (重点关注; local to the island, not
  sent anywhere). A helper with `islandPin` opens on a **single click only**
  (no hover-open, D8) and adds the pin button (see Island pin).
- **No 「AI 合成声音」 tag** (D13, legal approved 2026-11-17, desktop 1.0.10(11)):
  neither the island cards nor the bottom subtitles show it any more. Rows still
  carry `synthetic` (decoded and kept for compatibility); it is not drawn.
  The Web's history / download / share labels are unaffected.
- The panel is an `NSPanel` at `.mainMenu + 3` with `canJoinAllSpaces`,
  `fullScreenAuxiliary`, `stationary`, `ignoresCycle`, so it floats over
  full-screen apps on every Space. Outside the visible island the window
  ignores the mouse; with `clickThrough:true` the island ignores it too
  (display-only overlay, never opens). `fontScale` scales caption text and the
  island size; `width` (capability `islandWidth`, D7) scales the closed caption
  strip and the opened panel by `IslandWidth.factor` (narrow 0.8 / standard 1.0 /
  wide 1.3 of today's widths; the closed island never gets narrower than the
  notch plus its status items). Screen size (capability `subtitleAutoSize`):
  the notch-less pill is 340 pt below 2240 pt wide, else 18 % of the width
  (at most 460 pt); the opened card list is 36 % of the screen height
  (330…520 pt, × min(fontScale, 1.5), the island at most 75 % of the height),
  and the transparent full-width panel is 820 pt or taller when the opened island
  needs it. Strip and control text keep their sizes (menu-bar chrome). Effective click-through =
  `clickThrough || previewHold` (re-evaluated on every apply, not only once).

### Island pin (D8, capability `islandPin`)

The opened island gets a pin button. Pinning opens the island at once and keeps
it opened and on top (outside clicks and pointer exits no longer close it)
until un-pinned; un-pinning closes it at once. The helper applies the change
locally first and sends `island.action` `pin` / `unpin`; Electron persists the
state and echoes it as `island.config.pinned` (echo rule below). A config with
`pinned:true` opens and pins; `pinned:false` un-pins and closes the island if it
was pinned (an unpinned opened island is left alone).

The island menu (right-click or ⌃-click on the island, or the opened panel's ⋯
button; not while the island is click-through): 隐藏顶部悬浮窗 (`hide`), 改用底部字幕
(`useSubtitles`; left out when the surface is already `subtitles`), 固定展开
(`pin` / `unpin`, checked while pinned) and 悬浮窗宽度 › 窄 / 标准 / 宽
(`islandWidthChanged`). `narrow` never makes the closed island narrower than the
notch plus the timer and status items, and leaves the opened panel at the
standard width (its control row needs it). With capability `islandAutoHide`
(第19条): once Electron has sent `autoHide` in any config, the first item is the
checkbox 自动隐藏（悬停显示） (`islandAutoHideChanged`) instead of 隐藏顶部悬浮窗; and
`narrow` is max(0.8 × standard, what fits) for both states: the closed island
gets a compact header (an icon instead of 原文/译文/双语, an icon-only microphone
capsule, a slightly smaller timer, 14 pt padding), meetings included, and the
opened control row shows icons only (确认结束 and 原文/译文/双语 keep their words),
at least `IslandMetrics.openedMinWidth(locale)`.

### Island auto-hide (第19条, capability `islandAutoHide`)

`autoHide:true` (strict JSON boolean; nil keeps the current value, initially
false) keeps a *shown* island invisible and click-through: the panel stays
ordered in at alpha 0 with `ignoresMouseEvents`, and the mouse monitors keep
running (`visible:false` is still the hard hide: ordered out, no monitors; the
#4 watchdog, the surface, 关闭 and older shells use it). Resting the pointer
for 250 ms on the hot zone (the notch on notched Macs, the centre pill at
menu-bar height otherwise; the status items beside the notch never count)
fades the closed island in over 0.15 s; hovering never opens it (D8: a click
does). It hides again 600 ms after the pointer leaves the island unless the
island is opened, pressed or one of its menus is up (an outside click closes an
opened island first, then it hides). A pinned island, `clickThrough` and a
held preview override it (the island shows); with `mainWindowAway` the revealed
island's tap still returns to the meeting. Pinning turns auto-hide off and
turning auto-hide on un-pins (and closes) the island, here and in Electron;
both values follow the echo rule. While auto-hide applies the top-docked bottom
subtitles get no island reserve (the revealed island overlays them).

### Island placement (第22条, capability `islandPlacement`)

`placement` `top` (default, today's island hanging from the notch / the
top-centre pill) \| `topLeft` \| `topRight` (lenient: an unknown value is
ignored, the current one is kept). A corner island is a rounded card (no notch
ears, a hairline border and a light shadow even when closed) 12 pt in from the
screen side and 6 pt below the menu bar of the island's screen (the menu-bar
screen, as before); it never wraps the notch: header 30 pt high, no notch gap,
the notch-less closed width (340 pt, or 18 % on ≥ 2240 pt wide screens, at most
460) × the width preset, and the same opened size (clamped to the screen width
minus 40). One rect (`IslandGeometry.islandRect`) drives the hit test, the
view's position and the transparent panel, whose height adds the corner offset
(menu bar + 6 pt) so a tall opened corner island is never clipped. The opening
animation is anchored at the card's top corner. Auto-hide's hot zone follows:
at a corner it is the closed card's 30 pt header row (below the menu bar, so the
Apple menu and status items never reveal it). The top-docked bottom subtitles'
reserve below the menu bar is `6 + h + 4` at a corner (h = the closed island's
bilingual height, or the opened height while pinned open), kept even when the
two do not overlap horizontally. Taps, pin, `mainWindowAway` (N10) and the
第17条 disarm work the same at every placement.

Once Electron has sent `placement` in any config, the island menu adds
悬浮窗位置 › 顶部居中 / 左上 / 右上 (radio); a pick applies at once and sends
`islandPlacementChanged` (echo rule as for `width`). Demo:
`island-demo --island-placement topLeft|topRight`.

### Island display (第22条 M17, capability `islandScreen`)

`screen` `"main"` (default, 跟随主屏) \| a display's CGDisplay UUID (any case;
lenient: anything else is ignored and the current target kept). 跟随主屏 is the
menu-bar display (`NSScreen.screens.first`, as before); when the main display
changes (System Settings › 显示器, a display plugged / unplugged) the island moves
with it. A chosen display is used while it is connected; while it is not, the
island falls back to the menu-bar display and returns to the chosen one as soon
as it reconnects (the existing screen-parameter observer relays out; the UUID
identifies it even with a new CGDirectDisplayID). The rule is the pure
`LunaAudioCore.ScreenSelection.resolve` (unit-tested over fake screen lists). The
top-docked subtitles' reserve follows the island's display. Electron owns the
value (no island-menu item, so no echo guard; `reapplyVisibility` never replays
it). The bottom subtitles and the meeting mini window take no new field:
Electron sends the chosen display's CGDirectDisplayID as
`subtitles.preferredDisplayId` while it is connected (else the main window's
display, as before), so their default display is the chosen one too. Picking a
different display also clears the subtitles' `placement.lastDisplayId` (their
saved per-display positions are kept), so they move to it; a later drag to
another display wins again.

### Island actions handled by Electron

These `island.action`s are handled by Electron itself and are **never** forwarded
to the page (they are not in Electron's page action list; an older Electron
drops them, so a newer helper is safe against it). The helper applies each one
locally first; Electron persists it and sends the next full config.

| action | fields | when |
|---|---|---|
| `hide` | — | Island context menu 隐藏顶部悬浮窗 (#6). The helper hides the island at once; the bottom subtitles are unaffected (D7). Electron keeps it hidden for the current session (a page `visible:true` does not bring it back) until the tray / ⌃⌥⌘L shows it again or a new session starts. |
| `useSubtitles` | — | Island context menu 改用底部字幕 (#6). The helper switches its surface to `subtitles` itself (the mirror of ✕ on the subtitle bar); Electron saves the surface. |
| `pin` / `unpin` | — | Pin button (capability `islandPin`). |
| `islandWidthChanged` | `width` `narrow`\|`standard`\|`wide` | Width chosen on the island itself (capability `islandWidth`), when the helper offers it. |
| `islandPlacementChanged` | `placement` `top`\|`topLeft`\|`topRight` | The island menu's 悬浮窗位置 (capability `islandPlacement`, offered only after a config carried `placement`). Electron saves it and echoes `placement`. |
| `islandAutoHideChanged` | `autoHide` bool | The island menu's 自动隐藏（悬停显示） (capability `islandAutoHide`, offered only after a config carried `autoHide`). Electron saves it (on also un-pins) and echoes `autoHide` / `pinned`. |
| `subtitlesClicked` | — | A plain click on the bottom subtitles' text (capability `captionTapReturn`, see Return to the meeting). Nothing changes in the helper; Electron decides. |
| `showAppMenu` | `x`, `y` (screen points, top-left origin of the primary display; any display) | ⚙ on the opened island (capability `islandAppMenu`, shown only after a config carried `appMenu: true`). Electron pops its app menu (the tray menu) at that point. |
| `meetingMiniMoved` | `displayId`, `x`, `y` (0…1) | End of a real drag of the meeting mini window (capability `meetingMini`, see Meeting mini window). Electron saves it per display (`preferences.json` `meetingMini`) and sends it back in `island.config.meetingMini`. |

### Return to the meeting (N10)

主窗口收进程序坞，只留悬浮字幕；点悬浮字幕或程序坞图标回到会议. Capability `captionTapReturn`:

- Bottom subtitles: the text stays click-through (the click also reaches the
  window below). The helper's mouse monitors watch a left press that lands on
  the caption text (not on the hover bar, not while locked, not during the
  panel's own ⠿ drag); released within 4 pt of where it started and within
  0.5 s, it sends `island.action` `subtitlesClicked`. Anything longer or
  farther is a drag / selection and sends nothing; dragging the subtitles is
  unchanged. Electron restores and shows the main window on the meeting (the
  same path as 返回会议 / `openMain`) **only** while that window is minimized
  or hidden during a live session; otherwise it ignores the click (no focus
  stealing in normal use).
- Island: `island.config.mainWindowAway:true` = the main window is minimized
  or hidden during a live session. A tap on the closed island then sends
  `openMain` (one tap back to the meeting) instead of opening the island;
  with `false` (the default) the tap opens it as before (D8). Electron sends
  it with every full config and again whenever it changes (minimize, restore,
  hide, show, session start / end). Open, pinned or click-through islands are
  unaffected.

Not defined yet (D9, next package): `collapse` / `expand` and the mini (notch)
presentation.

### Meeting mini window (第21条, capability `meetingMini`)

最小化会议 → 会议小窗 (like the iOS mini window / Tencent Meeting). While a live
meeting's main window is away — minimized by 最小化会议, the yellow button or ⌘M,
or hidden — the helper shows a 240×88 card in its own small non-activating
panel (`.floating`, every Space including full-screen ones, never key):

- Contents: the meeting code, a live dot and the elapsed time (ticking
  locally like the island's), and my microphone: 正在说话 / 已开麦 / 已闭麦,
  全体禁言中 (button = 举手) or 已举手 (button disabled). No captions: the island
  and the bottom subtitles keep the user's setting (also 关闭).
- Actions (all through `island.action`, the page decides): the microphone
  button sends `pause` (close) or `resume` (open; under 全体禁言 the page turns it
  into 举手 and never bypasses the lock); a click anywhere else on the card
  sends `openMain` (返回会议); the small 离开 sends `stop` (Electron shows the
  window, the page opens its leave confirmation — never a silent leave). A
  drag (≥ 4 pt) moves the card, kept inside the display's visible frame, and
  ends with `meetingMiniMoved`.
- Visibility: `island.config.meetingMini.enabled && mainWindowAway &&` a live
  meeting snapshot (`kind:"meeting"`, `recording` / `paused`). Restoring the
  window (`mainWindowAway:false`) or the meeting ending hides it. Each show
  places it at the saved spot of the last display it was dragged to (if still
  connected), else on the main window's display (`subtitles.preferredDisplayId`),
  default top-right 16 pt below the menu bar (clear of the notch island and the
  bottom subtitles).
- `island.config.meetingMini`: `{ enabled: bool (strict), lastDisplayId, positions:
  [{displayId, x, y}] }` (positions = the card's origin normalized within the
  room the visible frame leaves, origin bottom-left; same lenient rules and
  16-entry cap as `subtitles.placement`). A malformed value is ignored.
- `island.update.snapshot` (meeting only, optional): `meetingCode` (the code
  as the page shows it, ≤ 32 characters) and `speaking` (strict `true` while
  my open microphone hears me; held 1 s by the helper).
- A helper without `"meetingMini"` gets none of these (Electron sends the
  field only then) and keeps the plain Dock minimize; Electron's
  `minimizeWindow` also leaves full screen first (minimize, then full screen
  again on restore) regardless of the helper.

### Preview hold (#9, capability `captionPreviewHold`)

`island.config.previewHold:true` = the settings page is on screen. Electron
computes it as "the page's lease is valid (renewed every 2 s, TTL 6 s) and no
session is live" and only sends changes. While it is true:

- surface shows the island (`island` / `both`): the island is shown even with
  `visible:false`, closed, click-through (never opens on click or hover), and
  shows a sample line (「顶部字幕会显示在这里」) whenever there is no real caption
  row. The sample is a separate preview field; it is never written into the
  snapshot, so an idle snapshot does not wipe it.
- surface shows the subtitles (`subtitles` / `both`): the bottom sample
  (Preview, D16) stays up for as long as the hold lasts (no 5 s expiry), styled
  live as the settings change; real captions win over it. For helpers with
  `captionLineScales`, the optional `subtitlePreviewExtraCount` (integer 0–2)
  gives the number of extra sample translations selected in Settings.
- `previewHold:false` (or absent after a true) fades both samples out. A helper
  restart loses the hold; Electron re-sends it with the restored config.

A helper without the capability ignores the field; Electron then keeps sending
the one-shot `subtitles.preview:true` on style changes as before.

### Captions off (第10条, capability `captionsOff`)

`island.config.captionsOff:true` = no floating captions anywhere: neither the
island nor the bottom subtitles show, held previews included. `surface` stays
the position the user picked (so turning captions back on restores it).
Strict JSON boolean. An absent `captionsOff` means `false` when the config
carries `surface` (Electron always sends it; an older shell never turns
captions off), and keeps the current value otherwise. The field follows the
echo rule.

✕ on the bottom subtitles' hover bar: with surface `subtitles` the helper
turns captions off itself (nothing shows; the island never comes back); with
`both` it switches to `island`. It sends `subtitlesClose` either way and
Electron decides and saves the outcome (`captionsOff:true`, or surface
`island`). Any surface the page or the tray picks without `captionsOff`
clears it on Electron's side.

### Labels (`locale`)

Every fixed label of the island and the bottom subtitles (status 已暂停 / 会议中 …,
原文/译文/双语, the buttons and their tooltips / accessibility labels, 电脑声音 /
麦克风 badges, 翻译中… / 正在聆听…, the bottom subtitles' preview
line 底部字幕会显示在这里 and the island's 顶部字幕会显示在这里 (preview hold), the 已锁定… toast, the hover bar's help texts and the
对齐 button's 字幕对齐：左对齐 / 居中 / 右对齐) is looked up in
`LunaAudioCore/Strings.swift` by the `island.config` `locale`: `zh-Hans` (the
Chinese source), `zh-Hant`, `en`, `ja`, `ko`. Electron sends the shell's
interface language (the page's 界面语言 setting, or the macOS preferred languages
for 跟随系统) with every config. The helper starts in `zh-Hans` and keeps the
last locale it received, so an older Electron that never sends one keeps the
Chinese labels; an older helper ignores the field. Caption text, speaker names
and every other page-supplied string are shown as sent.

Longer labels widen only their own locale: the opened island is 80 pt wider in
English (`IslandMetrics.openedExtraWidth`); on a notched Mac the closed island's
sides are 52 pt (English) / 40 pt (Japanese / Korean) wider each so the microphone
capsule stays clear of the camera (`IslandMetrics.closedExtraSideWidth`); the hover bar 120 pt in English and
20 pt in Japanese / Korean (`SubtitleMetrics.barExtraWidth`); 简体 / 繁體 keep the
original sizes. `LocalizedLayoutTests` measures the rows per locale
(`LUNA_RENDER_DIR=<dir> swift test --filter LocalizedLayoutTests` writes PNGs).

### Bottom subtitles

Film-style captions near the bottom of the screen, floating over whatever app
is in front. `island.config.surface` picks where captions go: `island` (the
default, and the only surface of an old helper), `subtitles`, or `both`.
`visible` applies to the chosen surface(s); the island still receives every
snapshot while hidden.

`island.config.subtitles` (every field optional; an absent or invalid field
keeps its current value; types are strict: booleans must be JSON booleans, a
`1`/`0` is rejected):

```
{ backdrop: boolean,            // translucent plate behind the text (default false)
  locked: boolean,              // no hover bar, fully click-through (default false)
  fontScale: number,            // > 0, clamped to 0.8–1.6 (default 1.0)
  alignment: 'left'|'center'|'right',      // style, capability subtitleStyle (default 'center')
  maxLines: 1|2|3,              // style: lines per caption line, an integer (default 2)
  width: 'narrow'|'standard'|'wide',       // style: column 45 / 60 / 80 % of the screen width (default 'standard')
  backdropOpacity: number,      // style: plate opacity, clamped to 0.2–0.85 (default 0.45; drawn only with backdrop)
  opacity: number,              // #10, capability subtitleOpacity: whole-subtitle opacity, clamped to 0.3–1.0, rounded to 0.01 (default 1.0)
  moveHint?: boolean,           // #10, capability subtitleMoveHint: true = the one-time move hint may show (not seen yet); false / absent = never
  bilingualHold?: number,       // N5, capability bilingualHold: seconds the previous translation stays up in bilingual mode, clamped to 0.5–8, rounded to 0.1 (default 2.5; settings offer 1.5 / 2.5 / 4)
  preferredDisplayId?: number,  // CGDirectDisplayID of the main window's display
  preview?: true,               // one-shot: show a styled sample for 5 s
  placement?: {                 // when present it REPLACES the helper's placement
    lastDisplayId: number|null, // display the subtitles were last dragged to
    positions: [ {displayId, x, y} ] },    // ≤ 16 (last 16 kept), x/y 0…1
  screens?: 'all' | string[] }  // Mac 多屏字幕, capability subtitleScreens: see Several displays
```

Several displays (Mac 多屏字幕, capability `subtitleScreens`): `screens` is
`"all"` (every connected display, also ones plugged in later) or the chosen
displays' CGDisplay UUIDs (any case; duplicates and junk dropped; an empty list
or anything else is ignored and the current choice kept). Absent (never sent)
= one copy placed exactly as described under Display choice. With a choice the
helper shows one copy of the bottom subtitles per chosen, connected display
(`LunaAudioCore.SubtitleScreenSet`, NSScreen order): every copy defaults to the
primary caption stack with shared style settings; each is laid out only on its own display, at
that display's own saved position (`placement.positions[displayId]`, else the
default anchor; `lastDisplayId` does not move it), with that display's font
base, and a drag stays on that display (`subtitlesMoved` carries it). The hover
bar works on every copy; a change made on one (字号, 背景, 对齐, ◐, 锁定 /
解锁, 原文 / 译文 / 双语, a drag or reset of the shared placement) is applied
to the others as a local change (same echo rule) and reported once; ✕, 暂停 /
继续, 结束 and the microphone act on the session as before. The one-time move
hint shows on one copy only. A chosen display that is unplugged just loses its
copy (it comes back when the display is plugged in again, by UUID); with none
of the chosen displays connected one copy shows, placed as without a choice.
The top island and the meeting mini window stay single.

Opacity (`subtitleOpacity`, #10 / D10): `opacity` fades the whole caption as one
layer (text, outline, plate and the 已暂停 pill are composited first, then faded,
so the plate never shows through the text). The hover bar and the lock toast
stay fully opaque.

Bilingual hold (`bilingualHold`, 第8条 / N5): in bilingual mode the newest row
with a translation (and its source) stays up while a newer source-only row
streams; the newer row takes over once it has been source-only for
`bilingualHold` seconds, or at once when two or more newer rows exist. The
same value drives the island strip. It is a settings-only value (no local
change on the subtitles), so it has no echo rule.

Move hint (`subtitleMoveHint`, #10 方案 7): while `moveHint` is true the helper
shows 「⠿ 拖这里可以移动字幕」 once per run, the first time the bottom subtitles
draw text or the sample while a preview is up (`previewHold` from the settings
page, or a style preview; never at the start of a live session, README §3 #10
方案 7), and not while locked, dragging or with the bar showing. It sits in the
hover bar's place, left-aligned under where ⠿ 移动 appears, is fully opaque and
click-through, and never opens the bar; its row counts as hover area, so
hovering it brings up the real ⠿ 移动 handle. It sends
`subtitlesMoveHintSeen` as it appears; Electron saves `subtitles.moveHintSeen` in
preferences.json and sends `moveHint:false` from then on (a hint on screen stays
until it ends). It ends after 8 s, when the text fades out, on hover (the bar
shows the real handle), a drag, locking or hiding. Older shells never send `moveHint`, so nothing changes
for them.

Centre guide (#10 方案 2, same capability): while a drag has moved the panel and
a drop there would snap to the screen's vertical centre line (within 24 pt), a
2 pt line is drawn along that line (the visible frame's full height, click-through,
just below the subtitles); it goes away when the anchor leaves the snap range and
when the drag ends.

Dock presets (D11) are Electron-only: 上方 / 下方 / 左下 / 右下 write (or, for
下方 = 恢复默认位置, remove) the `placement.positions` entry of the subtitles'
current display and resend `placement`; there is no `moveTo` command. Suggested
anchors (the helper clamps every anchor so the bar stays on screen): top
`{x:0.5, y:1}`, bottomLeft `{x:0, y:<default y>}`, bottomRight `{x:1, y:<default y>}`.

Screen-size adaptation (capability `subtitleAutoSize`):

- Edge sentinels: `y:1` is always top-docked and `y:0` always at the bottom
  clamp; `x:0` / `x:1` pin the column to the left / right edge. A drag dropped
  within 24 pt of the top clamp (island reserve included), against the bottom
  clamp or against a side clamp (or, for a column already pinned to that edge,
  within 24 pt of its pinned place) is saved — and sent in `subtitlesMoved` — as that sentinel, and the
  window snaps there at once. A position keeps its edge when the island shows /
  hides, A±, 行数, the screen font or the display changes. Other values are
  normalized positions as before (no migration).
- Corner pinning (`x:0` / `x:1`): the whole width-preset column is on screen,
  its outer edge 8 pt from the visible frame's edge, so 窄 / 标准 / 宽 apply at
  the corners; with alignment 居中 the text is drawn against the pinned side
  (display only, the saved `alignment` is untouched; 左 / 右 picked by the user
  win; the 对齐 button shows the drawn alignment and, while pinned, toggles
  左 ↔ 右). Raw (non-sentinel) positions keep the hover-bar clamp.
- Font: the 100 % primary size is 30 × √(h / 900) pt, h = the screen height
  but at most width / 1.5 (portrait displays: 1080x1920 → 30), never below
  30 and at most 38, in 0.5 pt steps (1440x900 → 30, 1512x982 → 31.5,
  1728x1117 → 33.5, 1920x1080 → 33, 2560x1440 / 3440x1440 → 38); the
  secondary line and gaps keep their ratios and `fontScale` multiplies it. It
  follows the display the subtitles are on (applied when a drag ends, not
  during it).
- Column: also capped at 24 / 32 / 44 em (窄 / 标准 / 宽) of the primary size
  (never below 420 pt), so a line keeps about the same length on wide screens.
- Lines: while the window would be taller than half the visible frame, fewer
  lines are shown (display only, never below 1; the saved `maxLines` is kept).
- Screen changes: besides `didChangeScreenParameters`, a Space switch and every
  content refresh re-check the display's frame / visible frame and lay out again
  when either moved by more than 1 pt (Dock / menu-bar auto-hide, full-screen
  Spaces). The top island re-syncs the subtitles' top reserve whenever its
  screen changes.

Style (`subtitleStyle`): the text sits in a column of the effective text
width (+ plate padding) that stays centred on the anchor, so saved positions
need no migration and the hover bar does not move. `alignment` puts the text
block against the left edge, the centre or the right edge of that column and
aligns its wrapped lines the same way, so the text's left (right) edge stays
put as a caption grows; source and translation lines follow it, and the
已暂停 / lock pills
stay centred. Near a screen edge the column shrinks symmetrically
(effective text width), for every alignment. `maxLines` caps each line
(source, translation) and sets the window height; `width` replaces the fixed
60 % column. An unknown or invalid style value is ignored (keeps the current
value), like every other field. Reserved for later style fields (not sent
yet, ignored): `textColor`, `motion`, `order`. The style applies to the
bottom subtitles only; the top island keeps its own fixed layout and
`fontScale`.

`placement` decoding is lenient: entries with a bad `displayId` (not an
integer in 0…2³²−1) or a non-finite `x`/`y` are skipped, `x`/`y` are clamped
to 0…1 and a later duplicate id wins. Positions are the bottom-centre of the
text plate, normalized against the display's `visibleFrame` (origin
bottom-left), so they survive resolution and Dock changes.

Display choice: `placement.lastDisplayId` (if connected) → `preferredDisplayId`
→ the menu-bar screen → the first screen; the saved position for that display,
else the default anchor (horizontally centred, 8 % of the screen height above
the visible bottom, so it clears the Dock). The anchor is clamped so the hover
bar stays on screen; near an edge the text wraps sooner. The helper logs
`[subtitles] preferred=… main=… screens=[…]` once per armed session.

Content (`phase`): armed (`visible` and the surface shows subtitles) and
`recording`/`processing` → the newest line; `paused` → the last caption stays
on screen without fading, with a small click-through 「已暂停」 marker in the
hover bar's place (第9条; a 「已暂停」 pill only when there is no caption to
keep); any other status or `visible:false` → nothing (hidden at once).
Per display mode (D15):

- 原文: the newest source, large.
- 译文: the newest translation, large. The previous finished translation stays
  up while the next sentence's source streams, and is replaced when the new
  translation starts.
- 双语: the newest translated row: its source small and dim above, its
  translation large. A newer source-only row takes over once it has been
  source-only for 2.5 s, or at once when there are two or more newer rows
  (第8条; the closed island's strip uses the same choice; while such a hold is
  pending the bottom subtitles do not fade, since speech is still streaming);
  then one large line
  of height is reserved while its translation is pending, so the source line
  does not jump.

Each line is at most `maxLines` lines tall (default two) and shows the newest
whole wrapped lines, never a "…" (第8条): appending text only changes the last
line; when a new line starts, the shown lines roll up by exactly one line with
a 0.2 s upward slide, and the text that continues above fades out at the top
edge. The window height does not change. No
「AI 合成声音」 tag is drawn (D13; older helpers drew one before a `synthetic`
translation). The text is
white with a black outline and a soft shadow (no background unless
`backdrop`), and fades out 5 s after its last real change (elapsed-only
snapshots do not count) and back in on the next one.

Hover bar (D8): it can only be reached while something is drawn (text, the
已暂停 pill or the preview); otherwise the window is empty and fully
click-through. Hovering the text for 0.15 s shows a fixed-width bar above it;
it hides 1 s after the pointer leaves. While shown, the bar keeps its place
(caption changes and A−/A+ never move it under the pointer; it only drops when
A− would push it out of the window). Only the bar takes clicks; clicks on the text always
reach the app underneath. Controls: 「⠿ 移动」 (drag to move; double-click resets; from desktop
1.0.10(11) the bar's empty space drags too, without the double-click reset),
原文/译文/双语, A−/A+ (0.1 steps), 背景, 对齐 (cycles 左对齐 → 居中 → 右对齐), ◐ (capability
`subtitleOpacity`: whole-subtitle opacity 100 → 75 → 50 %), then (第9条) 暂停 / 继续 and 结束
(two taps within 3 s; the first fills the button red, help 再点一次结束) — in a meeting the
microphone button and 离开会议 (one tap; the main window confirms) instead — 🔒 (lock: shows
「已锁定，鼠标移到字幕上可解锁」 for 2.5 s; the full bar never shows while locked), ✕ (see
Captions off: 底部 → captions off, 两者 → the island stays). The bar is 615 pt wide (+40 in a
meeting, + the per-locale extra).

Locked (第11条, capability `subtitleHoverUnlock`): the text stays click-through.
Resting the pointer on the text for 0.5 s shows one small 「🔓 解锁」 capsule in
the bar's place, lined up with the text alignment; it hides 1 s after the
pointer leaves the text and the capsule, and with the text (fade, toast).
Only the capsule takes clicks; clicking it unlocks at once, sends
`subtitlesLockChanged` with `locked:false`, and the normal hover bar works
again.

Reset (D9): double-clicking ⠿ removes the saved position of the display the
subtitles are on and moves them to its default anchor. `lastDisplayId` stays
that display, unless it is the display the fallback order would pick anyway
(preferred, then menu-bar screen); then it is cleared so the subtitles follow
the main window again.

Preview (D16; superseded by Preview hold on helpers with `captionPreviewHold`): a config with `preview:true` while the surface shows subtitles
and nothing real is showing displays a sample caption (「底部字幕会显示在这里」
under "This is how your subtitles will look") in the current style for 5 s
at the current placement, even when `visible` is false, with the bar reachable so the
user can drag it. The preview lasts while the bar is visible or a drag is in
progress.

Actions (`island.action`, helper → Electron):

| action | fields | when |
|---|---|---|
| `subtitlesClose` | — | ✕. The helper has already hidden the subtitles: surface `subtitles` → captions off; `both` → `island` (see Captions off). |
| `subtitlesMoved` | `displayId` uint32, `x` 0…1, `y` 0…1 | End of a real drag (moved ≥ 2 pt). |
| `subtitlesPositionReset` | `displayId` uint32, `lastDisplayId` uint32\|`null` (key always present) | Double-click on ⠿. |
| `subtitlesFontScaleChanged` | `fontScale` 0.8…1.6 | A− / A+. |
| `subtitlesBackdropChanged` | `backdrop` bool | 背景. |
| `subtitlesLockChanged` | `locked` bool | 🔒 (`true`), or the 解锁 capsule on locked subtitles (`false`, capability `subtitleHoverUnlock`). |
| `subtitlesAlignmentChanged` | `alignment` `left`\|`center`\|`right` | 对齐 (capability `subtitleStyle`). |
| `subtitlesOpacityChanged` | `opacity` 0.3…1.0 | ◐ on the hover bar (capability `subtitleOpacity`; cycles 1.0 → 0.75 → 0.5 → 1.0). |
| `subtitlesMoveHintSeen` | — | The one-time move hint appeared (capability `subtitleMoveHint`; at most once per run, only after `moveHint:true`). Electron saves it; never forwarded to the page. |
| `subtitlesClicked` | — | A plain click (≤ 4 pt, ≤ 0.5 s) on the text (capability `captionTapReturn`; see Return to the meeting). Electron's own; never forwarded to the page. |
| `setDisplay` | `display` | 原文/译文/双语 on either surface. |

Echo rule: the helper applies every change locally first; Electron persists it
and sends a fresh full `island.config`. For 1.5 s after a local change of
`surface`, `captionsOff`, `pinned`, `width`, `subtitles.fontScale`, `.backdrop`, `.locked`, `.alignment`, `.opacity` or `.placement`, an
incoming value equal to a value the field had *before* the change is ignored
(a config that was already in flight); any other value applies at once. An
incoming value equal to the current one is a no-op (no relayout, no fade) and
confirms the change (第21条): it is Electron's echo, every later config on the
ordered socket is at least as new, so the 1.5 s window ends there (a change
made in the page or the tray right after the local one is never dropped).
Exception: when the field came back to a value it had before inside the window
(A+ then A−, ◐ round trip), that value is also a pre-change one and does not
confirm (it may be a stale in-flight config); the window then runs out.
When a value was dropped, the helper re-applies Electron's newest merged
config once the window is over (never `preview`, never `display`), so a dropped
config can never leave it out of sync for longer than 1.5 s.
The window is never moved while a drag is in progress.

Window: a borderless non-activating `NSPanel` that never becomes key or main
and is never activated (`orderFrontRegardless` only), at level `.statusBar`
(25), below the island (`.mainMenu + 3` = 27), so in `both` the island stays
on top; `canJoinAllSpaces`, `fullScreenAuxiliary`, `stationary`,
`ignoresCycle`, so it shows over full-screen apps on every Space and is skipped by
window cycling. `sharingType` is left at the default (D6): the subtitles
appear in screen shares and recordings.

### Mac caption preferences for typography, backgrounds, and display presentation

The helper advertises the capabilities below in `ready.capabilities`. Electron mirrors the
supported flags in `getCaptionPreferences` and `setCaptionLayout`. It gates the corresponding wire
fields on the helper's capabilities. Old helpers and saved preferences retain their defaults.

| Capability | Saved underneath `preferences.json` → `subtitles` | `island.config.subtitles` |
| --- | --- | --- |
| `captionEqualTranslationSize` | `equalTranslationSize`, default `false` | Boolean. Also applies to the island. |
| `captionLineScales` | `sourceScale`, `primaryScale`, `extraScale` (default `1`); `sameSize` (default `false`) | Bottom panels only. Finite numeric scales are clamped to `0.6…2.0` and rounded to `0.1`; `sameSize` is a boolean. Omitted or invalid fields keep their current value. |
| `captionExtraMaxLines` | `secondTranslationMaxLines`, `thirdTranslationMaxLines` (default `1` each) | Bottom panels only. Each accepts the integer `1` or `2`. Omitted or invalid fields keep their current value. |
| `captionTextColor` | `textColor`, default `"auto"` | `"auto"` restores the default colors. An uppercase six-digit `"#RRGGBB"` applies a solid color to the transcription and translations across bottom, fullscreen, and top island captions. Omitted or invalid values keep the current color. |
| `subtitleBackdropSizing` | `backdropSizing`, default `"content"` | `"content"` or `"fixed"`. Fixed sizing applies when `backdrop` is true. |
| `subtitleScreenLanguages` | `screenOverrides[displayUuid].language`, default absent (follow primary) | Same UUID-keyed field, alongside the existing `screens` selection. |
| `subtitleScreenFullscreen` | `screenOverrides[displayUuid].mode`, default absent (`"bottom"`) | Same UUID-keyed field. `"fullscreen"` requires an explicitly selected, connected display during a live caption session. |

The bottom panel multiplies its screen-adapted base by the existing `fontScale` and then applies
the per-line scales to the original proportions (primary `1`, bilingual source `17/30`, extras
`0.73`). Source-only mode uses its existing full-size base with `sourceScale`. `sameSize` uses
the final primary font size for all lines. With `equalTranslationSize` alone, extras match the
final primary size and the source follows its own scale. Full-screen presentation and the island
continue to use their existing sizing.

`screenOverrides` is a complete replacement map when supplied. An empty object clears the map.
Electron retains saved overrides for disconnected or unticked displays and validates a page's
`subtitleScreenOverride` patch against the selected displays. The `screenOverrides` map holds up to 16
UUIDs. Legacy automatic placement continues to use the bottom subtitle window.

New optional `island.update.snapshot` fields:

- `stackedExtraCount` is the configured simultaneous-extra count (0–2). Fixed plates use it to
  reserve space before a translation arrives. Without it, the helper uses the existing stack count.
- `screenLanguages` lists up to 16 assigned languages available for this session. A row's
  `screenTranslations` carries their entries (`{language, label, text, done}`) with their own completion
  state. An available assignment with pending or absent text keeps that language's line empty. An
  unavailable assignment follows the primary stream, including its simultaneous stack.
- A meeting row may include `screenSource: {language, text}` for projecting the original line
  against the chosen target. The island continues to render `translation` and `translations`;
  `translations` still carries the primary plus up to two simultaneous extras. Meeting rows with
  text only for an assigned screen are omitted from the island and primary fallback views.

Full-screen captions use a borderless native panel on the display's full frame. They display recent
rows with the newest at the bottom. A screen following the primary also renders its simultaneous
extra translations when the caption mode includes translations. The helper closes the panel on
disconnect and can show the legacy bottom window on the remaining display. The hover button or
Escape in the panel exits it.
While Luna is focused, Escape targets the full-screen caption display under the pointer via
`{"cmd":"island.exitFullscreen","displayId":7,"sessionId":"meeting-1"}`. The helper ignores stale
session IDs and sends `{"event":"subtitleFullscreenExited","screen":"<display UUID>","sessionId":"meeting-1"}`
on a successful exit. The saved mode is unchanged. Electron can replay a session's exits after
restarting the helper via `island.config.subtitles.fullscreenExit: {sessionId, screens: [displayUuid, …]}`.

## Main-thread watchdog (#4)

The island and the bottom subtitles run on the helper's main thread. From
desktop 1.0.10(11) a 0.5 s heartbeat on the main run loop (common modes) is
checked once a second from a background thread, only while a caption surface or
a preview is visible (App Nap is held off meanwhile; the clock is
`systemUptime` and is reset after `NSWorkspace.didWake`). A stall over 3 s logs a
WARN; over 8 s it sends `{"event":"watchdogAbort","stalledSeconds":8}` (flushed,
at most 0.5 s), logs `main thread stalled 8s, aborting for crash report` and
calls `abort()`, so ReportCrash writes a `.ips` with the main-thread stack. A
second probe on the `.default` run-loop mode only logs (tracking loops).
Electron classifies the exit as a watchdog exit only after that event, or for a
SIGABRT whose last stderr line is the abort line (judged on the child's `close`,
after stdio drained); any other SIGABRT (an uncaught NSException) stays a plain
crash. It then reports `helperExited` with `reason:"watchdog"`
(page: `capture-stopped` `cause:"watchdog"`), restarts the helper, restores
capture and the island config / snapshot, and tells the page
`island-recovered` (third time in 10 minutes: the island stays hidden for the
session, `disabled:true`).

## CLI self-tests (no socket)

Each prints exactly one JSON line to stdout. Exit code is 0 on success, 2 on a
reported error, and 64 on bad arguments.

```
swift build -c debug
.build/debug/LunaAudioHelper list-devices
.build/debug/LunaAudioHelper capture --source mic|system --seconds 3 --out /tmp/x.wav [--device UID] [--exclude-pid PID]
.build/debug/LunaAudioHelper selftest-echo --seconds 6
python3 scripts/ipc_smoke.py .build/debug/LunaAudioHelper --source dual --seconds 2   # socket end-to-end (+ island commands)
.build/debug/LunaAudioHelper island-demo --seconds 8 [--open] [--display source|translation|bilingual] [--font-scale 1.2] [--click-through] \
    [--surface island|subtitles|both] [--backdrop] [--subtitle-font-scale 1.0] [--locked] [--preview] [--bar] [--paused] [--confirm-stop] [--show-unlock] \
    [--subtitle-align left|center|right] [--subtitle-lines 1|2|3] [--subtitle-width narrow|standard|wide] [--backdrop-opacity 0.45] \
    [--meeting on|off|locked|requested] [--move-hint] [--screen 1512x982 [--notch-width 185]] [--subtitle-preset top|bottomLeft|bottomRight]
swift test
```

`island-demo` shows the island and/or the bottom subtitles (`--surface`,
default `island`; an unknown value exits 64) with streaming sample captions
(both origins, one synthetic row, two rows with the speaker 王经理) for
`--seconds`, then prints
`{ok, open, display, rows, screen:{width,height,hasNotch,…}, islandSize, actions:[names], actionEvents:[…], surface, subtitles:{armed, shown, displayId, visibleFrame, frame:{x,y,width,height}, textWidth, backdrop, locked, fontScale, contentShowing, visibleContent, display, alignment, maxLines, width, backdropOpacity, contentRect}}`
(`contentRect` null while nothing is drawn; an unknown `--subtitle-align` / `--subtitle-width` / `--subtitle-lines` exits 64).
The buttons act on the demo (pause/resume/stop/toggleTts/display; ✕ switches
the surface), and every click is listed in `actions`, so it doubles as a
manual QA harness. `--bar` shows the subtitle hover bar without hovering (for
screenshots); `--paused` starts paused (the caption stays with the 已暂停 marker, the bar shows 继续), `--confirm-stop` taps the bar's 结束 once (the red confirm state), `--show-unlock` (with `--locked`) shows the 解锁 capsule without hovering; `--move-hint` allows the one-time move hint (as Electron does before it is seen). `--screen WxH` lays the island and the subtitles out as on a display of that size (placed at the menu-bar screen's origin, a 70 pt Dock and a 24 pt menu bar, or 38 pt with a notch; 1512x982 / 1728x1117 get the 185 / 224 pt notch unless `--notch-width` says otherwise, 0 = none) for screen-size QA; `--subtitle-preset` applies a dock preset; the result's `screen` then has `virtual:true`, `islandPanel` gives the panel size and `subtitles` adds `primaryFontSize`, `effectiveMaxLines`, `edgePinned`, `topDocked`. `--meeting <microphone>` runs it as a meeting snapshot (the
microphone button toggles on/off, 举手 turns locked into requested), and the
result adds `meeting:{microphone, barWidth}`.

`selftest-echo` plays a quiet 1 kHz tone and measures how much of the captured
system-audio energy sits at 1 kHz (Goertzel; ~1.0 means the tone is present, ~0
means it is absent). Each phase lasts `--seconds`:

1. `self`: the helper's own player, with `excludesCurrentProcessAudio = true`. The tone **must be absent**.
2. `selfNotExcluded`: the same with `= false`. This is a control: the tone must be present, which proves the player really is audible to SCK.
3. `foreignNotExcluded`: `/usr/bin/afplay` plays the tone. It must be present, which proves the capture pipeline works.
4. `foreignExcluded`: the same, with `excludePids = [afplay pid]`.

The output contains `{selfToneRatio, selfNotExcludedRatio, foreignNotExcludedRatio, foreignExcludedRatio, verdict, phases}`.
Without Screen Recording permission the output is
`{"error":"screen_recording_permission","detail":…}`.

## Known limitations / notes

- **PID exclusion is per SCK application.** `excludePids` goes through
  `SCContentFilter(display:excludingApplications:)`, which can only exclude
  processes that `SCShareableContent.applications` lists, meaning GUI apps.
  Windowless processes such as `afplay` are not listed. They are reported in
  `unlistedPids` and **cannot be excluded**. In practice `foreignExcluded`
  still contains the tone, so the verdict is
  `partial_self_excluded_but_afplay_not_listed_by_sck`. Excluding Electron's
  own web audio would need its Chromium audio-service helper process to be
  attributed to the listed app, which has not been verified. Two alternatives:
  play everything through this helper (the current design), or use CoreAudio
  process taps on macOS 14.2+ (`CATapDescription` with excluded process
  objects), which work by process rather than by app.
- TCC: when Electron spawns the helper, the Microphone and Screen Recording
  grants are attributed to the responsible app, which is the Electron bundle.
  That bundle needs `NSMicrophoneUsageDescription`, and the helper must be
  signed and bundled inside it. For CLI runs, the grants belong to the
  terminal or host app.
- After an `AVAudioEngineConfigurationChange` or a default-output change the
  queued TTS is dropped (the engine had to stop); playback resumes with the
  next chunk on the right device, or pauses as described in Output routing.
- Only output loss pauses anything. A disappearing microphone is reported via
  `devicesChanged`; the consumer decides whether to restart capture.
