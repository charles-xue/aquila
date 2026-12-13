# Privacy and data handling

[中文](privacy_zh.md)

This document explains what Tomoru reads, where data goes, and what stays on your computer.

## Audio

- Tomoru listens only to what your computer plays, never your microphone.
- **macOS**: requests only System Audio Recording permission.
- **Windows**: "All system audio" captures the default playback device and follows output device
  changes. If calls such as Teams are silent in single-app capture, use all system audio and set
  the call's speaker to that same default device.
- **Linux**: captures all system audio from the default output device.

## Recognition and translation

Where audio and text go depends strictly on the engines you choose:

- **Local engines** (Apple speech recognition on macOS, on-device recognition models, and on-device
  translation models) run on your computer. Audio and text never leave your device.
- **Cloud engines** and custom APIs send audio or text only to the service you selected. If the
  chosen engine fails, Tomoru reports the error instead of falling back to another service.
- **Telling speakers apart** is off by default. When on, it runs on your computer even when
  recognition is in the cloud: the audio goes to the on-device model, only speaker numbers come out,
  and nothing about a voice is kept after the session.

## Subtitle history and statistics

- Subtitle history is off by default. When turned on, originals and translations are stored only on
  your computer, and you can delete them at any time.
- Usage statistics are stored locally and record only counts, duration, and token totals—never the
  text or images you translated.

## Screen (picture) translation

- Only the region you select—or the screenshot already on your clipboard—is translated. Neither the
  image nor its translation is saved.
- The image goes only to the engine you pick for pictures: Index-Translate in the cloud by default,
  unless you choose a local model or your own API.
- Translating a screenshot from the clipboard needs no extra permission. Selecting part of the
  screen is optional; on macOS it needs Screen Recording permission, and on Linux Wayland the
  desktop asks once for screenshot permission.

## Selection translation

- Selection translation is off by default.
- When enabled, Tomoru reads selected text locally only to decide whether to show the translate
  button. Text is sent to your translation engine only after you click the button.
- It never simulates copy and never touches your clipboard.
- Password fields (and macOS secure input) are skipped, with one platform caveat: Chromium on Linux
  exposes password field selections to other apps through the PRIMARY selection like any other
  selection.
- On macOS, selection translation requires Accessibility permission. On GNOME (Linux), it uses a
  small Shell extension that Tomoru installs when you choose to enable it; the extension reads
  nothing while Tomoru isn't watching.
