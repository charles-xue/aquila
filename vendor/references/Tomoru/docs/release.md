# Releasing

[中文](release_zh.md)

How to build a release of Tomoru for macOS, Windows 10 and 11 (x64 and arm64) and Linux (x64 and arm64)
and publish it, so that installed apps update to it.

For local contributor builds, use the [development signing instructions](development.md#tools-and-running).
The certificate and update key below are for official releases.

## Once

- **Signing certificate**: "Tomoru Self-Signed" in the login keychain, with a backup (the `.p12`
  and its password) kept outside the repository. Every release must be
  signed with the same certificate: macOS keys the System Audio Recording permission to it, so
  another certificate would ask users for the permission again.
- **Update key**: `mygo-update.key`, made with `go tool mygo keygen` and kept outside the
  repository (the commands below assume `~/.config/tomoru/update-keys/`). Installed apps take only
  updates signed with it, so keep a copy in a password manager: losing it
  strands every installed app. Its public half is `updates.publicKey` in `app/mygo.json`.
- **GitHub secrets**, which the release workflow (`.github/workflows/release.yml`) signs with:

  ```sh
  base64 -i tomoru-signing.p12 | gh secret set MACOS_CERTIFICATE
  gh secret set MACOS_CERTIFICATE_PASSWORD   # the password of the .p12
  gh secret set MYGO_UPDATER_PRIVATE_KEY < ~/.config/tomoru/update-keys/mygo-update.key
  ```
- **ModelScope token**: an access token of the ModelScope account `ACAne0320`, for the
  [NeMo-Speech.cpp mirror](#nemo-speechcpp-mirror):
  `gh secret set MODELSCOPE_API_TOKEN`.

## Each release

1. Test `main` on each platform before setting the version: the pull requests since the last
   release that say a platform is left, on that platform, and what the release changes as a user
   meets it. Fix what you find first. The tag comes after this, so that a problem found now does
   not cost a version.
2. Set the version in `app/mygo.json`, and rename `## Unreleased` in `app/CHANGELOG.md` to it
   (`## 0.1.1`). That section is the release's notes, on GitHub and in the app's update window:
   a few sentences on what the release brings, then its items under `### New`, `### Improved`
   and `### Fixed`, those it has. Each pull request a user would notice adds its item under
   `## Unreleased` as it merges, starting that section when there is none, so here you write
   the sentences on top and check the items against the pull requests since the last release.
   Write each item as a change from the last release. A pull request that changes something not
   released yet, such as a new feature, rewrites that item to say how it works now and adds its
   link there, instead of adding an item. When users must do something to get a change, the item
   says what and where: a feature that is off by default says where to turn it on.
   End each item with a link to the issue it answers, then to its pull request, or to its
   commits when it had none, and name with `@` who opened the issue and who made the change,
   unless that is the maintainer:
   `([#169](https://github.com/ACAne0320/Tomoru/issues/169) by @Axianixx,
   [#170](https://github.com/ACAne0320/Tomoru/pull/170))`. A pull request's author and the issues
   it closes: `gh pr view 170 --json author,closingIssuesReferences`. Each person named gets a
   line on the website's [contributors page](../site/README.md#contributors): what they did, in
   one short sentence, in `site/locales/contributors/` in every language; the site's build stops
   when one is missing. Run `node site/build.mjs` and commit the README lines it rewrites, which
   add the new people to the banner.
3. Commit to `main`, and wait for Checks and Tests to pass.
4. Push the version's tag:

   ```sh
   git tag v0.1.1
   git push origin v0.1.1
   ```

   The Release workflow checks that the tag is the version and that the changelog has its
   section, creates a draft release with that section as its notes (each wrapped item joined into
   one line, since GitHub breaks release notes where their lines break), followed by the
   installers' links (on GitHub, and the website's for mainland China) and New contributors:
   who the section credits for a pull request or commits, and who for an issue, that no earlier
   section credits for that kind. Then it builds on macOS, on
   Windows x64 and arm64 (MSYS2) and on Linux x64 (Ubuntu 22.04) and arm64 (Ubuntu 24.04), all at once: `scripts/setup.sh`, the license release check, then
   `go tool mygo build`, which signs the apps and their updates, and uploads its installers and
   updates to the draft. A last job merges the builds' `SHA256SUMS` and uploads it, the install
   scripts and the update manifests. It takes about 7 minutes. A tag with a hyphen (`v0.2.0-beta.1`) makes a prerelease. "Re-run failed jobs" builds a
   failed platform again into the same draft, and merges the checksums again.
5. Try the draft's files before publishing. On a Mac, `tomoru-<version>-arm64.dmg`: first-run
   permissions, real audio with Apple and local ASR, language and scene changes, shortcuts,
   subtitle placement, history after a slow translation, settings after relaunch, and quitting
   during active work. On Windows 11 x64, `tomoru-setup-<version>-amd64.exe`: the guide from the
   start, all sound and one app's, the tray's panel, the shortcuts, selecting a part of the screen,
   a local translation model, and quitting while translating. On Linux x64, on GNOME and on KDE,
   the install by `install.sh` and `tomoru_<version>_amd64.deb`: the guide from the start, all
   sound, the tray's menu and its panel, the shortcuts, selecting a part of the screen, a local
   translation model, and quitting while translating. On Linux arm64, an arm64 machine or VM: the
   install by `install.sh` and `tomoru_<version>_arm64.deb`, the guide from the start and subtitles
   from all sound. Windows arm64 has no test machine: its installer is published as the workflow
   builds it. Check that each finds its bundled engines and libraries and carry their [license texts and notices](third-party-licenses.md) in
   `licenses/`: the license check looks at the resources before packaging, not at the package.
6. Publish the draft on GitHub only once every platform above passed. When a platform's machine is
   not at hand, wait for it: what is published reaches installed apps within a day. Installed
   apps check soon after they launch, then once a day, and find it then. Within half an hour the
   website copies its installers to R2 and its download buttons give them
   ([site/README.md](../site/README.md)).

## Building by hand

Without the workflow, each platform builds where `gh` is signed in and the update key is in
`~/.config/tomoru/update-keys/`; `go tool mygo build -upload` uploads to the draft release of the
version, creating it if there is none. On a Mac, with the certificate in the login keychain:

```sh
scripts/setup.sh
scripts/package-licenses.sh --release-check darwin-arm64
cd app
MYGO_UPDATER_PRIVATE_KEY="$(cat ~/.config/tomoru/update-keys/mygo-update.key)" go tool mygo build -upload
```

On Windows 11, in MSYS2's MINGW64 shell (CLANGARM64 on arm64) with the tools the
[development guide](development.md#windows) lists and `diffutils` (`pacman -S diffutils`); MyGo downloads NSIS for the installer the first
time:

```sh
export PATH="$PATH:/c/Program Files/Go/bin"
scripts/setup.sh
scripts/package-licenses.sh --release-check windows-amd64   # or windows-arm64
cd app
MYGO_UPDATER_PRIVATE_KEY="$(cat ~/.config/tomoru/update-keys/mygo-update.key)" go tool mygo build -upload
```

On Linux x64, on Ubuntu 22.04 so that the build runs there and on anything newer (on arm64, Ubuntu
24.04, which llama.cpp's arm64 build needs), with the tools
the [development guide](development.md#tools-and-running) lists:

```sh
scripts/setup.sh
scripts/package-licenses.sh --release-check linux-amd64     # or linux-arm64
cd app
MYGO_UPDATER_PRIVATE_KEY="$(cat ~/.config/tomoru/update-keys/mygo-update.key)" go tool mygo build -upload
```

`build/darwin-arm64/` then holds the app, the disk image, the update archive, deltas from earlier
versions, `update-darwin-arm64.json` and `install.sh`; `build/windows-<arch>/` holds `Tomoru.exe`
with `bin/`, `vad/` and `licenses/` beside it, and the installer; `build/linux-<arch>/` holds `tomoru`
with the same beside it, its `tar.gz`, which `install.sh` and the updater install, and the Debian
package. The Windows app is not signed: SmartScreen warns on its first launch ("More info", then
"Run anyway").

## What users do the first time

The app is signed, but not notarized: macOS stops it on its first launch. Say on the download page:

> Open Tomoru. When macOS says it can't verify it, open System Settings › Privacy & Security, and
> click "Open Anyway" next to Tomoru.

Nothing stops the app on Linux. Its Debian package doesn't update itself: say that the install by
`install.sh` does.

Updates need nothing of the user: the updater checks their signature, and the app keeps its
permissions, as it keeps its certificate.

## NeMo-Speech.cpp mirror

The [ModelScope mirror](https://modelscope.cn/models/ACAne0320/NeMo-Speech.cpp) holds the
releases of [NeMo-Speech.cpp](https://github.com/NVIDIA/NeMo-Speech.cpp), for people who cannot
reach GitHub quickly. `.github/workflows/mirror-nemo-speech.yml` keeps the mirror up to
date: once a day it uploads every release that is missing there, except the CUDA builds, after
checking each file against GitHub's digest (`scripts/nemo-speech-mirror/`). To mirror a release
at once, run the workflow by hand: `gh workflow run mirror-nemo-speech.yml -f tag=v0.3.0`.
Moving the app to a new NeMo-Speech.cpp version is a change of its own: the mirror only makes
the files available.
