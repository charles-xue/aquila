# Development and validation

[中文](development_zh.md)

The repository holds five Go modules, `app`, `engine/asr`, `engine/shared`, `engine/windows` and
`engine/linux`, and the `engine/mac` Swift package. Read the [architecture](architecture.md) first for who owns what; the
product's and UI's rules are in the [design system](design-system.md).

## Tools and running

### macOS

Desktop development needs Apple silicon, macOS 26, Go 1.27.3 (as the `go.mod` files say) and
Xcode 26 or its Command Line Tools (`xcode-select --install`, Swift 6.2 or later). Downloading Go dependencies and preparing the bundled resources for
the first time needs a network connection.

From the repository root:

```sh
scripts/setup.sh              # once, and again after changing engine/
cd app
go tool mygo dev              # rebuilds and restarts the app as you edit
go test ./...
go tool mygo build -sign -    # a local package in app/build/darwin-arm64/
```

`scripts/setup.sh` builds the engine and tomoru-asr and fetches the voice detector and
llama-server into `app/resources/<os>-<arch>/`. `go tool mygo dev` watches that directory too, so
running it, or only `scripts/build-engine-mac.sh`, while the app runs restarts the app with the new
engine. The development app is `Tomoru Dev` (`dev.acane.tomoru.dev`): it asks for permissions and
keeps its settings apart from an installed Tomoru. `go run . --guide` runs the first-run guide
again. `go tool mygo dev -background` starts it, and again after each rebuild, without bringing it
to the front, so the editor keeps the focus as you save.

`-sign -` signs the app ad hoc for local testing and writes the package to
`app/build/darwin-arm64/`. It overrides `macos.signingIdentity` for this command, so contributors
do not need the release certificate or a change to `app/mygo.json`. `go tool mygo dev` also uses
ad-hoc signing by default. To keep a stable identity for local permission testing, pass your own
certificate with `-sign "Your certificate name"`; see MyGo's [build flags](https://github.com/egoist/mygo/blob/main/docs/cli.md#mygo-build).
Official releases use the existing certificate and update key, as described in the
[release guide](release.md).

### Windows

