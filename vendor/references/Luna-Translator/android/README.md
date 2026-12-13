# Luna Translator Android 社区版

[English](README.en.md) · [仓库首页](../README.zh-CN.md)

基于 Kotlin 2.2、Jetpack Compose (Material 3) 与原生 `AudioRecord` / `AudioTrack` 构建的 Android（8.0+ / API 26+）自托管同传客户端。复用产品 Android 端核心纯 Kotlin 音频引擎（`Pcm16`、`FrameAssembler`、`LinearResampler`、`BoundedChunkQueue`、`RecoveringPcmWriter`、`AudioFocusPolicy`、`AudioStateMachine`、`PlaybackClock`、`PlaybackRate`、`MicrophoneServiceLifecycle`），移除全部商业账号、RTC 与自动更新依赖。

## 支持能力

- **自托管工作区连接**：直连社区 Go 后端（`/api/config`、`/api/community/login`、`/api/consumer/ws/session`、`/ws/translate`）。Android 模拟器默认使用 `http://10.0.2.2:8088` 指向宿主机 `./start.sh`；真机与远程工作区强制 `https://`（由 `network_security_config.xml` 与 `CommunityEndpointValidator` 双重约束）。
- **多提供方支持**：支持 `Simulation`（模拟体验，免麦克风权限与模型 Key）、**OpenAI Realtime (BYOK)**、**Luna** 与 **Qwen LiveTranslate**。
- **原生低延迟音频管线**：`AudioRecord` 优先原生 16 kHz 采集，设备不支持时自动通过有状态 `LinearResampler` 从 48/44.1 kHz 连续重采样至 16 kHz PCM16LE；`AudioTrack` 搭配有界队列 `BoundedChunkQueue` 与断流恢复 `RecoveringPcmWriter` 播放译音，并配备 Android 14+ 合规的 `FOREGROUND_SERVICE_MICROPHONE` 前台服务。

## 预编译 APK

客户端构建工作流加入之后发布的 Release 会附带以下文件（v0.3.0 起包含该客户端的旧版本，可由维护者通过该工作流的手动运行补传）：

- `Luna-Translator-Community-Android-<tag>-debug.apk`
- `CLIENT-SHA256SUMS.txt`（Android 与 macOS 客户端产物的校验和）

安装前请先校验（Linux：`sha256sum --ignore-missing -c CLIENT-SHA256SUMS.txt`；macOS：`grep Android CLIENT-SHA256SUMS.txt | shasum -a 256 -c -`，因为 macOS 13–15 自带的 `shasum` 不支持 `--ignore-missing`）。

该 APK 使用 **Debug 签名**，仅用于测试：可通过 `adb install` 或允许“安装未知来源应用”安装，不是应用商店正式包。每次 CI 构建都使用运行器临时生成的 Debug 密钥签名，因此不同 Release 的构建**无法互相覆盖升级**：请先卸载旧版本（本地设置会丢失）。

## 构建与运行（Android Studio / 命令行）

环境要求：JDK 17+（推荐 JDK 21）与 Android SDK（`compileSdk = 36`）。

```sh
# 1. 在仓库根目录启动社区 Go 后端
./start.sh

# 2. 运行全部 JVM 单元测试（核心音频引擎 + 社区协议）
cd android
./gradlew testDebugUnitTest

# 3. 构建可安装的 Debug APK
./gradlew assembleDebug
# 输出位于 android/app/build/outputs/apk/debug/app-debug.apk
```

在 Android Studio 中直接打开 `android/` 目录并选择模拟器或真机点击 **Run** 即可：
- **模拟器联调**：工作区地址保持 `http://10.0.2.2:8088`，输入 `./start.sh` 显示的密码，提供方选 `Simulation`，点击 **Run Simulation Sample** 即可免权限验证字幕与译音播放链路。
- **真机使用**：填写自托管工作区的 `https://` 地址，点击 **Start Microphone** 并授予录音权限即可实时同传。

> 本目录不包含商业正式签名 keystore、第三方商业登录、自动更新分发与专有 RTC SDK；真机发布请使用开发者自己的签名配置。
