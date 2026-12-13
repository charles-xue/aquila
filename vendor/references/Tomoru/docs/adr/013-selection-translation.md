# ADR 013: Selection translation

[中文](013-selection-translation_zh.md)

Date: 2026-11-29. Status: accepted.

## Context

[#6](https://github.com/ACAne0320/Tomoru/issues/6) asks to translate text the user selects in
another app. Tools that do this usually simulate Cmd+C or Ctrl+C and read the clipboard: that
sends a key to the other app (in a terminal it can stop a program), races the user's own copy, and
needs restoring the clipboard. They also send every selection to the translator before the user
asks.

Spikes measured what the system's accessibility API reads without copying. On macOS,
AX read the selection in browsers, Electron apps and Preview, but not in Telegram or terminals
that draw their own text; the first read after an app becomes active often failed and the second
worked, and the selection's bounds were often wrong. On Windows, UI Automation's `TextPattern` read
it in Notepad, Chrome, Word, Windows Terminal and Edge's PDF viewer in about 16 ms, and reports
password fields.

## Decision

1. The engine reads the selection once on each left-button release after a drag or a double
   click, with one retry 150 ms later, and sends it to the app with where the button went up
   (`watch-selection`, [engine protocol](../engine-protocol.md)). It never copies. Where the API
   reads nothing, no button shows; password fields and macOS's secure input are skipped. Keyboard
   selections aren't watched.
2. The text stays in the app until the user clicks the button; only then does it go to the
   translation engine of the current scene (`c.Active(MT)`), or the one chosen in the selection
   translation window (`Prefs.SelectionMT`, kept until set back to the default; when it can't
   translate, the window says why rather than using another), into the language pictures use (`ImageTgt`). The window changes that language
   for both. No source language is sent: the models detect it. Length is not capped: the engine's
   own error is shown.
3. The button and the window are placed at the release point, not at the selection's bounds, which
   AX often gets wrong. The button is a non-activating panel (`ShowInactive`), so the other app
   keeps its focus and its selection; it stays until the next selection, or until any press
   elsewhere, a right click or the wheel closes it. It has no time limit.
4. The selection translation window closes when it loses the focus to another app, but not to one of Tomoru's own
   windows or menus (`mygo.FocusedWindow`), so its language and engine menus work.
5. Selected text is written, not speech: `translate.Request.Written` drops the subtitle style from
   the prompts, asks to keep paragraphs and line breaks, and gives the request at least two
   minutes, since a cloud engine's 8 s for a subtitle line would cut off a page.
6. On macOS the permission is Accessibility, guided with System Settings' drag panel
   (`permissionflow`) like Screen Recording. Windows asks for none. Linux asks for none either, but
   not every desktop shares the selection: where the engine answers `denied`, the setting and the
   guide say this desktop doesn't let Tomoru read it. On GNOME the setting and the guide offer to
   install Tomoru's Shell extension (`unknown`), then ask to log out and back in (`relogin`).
7. The setting is off by default: reading every selection, even locally, should be the user's
   choice. The first-run guide offers it as a step after pictures that the user can skip. Its stage
   is a short wiki entry in the spoken language to select and translate with the chosen engine.
   The guide reads that selection itself, since Tomoru's own text exposes none to Accessibility,
   and shows the button once the pointer lets go of the selection (`Element.Selecting`), as other
   apps do.
8. On Linux the engine reads PRIMARY, which apps set on selecting, so nothing is copied. Under X11 it
   watches the buttons as on Windows. Wayland lets no app see another's buttons or the pointer:
   on Plasma the engine reads PRIMARY through `ext_data_control_manager_v1`, shows the button once
   it stops changing for 300 ms (GTK and Chromium set it on every move of a drag), and asks KWin's
   scripting where the pointer is. The protocol's few tables are written in the engine rather than
   generated, so the build needs no `wayland-scanner` or protocol files. GNOME offers neither, and
   only GNOME Shell sees another app's pointer and buttons there, so the engine carries a Shell
   extension (`engine/linux/gnome/extension`), Tomoru's one extension for whatever needs GNOME
   Shell (uuid `tomoru@acane.dev`, called Tomoru in GNOME's Extensions app), and installs it into the user's extensions when the
   user clicks to, not through extensions.gnome.org: it ships and updates with Tomoru. GNOME loads a
   new extension only at login, hence one re-login; its metadata `version` tells an old one from
   the one this engine carries. An older copy that is turned on is replaced on the next access
   check, and each use asks for the version that first had it, so selections go on from the old
   copy until the next login loads the new one (version 2 follows the pointer, ADR 008 item 22).
   The extension watches PRIMARY only while an engine asks it to,
   shows the button as the Plasma path does once the left button is up, and polls the buttons
   (GNOME Shell sees no events aimed at app windows) only while the button shows, until the first
   press. It sends selections to the engine that asked, not to the whole bus.

## Consequences

- Apps that expose no accessibility text (Telegram on macOS, some games and terminals) get no
  button. Selecting by keyboard shows none either.
- Statistics show selections on a side of their own, as pictures have theirs, by engine: how
  many, the selected text's length, the tokens and the time to a translation. Never what was
  translated.
- Typing over a selection without a click leaves the button until the next press.
- On Linux Chromium puts a password field's plain text into PRIMARY; the engine can't tell it from
  other text, so a selected password gets a button. It stays in the app unless the user clicks it.
- Under Wayland a click that keeps the selection, or the wheel, doesn't close the button: the
  engine sees only PRIMARY change and windows become active. On GNOME a click does close it.
- Selecting with the keyboard under Wayland shows the button too, once the selection settles.
- The extension lists the GNOME versions it runs on (`shell-version`); each new GNOME needs it
  added, or the Shell refuses it and the engine answers `denied`. Any app on the session bus could
  ask the extension for selections, as any app may use data-control on Plasma or read PRIMARY
  under X11.
- Turning selection translation off leaves the extension installed and idle; it can be removed in
  GNOME's Extensions app.