Needs Windows 11, Go 1.27.3 or later and [MSYS2](https://www.msys2.org) with its MinGW-w64
compiler: on x64 `pacman -S mingw-w64-x86_64-gcc unzip` and MSYS2's MINGW64 shell, on arm64
`pacman -S mingw-w64-clang-aarch64-clang unzip` and its CLANGARM64 shell. Run these in that shell:

```sh
export PATH="$PATH:/c/Program Files/Go/bin"   # MSYS2 doesn't see Go by itself
scripts/setup.sh                              # the engine, local recognition, voice detector and llama-server
cd app
go tool mygo dev                              # run it; it rebuilds and restarts as you edit
go test ./...                                 # test it
go tool mygo build                            # package it into app/build/windows-amd64/ (or windows-arm64/)
```

The modules of the engine and tomoru-asr load the sherpa-onnx libraries from beside them, so their
tests need those on the `PATH`:

```sh
export PATH="$PATH:/c/Program Files/Go/bin:$PWD/app/resources/windows-amd64/bin"
(cd engine/asr && go test ./...)
(cd engine/shared && go test ./...)
scripts/check.sh go && scripts/test.sh go     # MSYS2's MinGW-w64 is the compiler they ask for
pacman -S diffutils                            # once, for package-licenses.sh --release-check
```

It can be cross-compiled on a Mac as well, with mingw-w64 (`brew install mingw-w64`; the engine
and tomoru-asr call sherpa-onnx through cgo), and for arm64 with
[llvm-mingw](https://github.com/mstorsjo/llvm-mingw)'s `aarch64-w64-mingw32-clang` on the `PATH`:

```sh
scripts/setup.sh windows-amd64   # or windows-arm64: tomoru-engine.exe, tomoru-asr.exe, the voice detector, llama-server
cd app && go tool mygo build -platform windows/amd64   # or windows/arm64
```

The output is in `app/build/windows-<arch>/` (`Tomoru.exe` with `bin/`, `vad/` and `licenses/`
beside it), and an installer, `tomoru-setup-<version>-<arch>.exe`: on Windows MyGo downloads NSIS
for it the first time; on a Mac it needs NSIS installed (`brew install makensis`). The supported
Windows platforms are Windows 10 and 11, x64 and arm64; only Windows 11 is tested. All system audio uses endpoint loopback on the
default playback device and reconnects when that device changes. Apps routed to other outputs are not
heard in this mode. A selected app still uses process loopback; communication audio may be
missing there, so use all system audio with the app playing to the default output.
The process-loopback API is documented for
[Windows build 20348 or later](https://learn.microsoft.com/en-us/windows/win32/api/audioclientactivationparams/ns-audioclientactivationparams-audioclient_activation_params),
so on Windows 10 a selected app may not be heard; all system audio does not use it.

### Linux

The supported Linux platforms are x64, Ubuntu 22.04 or a distribution as new, and arm64, Ubuntu
24.04 or a distribution as new (llama.cpp's arm64 build needs it), with GNOME or KDE and
PipeWire or PulseAudio. It hears all system sound, which is what the default output plays, not
one app alone. Its engine and tomoru-asr are built on Linux of the same architecture, which needs Go 1.27.3 or later,
a C compiler, pkg-config, libpulse's and GTK 3's headers and patchelf; running the app needs
`libayatana-appindicator3-1` for its tray icon, and outside GNOME `libgtk-layer-shell0` for the
subtitles to stay over other windows under Wayland (on GNOME its windows go through XWayland):

```sh
sudo apt install build-essential pkg-config libpulse-dev libgtk-3-dev patchelf libayatana-appindicator3-1 libgtk-layer-shell0
scripts/setup.sh                 # linux-amd64 or linux-arm64: tomoru-engine, tomoru-asr, the voice detector, llama-server
cd app
go tool mygo dev                 # run it; it rebuilds and restarts as you edit
go test ./...                    # test it
go tool mygo build               # package it into app/build/linux-amd64/ (or linux-arm64/)
```

The output is in `app/build/linux-<arch>/`: `tomoru` with `bin/`, `vad/` and `licenses/` beside it,
a Debian package and a `tar.gz` with `install.sh`. On Linux the tray icon's click opens its menu,
whose first item shows the panel.

The build scripts put programs in `app/resources/<os>-<arch>/bin/`. Models users download go in
the user data directory, or a "Tomoru Models" folder in a folder they choose in Settings, which moves them there; unit tests
don't need them. The directories and the protocol are in the
[architecture](architecture.md) and the [engine protocol](engine-protocol.md).

## Checks and tests

From the repository root:

```sh
scripts/check.sh            # static checks: no tests, no builds
scripts/test.sh             # tests
scripts/test.sh --race      # with Go's race detector
```

Each takes the parts to run; with none it runs all this platform can (`ui` and `swift` need macOS
26 and Xcode 26):

| | Part | What it runs |
|---|---|---|
| `check.sh` | `go` | The license inventory, `gofmt`; `go vet`, the linters of `.golangci.yml` and functions nothing reaches (`deadcode`; C reaches those named in `//export`) of the app for macOS, Windows and Linux and of the engines for this platform and Windows (mingw-w64 needed: `brew install mingw-w64`, `apt install gcc-mingw-w64-x86-64`), the Linux engine on Linux only (`apt install libpulse-dev libgtk-3-dev`); the app's layering, platform and design rules; no new comments, each file held to its count in `app/comments.txt` (`app/comments_test.go`, `go test -count=1 comments_test.go -update-comments` in `app/` lowers it); and the text checks. The linters are pinned in the script and built the first time into `~/.cache/tomoru-tools` |
| | `text` | `app/text_test.go`: documents in pairs of the same shape, their links, paths and Go names true to the code, every UI string in use, the protocol document covering `protocol/fixtures.json`, no recordings or keys; and the catalogs' generated code up to date (`go tool mygo generate`) |
| | `swift` | A type check of the Swift engine, warnings as errors |
| `test.sh` | `go` | The tests of `app`, `engine/asr`, `engine/shared` and `engine/windows/display` but the UI's and the `core/coretest` desktop adapter, the benchmark's included |
| | `ui` | The app's UI tests |
| | `swift` | The Swift protocol checker against `protocol/fixtures.json`, and `HearerContract.swift`, which feeds synthetic PCM to the production hearer to check the silence limit and continuous timestamps without starting capture or a model |

Neither builds what is shipped: that is the release's (`go tool mygo build`, see the
[release guide](release.md)). Tests run uncached. Local ASR uses cgo, so `test.sh go` needs a C
compiler.

CI runs the same scripts, in the Checks and Tests workflows, on pushes to `main` and on pull
requests. A job runs only when a path it looks at changed (`.github/paths.yml`), so a change to
docs alone runs only the text checks; a skipped job counts as passing. Go runs on Linux, its tests
in the `Pacific/Chatham` time zone; the UI and Swift on `macos-26`
([image list](https://github.com/actions/runner-images/blob/main/README.md)). The Titles workflow
checks pull request titles and pushed commits with `scripts/commit-title.sh`, and that a `feat` or
`fix` in `app/` or `engine/` adds its item to `app/CHANGELOG.md` or carries the `no-changelog` label.

To test only what you changed:

```sh
cd app
go test ./internal/live ./internal/core
go test ./internal/ui/settings
cd ../engine/asr
go test ./...
```

If your environment forbids listening on loopback, tests using `httptest` need one that allows
local ports. Tests use only local fake servers and need no external API by default.

## Validation tiers

| Tier | What it covers | When |
| --- | --- | --- |
| Tests of affected packages | Current behavior, failure and cancellation paths | Every change |
| `check.sh` | Formatting, vet and lint for macOS, Windows and Linux, unused code, comments, package and platform boundaries, design rules, documents and catalogs, licenses, the Swift engine's types | Every code change; CI |
| `test.sh --race` | Domain rules, persistence, child processes, concurrency, the protocol implementations, the UI, the Swift contracts | Every code change; CI; the release gate |
| Real audio and desktop acceptance | Permissions, real audio, shortcuts, subtitles across screens, quitting, packaged resources | Before a release, and when platform behavior changes |
| A real Windows 11 x64 machine | `scripts/check.sh go` and `scripts/test.sh go` in MSYS2 (or test binaries cross-compiled with `GOOS=windows GOARCH=amd64 go test -c`, run in the package directory), the whole guide, capture, screen selection, the tray | Changes to Windows's own code (`engine/windows`, `capture`, `shell`); before a release, what changed since the last one |
| A real Linux x64 desktop | `scripts/check.sh go` and `scripts/test.sh go`, the whole guide, capture, screen selection, the tray's menu and panel, the shortcuts, on GNOME and on KDE: Wayland and X11 differ in permissions, shortcuts and where windows go | Changes to Linux's own code (`engine/linux`, `shell`); before a release, what changed since the last one |
| Optional real benchmark | Quality and latency with given audio, models or cloud services | Changes to recognition, segmenting or translation quality |

Other changes are tested on the platform they were made on, and the pull request says which
platforms are left; the release tests those on the others.

The benchmark's inputs, options and scoring are in the [benchmark guide](../bench/README.md).
Variables such as `TOMORU_E2E` turn on real end-to-end tests, and `TOMORU_DOWNLOAD` the download
tests; ordinary checks leave them unset, so nothing downloads or calls the cloud. UI galleries
write screenshots with `TOMORU_GALLERY`, to review layouts by eye.

`live`'s `TestEndToEnd` runs the real engine and translator while a recording plays out loud, so
the terminal needs System Audio Recording (or Screen Recording):

| Variable | What it does |
| --- | --- |
| `TOMORU_E2E` | The recording and its language, `ja:/path/to/ja.wav`; unset, the test skips |
| `TOMORU_E2E_LOCAL` | A local model's file translates instead of the cloud |
| `TOMORU_E2E_ASR` | A recognition model's directory: tomoru-asr recognizes instead of the engine |
| `TOMORU_E2E_CLOUD` | A Qwen cloud model recognizes, with `DASHSCOPE_API_KEY` and `DASHSCOPE_API_HOST` |

`segment`'s `TestLive` runs the segmenter on the real engine while a recording plays out loud,
and logs each sentence with how long after the speaker's pause it came. `TOMORU_LIVE` names the
recording and its language, `zh:/path/to/zh.wav`; `TOMORU_LIVE_VOICE=0` segments without the
engine's voice activity.

## Where changes go

- UI controls edit copies; persisting, updating the glossary and switching sessions belong in app
  commands. A new menu needs a test that its callback still commits after its frame has ended.
- A new background task must say who cancels it, when it is waited for, and how stale results
  are rejected. A new child process needs a test that it exits when it stops responding.
- A new consumer of sentence records subscribes to `OnLine`; it must not guess completion from the
  ten-line display snapshot.
- Don't open up a whole upper layer in the layering rules to make a test pass.
- When only the wording differs on screen by platform, use `shared.MacOr`.

Releasing and signing are in the [release guide](release.md). How to contribute is in
[CONTRIBUTING](../CONTRIBUTING.md).
