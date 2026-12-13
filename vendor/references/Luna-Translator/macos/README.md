# Luna Translator macOS 社区版

[English](README.en.md) · [仓库首页](../README.zh-CN.md) · [IPC 协议](PROTOCOL.md)

基于 Swift 5.9、SwiftUI、CoreAudio 与 ScreenCaptureKit 构建的原生 macOS（13+）自托管同传客户端与音频/字幕引擎，零第三方 Swift 包依赖。

## 目录结构与两个可执行目标

| 目标 | 路径 | 用途 |
| :--- | :--- | :--- |
| **`LunaCommunityMac`** | `Sources/LunaCommunityMac/` + `Sources/LunaCommunityMacCore/` | 独立自托管原生 SwiftUI 桌面端。直连社区 Go 后端（`http://localhost:8088` 或自定义 HTTPS 工作区），支持 **模拟体验 / OpenAI Realtime BYOK / Luna / 通义千问**、**麦克风或 ScreenCaptureKit 系统音频直采**、**原生桌面悬浮双语字幕条** 与译音播放。 |
| **`LunaAudioHelper`** | `Sources/LunaAudioHelper/` + `Sources/LunaAudioCore/` | 独立原生音频与悬浮层引擎（CoreAudio 麦克风、VoiceProcessingIO 系统级 AEC、ScreenCaptureKit 系统音频捕获、原生双语悬浮字幕、灵动岛胶囊、TTS 播放与二进制 Unix Socket IPC，详见 [PROTOCOL.md](PROTOCOL.md)），可供自定义桌面壳或其他客户端复用。 |

## 预编译二进制

客户端构建工作流加入之后发布的 Release 会附带 `Luna-Translator-Community-macOS-<tag>-universal.tar.gz`（arm64 + x86_64，包含 `LunaCommunityMac`、`LunaAudioHelper`、`LICENSE`、`NOTICE`）以及 `CLIENT-SHA256SUMS.txt`（v0.3.0 起包含该客户端的旧版本，可由维护者通过该工作流的手动运行补传）。

```sh
TAG=v0.3.1  # 你下载的 Release 版本
# Linux：sha256sum --ignore-missing -c CLIENT-SHA256SUMS.txt
# macOS 13–15 自带的 shasum 不支持 --ignore-missing：
grep macOS CLIENT-SHA256SUMS.txt | shasum -a 256 -c -
tar -xzf "Luna-Translator-Community-macOS-${TAG}-universal.tar.gz"
```

这些二进制**未签名、未公证**，Gatekeeper 默认会拦截。请执行 `xattr -dr com.apple.quarantine <解压后的文件夹>`，或在“系统设置 > 隐私与安全性”中点击“仍要打开”（macOS 15+ 上右键 > 打开已不能绕过 Gatekeeper），并在“终端”中运行。麦克风与屏幕录制权限提示将归属于你启动它的终端应用。

## 快速启动（macOS 13+）

1. 在仓库根目录启动社区 Go 后端（模拟模式免模型 Key，或按 [供应商说明](../docs/providers.md) 配置 `OPENAI_API_KEY` / `LUNA_API_KEY`）：
   ```sh
   ./start.sh
   ```
   记下终端输出的工作区密码（或使用 `.env` 中配置的 `ADMIN_PASSWORD`）。

2. 启动原生 macOS 社区客户端：
   ```sh
   swift run --package-path macos LunaCommunityMac
   ```
   也可直接用 Xcode 打开 `macos/Package.swift`，选择 `LunaCommunityMac` scheme 运行。

3. 在窗口中保持工作区地址为 `http://localhost:8088`（远程自托管部署须使用 `https://`），输入工作区密码连接：
   - **免权限体验**：提供方选 `Simulation`，点击 **Run Simulation Sample**，无需麦克风或录屏权限即可验证完整字幕与译音播放链路。
   - **实时同传**：
     - 选择 **Mic** 使用系统麦克风实时同传；
     - 选择 **System Audio** 使用 **ScreenCaptureKit** 直接捕获会议软件、浏览器、直播或网课的系统声音（无需安装虚拟声卡，内置 `excludesCurrentProcessAudio` 自动隔离自身译音防回声）；
     - 点击右上角 **Floating Subtitles**（`⌘⇧S`）开启置顶可拖动的双语/仅译文悬浮字幕条；按 `⌘M` 随时静音/取消静音译音。

## 权限与隐私说明

- **麦克风权限**：首次使用麦克风采集时由 macOS 弹窗授权（终端运行 `swift run` 时权限归属终端应用；自行打包签名后归属对应 App）。
- **屏幕与系统音频录制权限**：仅在选择 **System Audio (ScreenCaptureKit)** 时需要，用于捕获系统声音，客户端不会上传任何视频画面。
- **凭据安全**：工作区密码仅用于登录换取内存中的访问令牌，登录完成后立即清空，不落盘；模型 API Key 仅保存在自托管 Go 后端。

## 复用 `LunaAudioHelper` 原生音频/字幕引擎

```sh
# 列出当前 macOS 音频输入/输出设备与耳机识别状态
swift run --package-path macos LunaAudioHelper list-devices

# 预览原生灵动岛与悬浮字幕组件
swift run --package-path macos LunaAudioHelper island-demo
```

完整二进制 IPC 帧格式与命令定义见 [PROTOCOL.md](PROTOCOL.md)。

## 构建、单元测试与端到端冒烟验收

```sh
# 1. 编译全部目标（LunaCommunityMac + LunaAudioHelper）
swift build --package-path macos

# 2. 运行平台无关核心单测与社区客户端协议单测（适合本地与无头 CI）
swift test --package-path macos --filter 'LunaAudioCoreTests|LunaCommunityMacTests'

# 3. 连接本地自托管 Go 后端执行无头端到端模拟会话验收
swift run --package-path macos LunaCommunityMac --smoke \
  --url http://localhost:8088 --password "<ADMIN_PASSWORD>"
```

> 说明：`LunaAudioHelperTests` 包含需要已解锁桌面 WindowServer 与鼠标悬停交互的 AppKit 宿主测试，适合在本地交互式桌面会话中单独运行。本目录不包含官方商业签名的 DMG、自动更新配置与多区域商业账号逻辑。
