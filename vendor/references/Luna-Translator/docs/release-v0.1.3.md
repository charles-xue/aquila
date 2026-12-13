# Luna Translator v0.1.3

## 中文

- **iOS 社区版源码**进入发行包。用 Xcode 构建后，可连接自托管工作区，体验实时字幕和译音。[构建与连接指南](https://github.com/VUILabsAI/Luna-Translator/blob/v0.1.3/ios/README.md)
- **Web 历史记录**按录音开始时间保存和排序。从详情返回时恢复列表位置，可按语言导出 TXT。
- **同传会话**在原文识别中断时显示状态，翻译可以继续。离开会话页面会取消上游连接，连接故障会提示重试。
- **Luna Bearer 适配器**使用 `hotwords` 的 `source` / `target` 词对，默认关闭 VAD。Go Quickstart 继续使用独立的 v3 协议。[模型配置与协议](https://github.com/VUILabsAI/Luna-Translator/blob/v0.1.3/docs/providers.md)

从 [GitHub Release](https://github.com/VUILabsAI/Luna-Translator/releases/tag/v0.1.3) 下载 ZIP 或 tar.gz。解压后，在安装了 Docker Compose 的机器上运行 `./start.sh`，或在 Windows PowerShell 运行 `./start.ps1`。默认模拟模式无需模型 API Key。附件提供 `SHA256SUMS.txt` 和 `SOURCE_COMMIT.txt`。[部署指南](https://github.com/VUILabsAI/Luna-Translator/blob/v0.1.3/docs/deployment.md)

## English

- **iOS community source** is included in the release package. Build it with Xcode and connect to a self-hosted workspace for live captions and translated audio. [Build and connection guide](https://github.com/VUILabsAI/Luna-Translator/blob/v0.1.3/ios/README.en.md)
- **Web history** is saved and sorted by recording start time. Returning from a record restores the list position. Export the transcript as TXT and choose a translation language when multiple tracks are available.
- **Live sessions** show the status of interrupted source recognition while translation can continue. Leaving the session page cancels the upstream connection. Connection failures display a retry message.
- The **Luna Bearer adapter** uses `source` / `target` pairs in `hotwords`, with VAD off by default. The Go Quickstart continues to use the separate v3 protocol. [Provider configuration and protocols](https://github.com/VUILabsAI/Luna-Translator/blob/v0.1.3/docs/providers.md)

Download the ZIP or tar.gz from the [GitHub Release](https://github.com/VUILabsAI/Luna-Translator/releases/tag/v0.1.3). Extract it and run `./start.sh` with Docker Compose installed, or `./start.ps1` in Windows PowerShell. Demo mode runs without a model API key. The release includes `SHA256SUMS.txt` and `SOURCE_COMMIT.txt`. [Deployment guide](https://github.com/VUILabsAI/Luna-Translator/blob/v0.1.3/docs/deployment.md)

[Changes since v0.1.2](https://github.com/VUILabsAI/Luna-Translator/compare/v0.1.2...v0.1.3)
