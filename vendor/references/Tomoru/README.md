<p align="center">
  <img src=".github/assets/banner-en.webp" alt="Tomoru: subtitles for anything you watch. Tomoru, with her penguin Rubi on her head, looks up at a Japanese line and its English translation, lit in amber.">
</p>

<p align="center">
  <a href="https://github.com/ACAne0320/Tomoru/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/ACAne0320/Tomoru?include_prereleases&amp;label=release&amp;color=f5a524&amp;labelColor=1f1e4e"></a>
  <img alt="macOS, Windows and Linux" src="https://img.shields.io/badge/platform-macOS_%7C_Windows_%7C_Linux-fbf6ec?labelColor=1f1e4e">
  <a href="LICENSE"><img alt="License: GPL-3.0-or-later" src="https://img.shields.io/badge/license-GPL--3.0-fbf6ec?labelColor=1f1e4e"></a>
</p>

<p align="center">
  <a href="app/go.mod"><img alt="Go 1.27" src="https://img.shields.io/badge/Go-1.27-fbf6ec?logo=go&amp;logoColor=white&amp;labelColor=1f1e4e"></a>
  <a href="https://github.com/egoist/mygo"><img alt="MyGo 0.11.0" src="https://img.shields.io/badge/MyGo-0.11.0-fbf6ec?labelColor=1f1e4e"></a>
  <a href="https://github.com/bilibili/Index-Translate"><img alt="Translation: Index-Translate and Hy-MT" src="https://img.shields.io/badge/translation-Index--Translate_%7C_Hy--MT-fbf6ec?labelColor=1f1e4e"></a>
  <a href="https://github.com/QwenAudio/SenseVoice"><img alt="Speech recognition: SenseVoice, Qwen-ASR and Apple" src="https://img.shields.io/badge/ASR-SenseVoice_%7C_Qwen--ASR_%7C_Apple-fbf6ec?labelColor=1f1e4e"></a>
</p>

<p align="center">
  <a href="https://awesomemygo.dev/apps/tomoru"><img alt="Listed on Awesome MyGo" src="https://awesomemygo.dev/badge.svg"></a>
</p>

<p align="center"><a href="#download">Download</a> · <a href="README_zh.md">中文</a> · <a href="app/CHANGELOG.md">Changelog</a><br>
</p>
<p align="center">Built with <a href="https://github.com/egoist/mygo">MyGo</a> · translation by <a href="https://github.com/bilibili/Index-Translate">Index-Translate</a> and <a href="https://github.com/Tencent-Hunyuan/Hy-MT3">Hy-MT3</a> · speech recognition by <a href="https://github.com/QwenAudio/SenseVoice">SenseVoice</a>, <a href="https://github.com/QwenLM/Qwen3-ASR">Qwen-ASR</a> and <a href="https://developer.apple.com/documentation/speech/speechanalyzer">Apple</a></p>

Watching foreign streams, raw anime or VTuber clips, playing games, or sitting in a meeting? Tomoru
listens to what your computer plays, recognizes the speech and shows live bilingual subtitles on
your screen.

<img alt="Tomoru over a MyGO!!!!! short: Rāna eats dango on a bench as Tomori tells her about the rabbit people see in the moon. What they say shows in Japanese, each line over its English translation in amber, above the video's own Japanese captions." src=".github/assets/en/demo.webp">

