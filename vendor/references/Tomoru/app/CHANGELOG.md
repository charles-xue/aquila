# Changelog

## 0.2.9

The first-run guide shows where models are saved, so they can go on another drive before the
first download, and uninstalling on Windows can delete Tomoru's data too. Dragged subtitles keep
up with the pointer on Wayland, and History shows a session while it is still running.

### Improved

- The first-run guide shows where models are saved, with Change… to put them on another drive
  before they download, and uninstalling on Windows can delete your settings, subtitle history
  and downloaded models too. ([#230](https://github.com/ACAne0320/Tomoru/issues/230) by @NikoCat233, [#231](https://github.com/ACAne0320/Tomoru/pull/231))

### Fixed

- An OpenAI-compatible server that opens live transcription but never answers falls back to
  recognizing again every half second, instead of stopping the session, and scene names go to a
  server of your own as a prompt even when the model is named `gpt-transcribe`.
  ([#217](https://github.com/ACAne0320/Tomoru/issues/217) by @fisk26449-sketch, [#220](https://github.com/ACAne0320/Tomoru/pull/220))
- The first-run guide's Select to translate step shows a translation's bold names and other
  formatting as the picture card does, instead of the asterisks around them.
  ([#207](https://github.com/ACAne0320/Tomoru/issues/207), [#223](https://github.com/ACAne0320/Tomoru/pull/223))
- History lists a session while it is still running, and its open lines grow as they are said,
  instead of showing it only after translating stops. ([#208](https://github.com/ACAne0320/Tomoru/issues/208),
  [#224](https://github.com/ACAne0320/Tomoru/pull/224))
- On Wayland desktops such as KDE Plasma and Hyprland, dragged subtitles keep up with the pointer
  instead of moving half as far, and resizing them no longer shakes.
  ([#227](https://github.com/ACAne0320/Tomoru/pull/227) by @zhangnjsd)

## 0.2.8

Recognition can run on a speech server of your own, such as llama.cpp with Qwen3-ASR on another
computer, and its text shows as it is said even when the server has no live transcription.

### Improved

- OpenAI recognition is now OpenAI-compatible, for a server of your own too, such as llama.cpp
  running Qwen3-ASR on another computer. Tomoru uses live transcription where the service has
  it; where it doesn't, text still shows as it is said, recognized again every half second. On a
  service billed by use, OpenAI's `gpt-transcribe` included, that costs several times as much;
  the settings say so. A server of your own needs no API key unless you set one. ([#217](https://github.com/ACAne0320/Tomoru/issues/217) by
  @fisk26449-sketch, [#218](https://github.com/ACAne0320/Tomoru/pull/218))

## 0.2.7

Tomoru tells two speakers apart, and translating pauses by itself when it is left on with nothing
to hear. Windows on Arm and arm64 Linux get their own installers, and Windows 10 is supported too.

### New

- Tell speakers apart: when two people take turns, say a podcast or a two-person stream, each
  one's lines are cut where the voice changes and translated on their own, and the subtitles and
  History show a numbered dot for who said each line. Turn it on under Speech recognition; it
  downloads a model of about 120 MB first. Apple Speech passes no audio to Tomoru, so it can't tell
  speakers apart, and Windows on Arm doesn't have it yet.
  ([#187](https://github.com/ACAne0320/Tomoru/issues/187) by @ShirazuNagisa,
  [#180](https://github.com/ACAne0320/Tomoru/pull/180) by @ShirazuNagisa)
- Left on by mistake, translating pauses by itself after 20 minutes without subtitles and frees
  the models it held; press the shortcut to start again. Change the minutes or turn it off in
  Settings › Preferences.
  ([#205](https://github.com/ACAne0320/Tomoru/issues/205) by @vanjune,
  [#206](https://github.com/ACAne0320/Tomoru/pull/206))
- Installers for Windows on Arm and arm64 Linux, and the download button picks them on those
  computers. arm64 Linux needs Ubuntu 24.04 or a distribution as new.
  ([#199](https://github.com/ACAne0320/Tomoru/pull/199),
  [#200](https://github.com/ACAne0320/Tomoru/pull/200))
- Windows 10 is supported too. ([#200](https://github.com/ACAne0320/Tomoru/pull/200))

### Improved

- On Speech & Translation, Translate ahead and Selection translation sit with the translation
  engine, and the model folder has a Storage group of its own.
  ([#198](https://github.com/ACAne0320/Tomoru/pull/198))
- On KDE Plasma, Settings and the guide have no title bar of the window manager's: their buttons
  sit on the page, in dark mode too. ([#202](https://github.com/ACAne0320/Tomoru/pull/202))

### Fixed

- With Hy-MT3 1.8B, a sentence still being spoken no longer shows as a translated instruction,
  "It's the start of something that hasn't been finished yet…", instead of what was said.
  ([#201](https://github.com/ACAne0320/Tomoru/issues/201))
- On KDE Plasma, the tray remembers whether it shows Tomoru's icon. Set it once more after
  updating. ([#202](https://github.com/ACAne0320/Tomoru/pull/202))
- On KDE Plasma, the translate button beside a selection no longer takes the keyboard from the
  app you are typing in. ([#202](https://github.com/ACAne0320/Tomoru/pull/202))

## 0.2.6

Select text in any app and translate it with one click, on macOS, Windows and Linux. Under Wayland,
locked subtitles show their lock when you point at them over another app.

On macOS, selection translation needs Accessibility. On GNOME, it and the subtitle lock work
through a small GNOME Shell extension that Tomoru installs, after one re-login.

### New

- Selection translation: select text in any app, say a Japanese wiki page or a game's patch notes,
  and a translate button shows beside it; click it, and a window shows the translation, with
  its own target language and engine. Only then does the text go to the engine. It is off by
  default: turn it on in Settings › Speech & translation, or in the first-run guide. Password
  fields get no button, except in Chromium browsers on Linux, which share a selected password like
  any other text. Statistics count pictures and selections apart from subtitles.
  ([#6](https://github.com/ACAne0320/Tomoru/issues/6), [#183](https://github.com/ACAne0320/Tomoru/pull/183), [#191](https://github.com/ACAne0320/Tomoru/pull/191))

### Improved

- About links Tomoru's website and GitHub. ([#177](https://github.com/ACAne0320/Tomoru/issues/177) by @elviscai,
  [#179](https://github.com/ACAne0320/Tomoru/pull/179))

### Fixed

- Under Wayland, on GNOME and Plasma, locked subtitles show their lock when the pointer rests on
  them over another app, so they can be unlocked again. On GNOME, the first-run guide and
  Settings › Subtitle style install Tomoru's GNOME extension for it.
  ([#192](https://github.com/ACAne0320/Tomoru/issues/192), [#195](https://github.com/ACAne0320/Tomoru/pull/195))
- On GNOME, while subtitles show, a window opened from another app gets the focus instead of a
  "… is ready" notice. ([#185](https://github.com/ACAne0320/Tomoru/issues/185) by @TARS-snail,
  [#188](https://github.com/ACAne0320/Tomoru/pull/188) by @TARS-snail)
- With displays of different scales, the picture card and the selection's button show on the
  display you selected on. ([#184](https://github.com/ACAne0320/Tomoru/issues/184), [#186](https://github.com/ACAne0320/Tomoru/pull/186))
- On Linux, the picture card and its full picture have round corners, as on macOS and Windows.
  ([#196](https://github.com/ACAne0320/Tomoru/issues/196), [#197](https://github.com/ACAne0320/Tomoru/pull/197))

## 0.2.5

On Windows, the local models run where screen recorders, game overlays and game tools are
installed. On macOS, a screenshot can pick the subtitles alone, or the window under them.

### Fixed

- On Windows, the local models run where screen recorders, game overlays and game tools such as
  OBS, Heybox or GamePP are installed: the Vulkan layers they add to every app could crash the
  model as it loaded. When a recognition model can't run, Tomoru now says so, instead of naming the
  translation model. ([#172](https://github.com/ACAne0320/Tomoru/issues/172) by @GBoxer,
  [#174](https://github.com/ACAne0320/Tomoru/pull/174))
- A Qwen3-ASR download paused before 0.2.4 and resumed after it starts over, instead of running to
  the end and then failing as damaged. ([#171](https://github.com/ACAne0320/Tomoru/pull/171))
- On macOS, the screenshot tool's window picker passes over the subtitles while none show, so the
  window under them can be picked, and picking the subtitles takes just their block instead of the
  whole screen. ([#161](https://github.com/ACAne0320/Tomoru/pull/161))
- On macOS, with Hide subtitles from screen recording on, the frame shown by Adjust position is
  glass instead of black. ([#176](https://github.com/ACAne0320/Tomoru/pull/176))

## 0.2.4

Hy-MT3 translates on the device, and each scene can choose its own recognition and translation.
Qwen3-ASR downloads again on systems in Chinese.

### New

- Hy-MT3 1.8B and 7B translate on the device, ahead of Hy-MT2 in one Hy-MT family: closer to
  human subtitles, and a little sooner. A Hy-MT2 already downloaded stays and works as before; the
  app no longer downloads it. ([#166](https://github.com/ACAne0320/Tomoru/pull/166))
- Each scene can choose its own recognition and translation in Settings › Scenes, say a local
  model for a game and the cloud for a stream. A scene that chooses nothing follows Speech &
  translation, and one whose choice can't run now uses it and says so.
  ([#165](https://github.com/ACAne0320/Tomoru/issues/165) by @elviscai, [#167](https://github.com/ACAne0320/Tomoru/pull/167))

### Improved

- Play a sample in the guide speaks in Tomoru's own voice, in Japanese, Chinese, English or
  Korean, instead of the system's, which had no voice where a language pack was missing; it now
  plays on Linux too. ([12d0f3d](https://github.com/ACAne0320/Tomoru/commit/12d0f3d))
- The first-run guide has no system title bar on macOS either.
  ([b1c1f6f](https://github.com/ACAne0320/Tomoru/commit/b1c1f6f))

### Fixed

- Qwen3-ASR downloads again where ModelScope comes first: since its files were updated, the
  download stopped near the end with "416 Requested Range Not Satisfiable" and started over. It
  now downloads the latest files, and files downloaded before keep working.
  ([#169](https://github.com/ACAne0320/Tomoru/issues/169) by @Axianixx, [#170](https://github.com/ACAne0320/Tomoru/pull/170))

## 0.2.3

The settings window looks the same on every platform: the pages on cream paper, the sidebar a
card on it. Switching between light and dark fades, the sky first and the text after it. Cloud
recognition, the proxy and picture translation say what went wrong instead of quietly working
around it.

### Improved

- The settings window is the paper on every platform, with no title band; the sidebar is a sand
  card on it, the page shown raised on the card. The window's buttons follow the app's
  appearance. ([#101](https://github.com/ACAne0320/Tomoru/pull/101),
  [#157](https://github.com/ACAne0320/Tomoru/pull/157))
- Colors each keep one job: empty pages are a dashed outline instead of a block; in dark,
  pickers and segments sit a step lighter than what they are on, and the chosen row is indigo
  rather than mauve; amber is kept for the main action, and switches and sliders take the
  indigo. Section titles are a size larger, and each project in About's credits shows a link
  icon. ([#158](https://github.com/ACAne0320/Tomoru/pull/158))
- Switching between light and dark fades instead of jumping: the paper and cards darken or
  brighten first, the text follows a moment later. With Reduce Motion on, it switches at once.
  ([#163](https://github.com/ACAne0320/Tomoru/pull/163))
- On Windows, apps from the Store show by the name Start gives them, as "Media Player", instead
  of their file's name. ([#162](https://github.com/ACAne0320/Tomoru/pull/162))
- The sound source menu keeps the app chosen in it as the list of apps changes while it is open.
  ([#155](https://github.com/ACAne0320/Tomoru/pull/155))

### Fixed

- Qwen's cloud recognition stops and says the network can't keep up, instead of dropping audio
  without a word. ([#132](https://github.com/ACAne0320/Tomoru/pull/132))
- An invalid proxy address in Preferences makes cloud requests and downloads fail saying so,
  instead of going without the proxy. ([#132](https://github.com/ACAne0320/Tomoru/pull/132))
- A picture engine whose model or API was deleted, or that reads no pictures, stays chosen and
  says to choose another, instead of switching to the cloud on its own.
  ([#132](https://github.com/ACAne0320/Tomoru/pull/132))
- Moving the models folder copies only across drives; any other error stops the move instead of
  starting a copy. ([#132](https://github.com/ACAne0320/Tomoru/pull/132))
- A picture asked again after a stall goes on a new connection, and so do the pictures after it,
  instead of the stalled one. ([#132](https://github.com/ACAne0320/Tomoru/pull/132),
  [#142](https://github.com/ACAne0320/Tomoru/pull/142))

## 0.2.2

Subtitles that take two lines wrap them about the same length, as a film's do, and the notice over
them tells at a glance what Tomoru is doing. Tomoru uses less of the processor, idle or listening,
and the subtitles stay together as they are dragged.

### Improved

- A subtitle that takes two lines wraps them about the same length, rather than a full line and a
  word or two alone under it. ([#96](https://github.com/ACAne0320/Tomoru/pull/96))
- The notice over the subtitles tells at a glance what Tomoru does, by a small mark beside a word
  or two: her eyes when she is ready, dots while she gets ready, bars that move with what she
  hears, a pause. It floats on its own, in the toolbar's glass, above the toolbar while that shows.
  With Reduce Motion on, the mark holds still. Stopping translating is called pausing everywhere:
  the buttons, the menu bar icon's menu, the shortcut and the guide say Pause.
  ([#78](https://github.com/ACAne0320/Tomoru/pull/78))
- Idle, Tomoru takes no measurable processor time, where it took about 1% of a core even with the
  mouse moving over other apps; listening to silence, under half a percent instead of 1 to 2.5%.
  ([#92](https://github.com/ACAne0320/Tomoru/pull/92),
  [#93](https://github.com/ACAne0320/Tomoru/pull/93),
  [#94](https://github.com/ACAne0320/Tomoru/pull/94))

### Fixed

- Dragged quickly, the subtitles move with their box instead of springing after it, and the box
  keeps its glass closer. ([#98](https://github.com/ACAne0320/Tomoru/pull/98))
- With Apple speech recognition, the sentence after a pause keeps its first words.
  ([#71](https://github.com/ACAne0320/Tomoru/pull/71))
- Pressing the picture shortcut again starts a new selection when the last one shows nothing,
  instead of doing nothing until Tomoru restarts. ([#72](https://github.com/ACAne0320/Tomoru/pull/72))
- Save dialogs open over Settings and name the file's type; the first-run guide's focus ring and
  swap button draw right; a history session starts at its first line.
  ([#74](https://github.com/ACAne0320/Tomoru/pull/74))
- On Linux, the serif subtitle font draws in serif. ([#95](https://github.com/ACAne0320/Tomoru/pull/95))
- On Linux, the toolbar's languages line up with the scene's name.
  ([#100](https://github.com/ACAne0320/Tomoru/pull/100))

## 0.2.1

The subtitle history exports: a session as text, for meeting notes or a summary, or as SRT
subtitles to lay over a recording of it. On a Mac, the subtitles show over a video in full screen.

### New

- History › Export: a session as text, each line with its time and translation; as SRT subtitles,
  timed by when each line was said; or copied, ready to paste.
  ([#67](https://github.com/ACAne0320/Tomoru/issues/67) by @yihanglee-cn, [#69](https://github.com/ACAne0320/Tomoru/pull/69))

### Fixed

- On macOS, the subtitles show over a video in full screen, not on the desktop behind it.
  ([#65](https://github.com/ACAne0320/Tomoru/pull/65) by @7Mrlan)
- A picture translation API tested while it was briefly down (502–504) is no longer taken as one
  that reads no pictures. ([#66](https://github.com/ACAne0320/Tomoru/pull/66))

## 0.2.0

Tomoru runs on Linux: subtitles for what the computer plays, and selecting part of the screen to
translate, on Linux x64 with GNOME or KDE, Ubuntu 22.04 or a distribution as new. With SenseVoice
or Qwen3-ASR, the language spoken can be Auto-detect, for a stream or an interview that changes
language. Subtitles can also take any font installed, and how faint their text, box and earlier
lines are is up to you.

On Linux, the tray icon needs `libayatana-appindicator3`, and on GNOME the AppIndicator extension
(Ubuntu ships it). Outside GNOME, the subtitles stay over other windows with `libgtk-layer-shell0`,
which the Debian package installs. Linux hears all system sound, not one app alone yet; on Wayland,
selecting part of the screen asks once for permission to take screenshots.

### New

- Linux x64: hearing the default output, subtitles over other windows and fullscreen video, the
  tray's menu and panel, the shortcuts, and selecting part of the screen to translate.
  ([#50](https://github.com/ACAne0320/Tomoru/pull/50), [#52](https://github.com/ACAne0320/Tomoru/pull/52), [#58](https://github.com/ACAne0320/Tomoru/pull/58), [#59](https://github.com/ACAne0320/Tomoru/pull/59))
- The language spoken can be Auto-detect with SenseVoice and Qwen3-ASR: each line is translated from
  the language it was said in, as when a streamer goes from Chinese to Korean to English. A line
  already in the language translated into shows once, in the translation's style.
  ([#56](https://github.com/ACAne0320/Tomoru/issues/56) by @Miser117, [#61](https://github.com/ACAne0320/Tomoru/pull/61))
- Subtitle style › Font › More fonts…: any font installed, found by name, each previewed in the
  subtitles' language. ([#47](https://github.com/ACAne0320/Tomoru/pull/47))
- Subtitle style has sliders for the opacity of the text, of the box, and of earlier lines.
  ([#51](https://github.com/ACAne0320/Tomoru/pull/51))
- About lists the works Tomoru is built on, with links, and opens the third-party licenses.
  ([#49](https://github.com/ACAne0320/Tomoru/pull/49))

### Improved

- With Qwen3-ASR, a line said in another language than the one chosen, as an interpreter's or a
  player's in an interview, is written as said, not translated into the chosen language or dropped.
  ([#57](https://github.com/ACAne0320/Tomoru/pull/57))
- Names in the General scene's glossary are kept for translation, and no longer told to
  recognition, where they turned heard words of every video into those names.
  ([#54](https://github.com/ACAne0320/Tomoru/pull/54))

### Fixed

- With Qwen3-ASR, a crowd or music no longer turns into subtitles of its own, such as one word
  repeated hundreds of times. ([#54](https://github.com/ACAne0320/Tomoru/pull/54))
- On macOS, opening Tomoru again while it runs opens Settings, the way in when the menu bar icon
  is hidden behind the notch. ([#46](https://github.com/ACAne0320/Tomoru/pull/46))

## 0.1.10

Japanese in the subtitles reads as Japanese: its kanji take their Japanese forms, also on a
Mac or PC set to Chinese. On Windows, subtitles can go onto a screen of another scale. Clicks next
to the subtitles reach the video under them, and turning on Screen Recording on a Mac takes a drag.

### Improved

- Turning on Screen Recording after declining it: Open System Settings also shows Tomoru in a panel
  under System Settings, to drag into the list. ([#43](https://github.com/ACAne0320/Tomoru/pull/43))
- The subtitles take clicks only on themselves and their toolbar. A click next to them, right after
  the pointer leaves them, goes to the video or app under them, and the lock of locked subtitles
  answers the first click. ([#44](https://github.com/ACAne0320/Tomoru/pull/44))

### Fixed

- Japanese originals showed their kanji in Chinese forms, as 今 with a dot for its stroke, when the
  app or the system was in Chinese. Each line now takes its language's forms, the original and the
  translation alike. ([#42](https://github.com/ACAne0320/Tomoru/pull/42))
- On Windows, with screens of different scales, the subtitles could not be dragged onto the other
  screen, and a screen changed to another scale put them half on the main one.
  ([#41](https://github.com/ACAne0320/Tomoru/pull/41))

## 0.1.9

Teams calls on Windows now produce subtitles with **All system sound** selected. The call must
play through the Windows default playback device; selecting Teams alone still cannot capture
its call audio on affected systems.

### Fixed

- On Windows, all system audio captures the default playback device, including Teams call
  audio, and reconnects when the default output changes. Apps routed to other outputs are
  not captured in this mode. Selected-app capture still uses process loopback.
  ([#28](https://github.com/ACAne0320/Tomoru/issues/28) by @atiati123, [#37](https://github.com/ACAne0320/Tomoru/pull/37))

## 0.1.8

Locked subtitles can be unlocked right where they are, and subtitles can go onto another screen.
Settings no longer keeps the processor busy while it is open, and stopping frees the memory of the
models on your device.

### New

- Locked subtitles show a lock when the pointer rests on them: click it to unlock them. Clicks on
  the rest of the subtitles still go through to what is under them, and the lock goes again after
  a few seconds of a still pointer. ([#35](https://github.com/ACAne0320/Tomoru/pull/35))
- Subtitles can be dragged onto another screen, and stay there after relaunching. When that screen
  is unplugged, they go to the main one, and come back when it is plugged in again.
  ([#32](https://github.com/ACAne0320/Tomoru/pull/32))

### Improved

- Stopping or pausing frees the models on your device, which held gigabytes of memory until
  Tomoru quit. Starting again loads them in a few seconds.
  ([#30](https://github.com/ACAne0320/Tomoru/pull/30))

### Fixed

- Settings › Home kept the processor busy (25–35% while idle) as long as it was open.
  ([#30](https://github.com/ACAne0320/Tomoru/pull/30))
- After plugging a screen in or out, or changing its resolution, the subtitles stayed where they
  were until Tomoru was relaunched. ([#32](https://github.com/ACAne0320/Tomoru/pull/32))

## 0.1.7

Subtitles can show the original alone, for streams in a language you already understand: nothing
is translated then. Scenes and History keep their details in sight in a narrow window.

### New

- Subtitle style › Show › Original only: the subtitles show what is said, and nothing is
  translated. No request goes out and no translation model loads, so it starts even with no
  translation engine set up. Home, the menu bar panel and the subtitles say "Start subtitles"
  and "Showing subtitles" then, not translating. ([#24](https://github.com/ACAne0320/Tomoru/issues/24) by @N0rth-W1nd,
  [#25](https://github.com/ACAne0320/Tomoru/pull/25))

### Improved

- History lists sessions of the original only by the language spoken, and writes the names right
  in them without translating. Statistics count their lines as heard, not translated.
  ([#25](https://github.com/ACAne0320/Tomoru/pull/25))
- Starting subtitles no longer stops a picture being translated on your device.
  ([#25](https://github.com/ACAne0320/Tomoru/pull/25))
- A session stopped by an error says "Stopped", not "Translation stopped".
  ([#25](https://github.com/ACAne0320/Tomoru/pull/25))

### Fixed

- In a narrow window, Scenes and History put a scene's or a session's details under the list, out
  of sight. They stay side by side now. ([#26](https://github.com/ACAne0320/Tomoru/pull/26))

## 0.1.6

Index-Translate's cloud works again. Its service changed on November 10, and since then every
cloud translation in Tomoru 0.1.5 and earlier failed, subtitles and pictures alike. Pictures can
go to the cloud's 9B and 2B now too.

### Improved

- The cloud's 9B and 2B translate pictures too: choose one in Speech & translation › Picture
  translation. That menu lists its engines under Cloud and On device, so the cloud's 9B and the
  one on your device are told apart. ([#21](https://github.com/ACAne0320/Tomoru/pull/21))

### Fixed

- Translating with Index-Translate in the cloud failed with "400 Bad Request" since the service
  changed on November 10: Tomoru sent it a setting it now refuses.
  ([#21](https://github.com/ACAne0320/Tomoru/pull/21))
- A picture sent to the cloud no longer fails when the service is slow to start: it waits up to a
  minute for the first words, where it gave up after 20 s.
  ([#21](https://github.com/ACAne0320/Tomoru/pull/21))

## 0.1.5

Feedback can start in the app now: a problem or an idea, handed to an AI agent that turns it into
an issue with you, or to GitHub's form. An error on Home or the panel comes with the button that
fixes it.

### New

- Settings › About › Feedback & ideas: choose Problem or Idea and say what happened or what you'd
  like. Copy for an AI agent, paste it into one such as Claude Code or Codex, and it goes through
  the logs with you (for a problem) or shapes the idea, looks for the same issue, and opens it
  once you say yes; or open GitHub's form, started with what you wrote. What is copied shows
  first, and has no API keys, subtitles or recordings. ([#14](https://github.com/ACAne0320/Tomoru/pull/14), [#15](https://github.com/ACAne0320/Tomoru/pull/15), [#16](https://github.com/ACAne0320/Tomoru/pull/16))

### Improved

- An error on Home and on the menu bar panel has the button that fixes it: Speech & translation,
  System Settings, or Try again. ([#8](https://github.com/ACAne0320/Tomoru/pull/8))
- Home swaps the languages from between them and names the sound picker "Sound from", as the panel
  does. ([#13](https://github.com/ACAne0320/Tomoru/pull/13))
- A guide step taller than its room fades at its foot, so it reads as going on. ([#13](https://github.com/ACAne0320/Tomoru/pull/13))

### Fixed

- The panel's numbers keep their unit and plural ("1 line"), and are no longer cut in English,
  Japanese and Korean once they reach two digits. ([#13](https://github.com/ACAne0320/Tomoru/pull/13))
- A recognition engine ended by the system says it quit, not "signal: killed". ([#13](https://github.com/ACAne0320/Tomoru/pull/13))
- The guide no longer says in English and Korean that an on-device model downloads by itself: it
  downloads once chosen. ([#8](https://github.com/ACAne0320/Tomoru/pull/8))

## 0.1.4

Hy-MT2 joins Index-Translate, on your device and on Tencent Cloud, and Speech & translation is
redesigned around model families, with more sizes to choose from. Pictures get an engine of their
own, the models a folder of your choosing. A line that isn't translated now says why, and
recognition that falls behind stops instead of freezing.

### New

- Hy-MT2, Tencent's translation model: 1.8B and 7B download to translate on your device; on
  Tencent Cloud it translates with your TokenHub API key (Plus, Pro or Lite); and an API of yours
  can be prompted as Hy-MT2 (Add API › Prompt). It reads no pictures, so it isn't offered for
  picture translation. ([#5](https://github.com/ACAne0320/Tomoru/issues/5) by @Hao4Wang, [#7](https://github.com/ACAne0320/Tomoru/pull/7))
- Index-Translate in the cloud, free from the bilibili team, comes in 9B and 2B too. In our tests
  both translated closer to the human subtitles than 35B, and sooner; 35B stays the default, and
  the one that translates pictures. ([968ccda](https://github.com/ACAne0320/Tomoru/commit/968ccda))
- Qwen3-ASR 0.6B, for GPUs without the memory of the 1.7B: about 2 GB, a little quicker, as
  accurate but in Korean. ([968ccda](https://github.com/ACAne0320/Tomoru/commit/968ccda))
- Picture translation has its own engine, in Speech & translation › Picture translation, chosen
  from the engines that read pictures: Index-Translate 35B in the cloud by default, a downloaded
  on-device model, or an API of yours. Testing an API says whether it reads pictures, and one
  that can't isn't offered. A picture still goes only to the engine you chose.
  ([dd36f5e](https://github.com/ACAne0320/Tomoru/commit/dd36f5e),
  [60f4cd2](https://github.com/ACAne0320/Tomoru/commit/60f4cd2))
- The on-device models can live in a folder you choose, on another drive if the system one is
  full: Speech & translation › Model folder › Change… moves them into a "Tomoru Models" folder
  there. ([#5](https://github.com/ACAne0320/Tomoru/issues/5) by @Hao4Wang,
  [dd36f5e](https://github.com/ACAne0320/Tomoru/commit/dd36f5e))

### Improved

- Speech & translation is redesigned: each model family is listed once, on device and in the
  cloud together, with its sizes or its setup beside the list. Download only downloads; a model
  is used by its radio or Use once it is in. Each size says whether it is the quicker or the more
  accurate one, and whether this computer runs it. Each model links to where it is from. A cloud
  service asks for its API key first, with its model and address folded away.
  ([968ccda](https://github.com/ACAne0320/Tomoru/commit/968ccda))
- The settings, the menu bar panel and the first-run guide share one tightened design, in light
  and dark. Home, Scenes, History, Statistics and About are laid out alike; a session on Home
  opens in History; lists never wrap a line; Subtitle style lines its two cards up row for row;
  the lines-by-day chart fills a maximized window. English labels use sentence case.
  ([dd36f5e](https://github.com/ACAne0320/Tomoru/commit/dd36f5e),
  [e51858f](https://github.com/ACAne0320/Tomoru/commit/e51858f),
  [9c0d150](https://github.com/ACAne0320/Tomoru/commit/9c0d150),
  [9075a60](https://github.com/ACAne0320/Tomoru/commit/9075a60),
  [d4113ab](https://github.com/ACAne0320/Tomoru/commit/d4113ab),
  [7f9a251](https://github.com/ACAne0320/Tomoru/commit/7f9a251))
- When a translation service says it gets too many requests, translate ahead pauses for a
  minute, so the lines' own translations still get through.
  ([968ccda](https://github.com/ACAne0320/Tomoru/commit/968ccda))

### Fixed

- A subtitle line without a translation says why: the key refused, the quota used up, the service
  not answering, or translating fell behind. ([553894d](https://github.com/ACAne0320/Tomoru/commit/553894d))
- When on-device recognition falls behind, translating stops and says so, instead of the
  subtitles freezing while it still says it listens. ([b1e794a](https://github.com/ACAne0320/Tomoru/commit/b1e794a))
- Long lines are no longer cut short by the translation's length limit; a translation that is cut
  ends with an ellipsis. ([8e1a9d5](https://github.com/ACAne0320/Tomoru/commit/8e1a9d5))
- Deleting the translation API in use stops translating and says so, instead of sending the next
  lines to the cloud; Undo puts it back. ([962ded7](https://github.com/ACAne0320/Tomoru/commit/962ded7))
- English messages name the Speech & Translation tab rightly, and on Windows the Locked message
  says to click the taskbar icon. ([86a8e30](https://github.com/ACAne0320/Tomoru/commit/86a8e30))

## 0.1.3

- Deleting a scene, a session or a translation API no longer asks first: Undo in the message that
  follows brings it back. Deleting a downloaded model asks by its button, and, when the model is in
  use, says what takes over. ([#2](https://github.com/ACAne0320/Tomoru/pull/2))
- A dialog closed with Esc or a click outside asks before throwing away what you typed.
  ([#2](https://github.com/ACAne0320/Tomoru/pull/2))
- The on-device speech recognition models say where they run: SenseVoice on the CPU, no GPU
  needed; Qwen3-ASR on the GPU, with the memory it needs. ([#2](https://github.com/ACAne0320/Tomoru/pull/2))

## 0.1.2

- The app's icon is redrawn as Tomoru behind a glowing paper lantern. ([3485da8](https://github.com/ACAne0320/Tomoru/commit/3485da8))
- A picture Index-Translate's cloud doesn't start answering within 10 seconds is asked again on
  a new connection, instead of failing after a minute and failing again on retry. ([ce1b8b3](https://github.com/ACAne0320/Tomoru/commit/ce1b8b3))
- The website is translated into Traditional Chinese, English, Japanese and Korean, with
  localized example subtitles and an on-page language switcher. ([7e56878](https://github.com/ACAne0320/Tomoru/commit/7e56878))

## 0.1.1

- Subtitles start immersive, the text alone with an outline, in the Ice colors. Settings you
  saved keep their look; Reset style takes this one. ([6a25ce5](https://github.com/ACAne0320/Tomoru/commit/6a25ce5))
- Hiding the subtitles when no new ones come is now a switch: turn it off to keep the last
  subtitles on screen until you stop translating. While it is on, choose how many seconds they
  stay under it. ([f5c6ec2](https://github.com/ACAne0320/Tomoru/commit/f5c6ec2))
- When Index-Translate's cloud doesn't answer a picture, its card says so plainly instead of
  showing a raw error. ([92e35c0](https://github.com/ACAne0320/Tomoru/commit/92e35c0))

## 0.1.0

The first beta.

- Live subtitles over whatever your computer plays: the original and its translation, in any direction
  between 31 languages, Chinese, English, Japanese and Korean among them, and into Traditional
  Chinese. The languages to speak are those the recognition chosen hears: 10 with Apple's
  recognizer on macOS 26, 5 with SenseVoice, 30 with Qwen ASR. Only Chinese, English, Japanese and
  Korean have been benchmarked; the others segment by rules for languages written alike.
- On Windows 11 x64 too: from the taskbar's corner, recognizing with SenseVoice or Qwen3-ASR,
  downloaded in the first-run guide, or in the cloud, set up in Settings. Selecting a part of the screen to translate
  works there as on a Mac, and the local translation runs on any GPU (Vulkan), or on the CPU.
- Hear all of the system's sound, or one app's.
- Start and stop from anywhere with ⌥⇧T, or a shortcut you record in Settings.
- Speech recognition on your computer: with Apple's recognizer on a Mac, or with SenseVoice or
  Qwen3-ASR 1.7B, models downloaded in the first-run guide or Settings (offline; Qwen3-ASR is recommended where a GPU can
  run it); or in the cloud, with your API key: Qwen ASR on Alibaba Cloud Model Studio, which stops
  sending audio while nothing plays, or OpenAI's live transcription, or its transcription API or a
  service compatible with it, which are sent only speech. Chinese clauses show as soon as the speaker pauses.
- Translation in the cloud (Index-Translate, free), on your computer with a model downloaded from
  Settings (Index-Translate 2B or 9B, offline), or with a translation API of your own.
- Translate ahead: the gist of a sentence shows before it ends.
- Reaches the cloud through the system's proxy, as browsers do, or one set in Preferences, or
  directly; models on your computer never go through it.
- Subtitles you can move, resize and lock, in styles of your own, hidden from screen recordings if
  you like: six color schemes, or any color you pick.
- Subtitles in the order you like: the translation above the original, or under it.
- Scenes: what you watch, each with its languages, a description and a glossary of names, so a
  name comes out the same every time, and a name the recognizer mishears is corrected. The
  description goes with each line to the translator (but the on-device 2B model, which made names
  up from it), to help with titles and misheard names.
- History, if you turn it on: the subtitles of each session kept on your computer, by scene and by day,
  with the names corrected marked, each a file you can show in Finder or Explorer. A chat model of your own
  can learn a scene's names from them.
- Statistics: how long you translated, how much, and with which engines, day by day in a chart;
  the minutes a cloud recognizer was sent and the tokens a translation API took; and how long you
  wait, from the end of a sentence to its translation, step by step.
- A menu bar panel to start, switch languages, sources and scenes, and adjust the subtitles; its
  icon is Tomoru's girl, eyes open while translating.
- Light and dark, as your Mac is, or as you choose.
- Deleting asks first, and a scene, a session or an API deleted can be put back.
- Translate text on screen, such as a game's dialogue: press ⌥⇧S and select it, once you turn on
  selecting (it needs Screen Recording; only what you select is captured), or copy part of the
  screen with ⌃⇧⌘4 first, then press ⌥⇧S. The translation streams into a card by what you selected (by
  the menu bar icon for a copied picture), with the scene's names; click the picture on it to see
  it whole. Neither the picture nor its translation is kept. Pictures go
  to the translation engine you chose: an on-device model reads them itself (its download includes
  the file for it, 360 MB for 2B, 620 MB for 9B); an API of yours that can't read them hands them
  to the cloud, and the card says so.
- A first-run guide that has you try it for real, on a video or on sentences your Mac says aloud,
  and checks that hearing, recognition and translation all work.
- Smoother subtitles: outlines and shadows drawn on the GPU, and a translation that replaces its
  draft fades in.
- Hovered or moved, the subtitles and their toolbar sit on clear Liquid Glass, what plays showing
  through.
- In English, Simplified and Traditional Chinese, Japanese and Korean.