> The video is [MyGO!!!!!メンバーの日常「十五夜」](https://www.youtube.com/watch?v=aX1HB-XOxQk); the live
> bilingual subtitles are Tomoru's.

- **Subtitles for anything**: videos, streams, games, meetings. Listen to all of your computer's
  sound, or just one app's (say, a stream in the browser while you play a game). Drag the subtitles
  anywhere, onto another screen too, resize and lock them so clicks pass through, and hide them
  from screen recordings.
- **On your computer or in the cloud, your call**: speech recognition and translation can both run
  fully offline on your computer, or use cloud services. Pick local, and your audio and text never
  leave your computer; pick the cloud, and data goes only to the service you chose.
- **Translate ahead**: no waiting for the speaker to finish. You see the gist of the first half
  right away, then the full translation once the sentence ends, so you're never stuck waiting on a
  stream.
- **Scenes and glossaries**: speech recognition often mishears names and moves as similar words
  (*ニンフィア / Sylveon* heard as *インフィア*, *メテオ / Meteor* as *メデオ*), and translators often
  take names literally (*クラウド / Cloud* translated as "cloud"). Make a scene for the anime,
  streamers or games you watch: names stay consistent, misheard originals get fixed too, and with
  your own chat API, Tomoru can learn new names from your subtitle history.
- **Translate text on screen too**: unvoiced game dialogue, signs in a video, stream chat. Press
  `⌥⇧S` (`Alt+Shift+S` on Windows and Linux) and select part of the screen, or take a screenshot first and
  press the shortcut, and the translation shows up. On macOS, Windows, and Linux with GNOME, KDE
  Plasma or X11, you can also turn on selection translation: select text in a browser, a PDF or a
  game wiki, and click the button that appears next to it.
- In English, Simplified and Traditional Chinese, Japanese and Korean, light and dark.

## Download

| Platform | Requirements |
|---|---|
| macOS | macOS 26 or later, Apple silicon |
| Windows | Windows 10/11, x64 or arm64 |
| Linux | x64, Ubuntu 22.04 or newer; arm64, Ubuntu 24.04 or newer (GNOME or KDE) |

### Install from Releases

Download the latest installer from [Releases](https://github.com/ACAne0320/Tomoru/releases). Tomoru updates itself after installation.

- **macOS**: Open the `.dmg` and drag Tomoru to Applications. On first launch, allow it in System Settings › Privacy & Security › **Open Anyway** (not yet notarized by Apple).
- **Windows**: Run the setup installer. When SmartScreen warns, click **More info**, then **Run anyway**.
- **Linux**: Use the terminal command below for auto-updates across distributions. A `.deb` package is also in Releases (without auto-updates).

### Install from terminal

Downloads, verifies, and installs the latest version (no first-launch warning on macOS or Windows; auto-updates on Linux):

```sh
# macOS and Linux
curl -fsSL https://github.com/ACAne0320/Tomoru/releases/latest/download/install.sh | sh
```

```powershell
# Windows (PowerShell)
irm https://github.com/ACAne0320/Tomoru/releases/latest/download/install.ps1 | iex
```

## Privacy

- **No microphone**: Tomoru listens only to what your computer plays, never your microphone.
- **Local or cloud, your choice**: Local engines keep audio and text on your computer. Cloud engines send data only to the service you pick.
- **Nothing saved unless you want it**: Subtitle history is off by default and stays on your computer when turned on. Screen and selection translations are not saved.
- **Selection translation is opt-in**: Off by default, never touches your clipboard, and translates text only when you click the button.

For details on permissions, audio capture, and how each feature handles data, see [docs/privacy.md](docs/privacy.md).

## Making bilingual videos

Tomoru is for watching. If you make videos with bilingual subtitles and care about getting them
right, try [OpenBBQ](https://github.com/ACAne0320/OpenBBQ), another project of mine: give an AI
agent a video link or file, and you get bilingual subtitles you can edit (ASS) and the video with
them burned in. Names it learns from one creator's videos carry over to their next ones, and you
can polish every line in its review view or in Aegisub before you publish.

## Development

To build from source, run checks, or explore the codebase, see the
[development guide](docs/development.md) and [architecture](docs/architecture.md).

Want to contribute? See [CONTRIBUTING](CONTRIBUTING.md). Report security issues as
[SECURITY](SECURITY.md) says.

## Credits

| For | Project | By |
|---|---|---|
| Translation (the free cloud API, 2B / 9B / 35B; the on-device 2B / 9B models) | [Index-Translate](https://github.com/bilibili/Index-Translate) | [bilibili's Index team](https://huggingface.co/IndexTeam) |
| Translation (the on-device 1.8B / 7B models) | [Hy-MT3](https://github.com/Tencent-Hunyuan/Hy-MT3) | [Tencent Hunyuan](https://github.com/Tencent-Hunyuan) |
| Speech recognition | [SenseVoice](https://github.com/QwenAudio/SenseVoice) | [Alibaba's Qwen Audio team](https://github.com/QwenAudio) |
| Speech recognition | [Qwen3-ASR](https://github.com/QwenLM/Qwen3-ASR) | [Alibaba's Qwen team](https://github.com/QwenLM) |
| Speech recognition on macOS | [Apple speech recognition](https://developer.apple.com/documentation/speech/speechanalyzer) | [Apple](https://www.apple.com) |
| UI framework | [MyGo](https://github.com/egoist/mygo) | [EGOIST](https://github.com/egoist) |
| Running on-device recognition | [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) | [k2-fsa](https://github.com/k2-fsa) |
| Running on-device translation and Qwen3-ASR | [llama.cpp](https://github.com/ggml-org/llama.cpp) | [ggml-org](https://github.com/ggml-org) |
| Voice activity detection | [Silero VAD](https://github.com/snakers4/silero-vad), converted to Core ML by [FluidInference](https://huggingface.co/FluidInference/silero-vad-coreml) | [Silero](https://silero.ai) |
| Icons | [Lucide](https://lucide.dev) | [Lucide contributors](https://github.com/lucide-icons) |

The free cloud translation model is Index-Translate's. If you like it, give it a star on
[GitHub](https://github.com/bilibili/Index-Translate)!

The [third-party license inventory](docs/third-party-licenses.md) has each project's version,
license and notices.

Special thanks to:

- [LINUX DO](https://linux.do) for supporting open-source software
- [Appinn](https://www.appinn.com) for supporting open-source software
- [Awesome MyGo](https://awesomemygo.dev/apps/tomoru) for listing Tomoru in its showcase
- [Ruanyifeng's Weekly (Issue 420)](https://www.ruanyifeng.com/blog/2026/11/weekly-issue-420.html) for featuring Tomoru

## Tomoru and Rubi

<p align="center"><img src=".github/assets/mascot.webp" width="200" alt="Tomoru, a girl with an indigo bob and amber tips, looks up happily at Rubi, a penguin holding a paper lantern on her head"></p>

The app is named after its mascot, Tomoru (ともる), a girl who carries a paper lantern: 灯る means
"to light up". The penguin on her head is Rubi (ルビ), named after the small readings printed over
hard words (furigana). They doze in the menu bar while nothing is translated, and wake up when it
starts.

> I-it's not a nod to MyGO!!!!!'s [Tomorin](https://en.wikipedia.org/wiki/Tomori_Takamatsu) or
> anything!

## Contributors

<p align="center">
  <a href="https://tomoru.acane.dev/en/contributors/"><img align="top" src="https://tomoru.acane.dev/staff/row-0-left.svg" width="6%" alt=""></a><a href="https://github.com/ShirazuNagisa"><img align="top" src="https://tomoru.acane.dev/staff/shirazunagisa.svg" width="11%" alt="ShirazuNagisa"></a><a href="https://github.com/elviscai"><img align="top" src="https://tomoru.acane.dev/staff/elviscai.svg" width="11%" alt="elviscai"></a><a href="https://github.com/TARS-snail"><img align="top" src="https://tomoru.acane.dev/staff/tars-snail.svg" width="11%" alt="TARS-snail"></a><a href="https://github.com/NikoCat233"><img align="top" src="https://tomoru.acane.dev/staff/nikocat233.svg" width="11%" alt="NikoCat233"></a><a href="https://github.com/zhangnjsd"><img align="top" src="https://tomoru.acane.dev/staff/zhangnjsd.svg" width="11%" alt="zhangnjsd"></a><a href="https://github.com/fisk26449-sketch"><img align="top" src="https://tomoru.acane.dev/staff/fisk26449-sketch.svg" width="11%" alt="fisk26449-sketch"></a><a href="https://github.com/vanjune"><img align="top" src="https://tomoru.acane.dev/staff/vanjune.svg" width="11%" alt="vanjune"></a><a href="https://github.com/GBoxer"><img align="top" src="https://tomoru.acane.dev/staff/gboxer.svg" width="11%" alt="GBoxer"></a><a href="https://tomoru.acane.dev/en/contributors/"><img align="top" src="https://tomoru.acane.dev/staff/row-0-right.svg" width="6%" alt=""></a><br><a href="https://tomoru.acane.dev/en/contributors/"><img align="top" src="https://tomoru.acane.dev/staff/row-1-left.svg" width="11.5%" alt=""></a><a href="https://github.com/Axianixx"><img align="top" src="https://tomoru.acane.dev/staff/axianixx.svg" width="11%" alt="Axianixx"></a><a href="https://github.com/yihanglee-cn"><img align="top" src="https://tomoru.acane.dev/staff/yihanglee-cn.svg" width="11%" alt="yihanglee-cn"></a><a href="https://github.com/7Mrlan"><img align="top" src="https://tomoru.acane.dev/staff/7mrlan.svg" width="11%" alt="7Mrlan"></a><a href="https://github.com/Miser117"><img align="top" src="https://tomoru.acane.dev/staff/miser117.svg" width="11%" alt="Miser117"></a><a href="https://github.com/atiati123"><img align="top" src="https://tomoru.acane.dev/staff/atiati123.svg" width="11%" alt="atiati123"></a><a href="https://github.com/N0rth-W1nd"><img align="top" src="https://tomoru.acane.dev/staff/n0rth-w1nd.svg" width="11%" alt="N0rth-W1nd"></a><a href="https://github.com/Hao4Wang"><img align="top" src="https://tomoru.acane.dev/staff/hao4wang.svg" width="11%" alt="Hao4Wang"></a><a href="https://tomoru.acane.dev/en/contributors/"><img align="top" src="https://tomoru.acane.dev/staff/row-1-right.svg" width="11.5%" alt=""></a>
</p>

<p align="center"><a href="https://tomoru.acane.dev/en/contributors/">See what each of them did</a></p>

## Star history

<p align="center">
  <a href="https://www.star-history.com/#ACAne0320/Tomoru&amp;Date">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=ACAne0320/Tomoru&amp;type=date&amp;theme=dark">
      <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=ACAne0320/Tomoru&amp;type=date">
      <img alt="GitHub stars of ACAne0320/Tomoru over time" src="https://api.star-history.com/svg?repos=ACAne0320/Tomoru&amp;type=date">
    </picture>
  </a>
</p>

## License

The code is licensed under the GNU General Public License v3.0 or later ([LICENSE](LICENSE)). The
name, icons and mascot are not: see [TRADEMARKS](TRADEMARKS.md).
