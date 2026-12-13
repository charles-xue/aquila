# 开发与验证

[English](development.md)

仓库包含五个 Go module：`app`、`engine/asr`、`engine/shared`、`engine/windows` 和 `engine/linux`，以及 `engine/mac` Swift package。先读 [架构说明](architecture_zh.md) 了解功能所有权，产品和界面规范见 [设计系统](design-system_zh.md)。

## 工具与启动

### macOS

桌面开发需要 Apple silicon、macOS 26、Go 1.27.3（以各 `go.mod` 为准）及 Xcode 26 或它的命令行工具（`xcode-select --install`，Swift 6.2 或更新版本）。Go 下载依赖和首次准备随包资源需要联网。

从仓库根目录执行：

```sh
scripts/setup.sh              # 首次运行，改了 engine/ 之后再运行
cd app
go tool mygo dev              # 改代码后自动重新构建并重启
go test ./...
go tool mygo build -sign -    # 本机测试用的包，在 app/build/darwin-arm64/
```

`scripts/setup.sh` 构建引擎和 tomoru-asr，下载人声检测和 llama-server，都放进 `app/resources/<os>-<arch>/`。`go tool mygo dev` 也监视这个目录，所以在 app 运行时执行它（或只执行 `scripts/build-engine-mac.sh`），app 会带着新引擎重启。开发版叫 `Tomoru Dev`（`dev.acane.tomoru.dev`），权限和设置与已安装的 Tomoru 分开。`go run . --guide` 再次进入引导。`go tool mygo dev -background` 启动和每次重建后都不把 app 带到前台，保存代码时焦点留在编辑器里。

`-sign -` 使用 ad-hoc 临时签名，供本机测试，产物在 `app/build/darwin-arm64/`。它只为这次命令覆盖 `macos.signingIdentity`，贡献者无需持有发布证书，也无需修改 `app/mygo.json`。`go tool mygo dev` 默认也使用临时签名。若要用固定身份测试权限，可以传入自己的证书：`-sign "你的证书名称"`，见 MyGo 的 [构建参数](https://github.com/egoist/mygo/blob/main/docs/cli.md#mygo-build)。正式发布仍使用现有证书和更新密钥，见 [发布指南](release_zh.md)。

### Windows

需要 Windows 11、Go 1.27.3 或更新版本，以及 [MSYS2](https://www.msys2.org) 和它的 MinGW-w64 编译器：x64 上用 `pacman -S mingw-w64-x86_64-gcc unzip` 和 MSYS2 的 MINGW64 终端，arm64 上用 `pacman -S mingw-w64-clang-aarch64-clang unzip` 和 CLANGARM64 终端。在该终端里运行：

```sh
export PATH="$PATH:/c/Program Files/Go/bin"   # MSYS2 默认找不到 Go
scripts/setup.sh                              # 引擎、本机识别、人声检测和 llama-server
cd app
go tool mygo dev                              # 运行；改代码后自动重新构建并重启
go test ./...                                 # 测试
go tool mygo build                            # 打包到 app/build/windows-amd64/（或 windows-arm64/）
```

引擎和 tomoru-asr 从自己旁边加载 sherpa-onnx 的库，所以它们的测试要把这些库放进 `PATH`：

```sh
export PATH="$PATH:/c/Program Files/Go/bin:$PWD/app/resources/windows-amd64/bin"
(cd engine/asr && go test ./...)
(cd engine/shared && go test ./...)
scripts/check.sh go && scripts/test.sh go     # 它们要的编译器就是 MSYS2 的 MinGW-w64
pacman -S diffutils                            # 装一次，package-licenses.sh --release-check 要用
```

也可以在 Mac 上交叉编译，需要 mingw-w64（`brew install mingw-w64`，引擎和 tomoru-asr 用 cgo 调 sherpa-onnx）；arm64 则要把 [llvm-mingw](https://github.com/mstorsjo/llvm-mingw) 的 `aarch64-w64-mingw32-clang` 放进 `PATH`：

```sh
scripts/setup.sh windows-amd64   # 或 windows-arm64：tomoru-engine.exe、tomoru-asr.exe、人声检测和 llama-server
cd app && go tool mygo build -platform windows/amd64   # 或 windows/arm64
```

产物在 `app/build/windows-<arch>/`（`Tomoru.exe` 与旁边的 `bin/`、`vad/`、`licenses/`），另有安装包 `tomoru-setup-<version>-<arch>.exe`：在 Windows 上 MyGo 第一次会自己下载 NSIS；在 Mac 上要先装 NSIS（`brew install makensis`）。Windows 支持范围为 Windows 10 和 11 的 x64 和 arm64，只在 Windows 11 上测试。「全部系统声音」用设备环回捕获默认播放设备，默认设备变化后会重新连接；单独输出到其他设备的应用不在捕获范围内。指定应用仍用进程环回，可能漏掉通信音频；遇到这种情况，把应用输出设为系统默认播放设备，并选择「全部系统声音」。进程环回 API 的文档要求 [Windows build 20348 或更新](https://learn.microsoft.com/en-us/windows/win32/api/audioclientactivationparams/ns-audioclientactivationparams-audioclient_activation_params)，因此在 Windows 10 上可能听不到指定的应用；「全部系统声音」不用它。

### Linux

Linux 支持范围为 x64（Ubuntu 22.04 或同样新的发行版）和 arm64（Ubuntu 24.04 或同样新的发行版，llama.cpp 的 arm64 版需要它），GNOME 或 KDE 桌面，PipeWire 或 PulseAudio。它收听全部系统声音，也就是默认输出设备播放的声音，不能只听一个应用。它的引擎和 tomoru-asr 在同一架构的 Linux 上构建，需要 Go 1.27.3 或更新版本、C 编译器、pkg-config、libpulse 和 GTK 3 的头文件以及 patchelf；运行 app 需要 `libayatana-appindicator3-1` 来显示托盘图标；GNOME 以外的桌面在 Wayland 下还需要 `libgtk-layer-shell0`，字幕才能留在其他窗口之上（GNOME 上窗口走 XWayland）：

```sh
sudo apt install build-essential pkg-config libpulse-dev libgtk-3-dev patchelf libayatana-appindicator3-1 libgtk-layer-shell0
scripts/setup.sh                 # linux-amd64 或 linux-arm64：tomoru-engine、tomoru-asr、人声检测和 llama-server
cd app
go tool mygo dev                 # 运行；改代码后自动重新构建并重启
go test ./...                    # 测试
go tool mygo build               # 打包到 app/build/linux-amd64/（或 linux-arm64/）
```

产物在 `app/build/linux-<arch>/`：`tomoru` 与旁边的 `bin/`、`vad/`、`licenses/`，另有 Debian 包和带 `install.sh` 的 `tar.gz`。Linux 上点击托盘图标打开它的菜单，菜单第一项打开面板。

构建脚本把程序放到 `app/resources/<os>-<arch>/bin/`。用户下载的模型放在用户数据目录，或用户在设置里选的文件夹中的「Tomoru Models」文件夹（选了就把模型移过去）；无需为了单元测试下载它们。目录及协议分别见 [架构说明](architecture_zh.md) 和 [引擎协议](engine-protocol_zh.md)。

## 检查和测试

在仓库根目录运行：

```sh
scripts/check.sh            # 静态检查：不跑测试，不构建
scripts/test.sh             # 测试
scripts/test.sh --race      # 开启 Go 的 race detector
```

两个脚本都可以指定要跑的部分；不指定时跑本平台能跑的全部（`ui` 和 `swift` 需要 macOS 26 和 Xcode 26）：

| | 部分 | 运行内容 |
|---|---|---|
| `check.sh` | `go` | 许可证清单、`gofmt`；app 针对 macOS、Windows 和 Linux、各引擎针对本平台和 Windows（Linux 引擎只在 Linux 上，需要 `apt install libpulse-dev libgtk-3-dev`）的 `go vet`、`.golangci.yml` 里的 linter 和没有调用方的函数（`deadcode`；`//export` 列出的函数由 C 调用，算有调用方）（需要 mingw-w64：`brew install mingw-w64`，`apt install gcc-mingw-w64-x86-64`）；以及 app 的分层、平台和设计规则；还有不加新注释，每个文件的注释行数不超过 `app/comments.txt` 里的数（`app/comments_test.go`；在 `app/` 里运行 `go test -count=1 comments_test.go -update-comments` 调低）；以及文本检查。linter 的版本写在脚本里，第一次运行时构建到 `~/.cache/tomoru-tools` |
| | `text` | `app/text_test.go`：文档成对且结构一致，其中的链接、路径和 Go 名字与代码一致，每条界面文字都有用处，协议文档覆盖 `protocol/fixtures.json`，不提交录音和密钥；以及目录生成的代码是最新的（`go tool mygo generate`） |
| | `swift` | Swift 引擎的类型检查，警告视为错误 |
| `test.sh` | `go` | `app`、`engine/asr`、`engine/shared` 和 `engine/windows/display` 的测试，含 benchmark，不含 UI 和 `core/coretest` 桌面适配器 |
| | `ui` | app 的 UI 测试 |
| | `swift` | Swift 协议验证器（对照 `protocol/fixtures.json`），以及 `HearerContract.swift`：向生产收听器输入合成 PCM，验证静音限额和时间连续性，不启动采集或模型 |

两者都不构建要发布的包，那是发布时的事（`go tool mygo build`，见 [发布指南](release_zh.md)）。测试不使用缓存。本地 ASR 使用 cgo，`test.sh go` 需要本机 C 编译器。

CI 在 Checks 和 Tests 两个 workflow 里运行同样的脚本，触发于推送到 `main` 和 pull request。每个 job 只在它关心的路径有改动时运行（`.github/paths.yml`），只改文档时只跑文本检查；被跳过的 job 算作通过。Go 在 Linux 上跑，测试用 `Pacific/Chatham` 时区；UI 和 Swift 在 `macos-26` 上跑（[官方镜像列表](https://github.com/actions/runner-images/blob/main/README.md)）。Titles workflow 用 `scripts/commit-title.sh` 检查 pull request 标题和推送的提交，并检查 `app/` 或 `engine/` 里的 `feat`、`fix` 在 `app/CHANGELOG.md` 加了条目，或带 `no-changelog` 标签。

仅针对修改运行测试时：

```sh
cd app
go test ./internal/live ./internal/core
go test ./internal/ui/settings
cd ../engine/asr
go test ./...
```

如果执行环境禁止 loopback 监听，涉及 `httptest` 的测试需要在允许本地端口的环境运行。测试只使用本地模拟服务，默认不需要外部 API。

## 验证层级

| 层级 | 作用 | 执行时机 |
| --- | --- | --- |
| 受影响包测试 | 验证当前行为、失败与取消路径 | 每次功能变更 |
| `check.sh` | 格式、针对 macOS、Windows 和 Linux 的 vet 和 lint、无用代码、注释、包边界和平台边界、设计规则、文档和界面文字目录、许可证、Swift 引擎的类型 | 每次代码变更、CI |
| `test.sh --race` | 业务规则、持久化、子进程、并发、协议实现、UI、Swift 契约 | 每次代码变更、CI、发布门槛 |
| 人工录音与桌面验收 | 权限、真实录音、快捷键、跨屏字幕、退出、打包资源 | 发布前及平台行为变更 |
| Windows 11 x64 实机 | 在 MSYS2 里运行 `scripts/check.sh go` 和 `scripts/test.sh go`（或用 `GOOS=windows GOARCH=amd64 go test -c` 交叉编译测试程序，在包目录运行）、引导全流程、采集、截图、托盘 | Windows 自己的代码（`engine/windows`、`capture`、`shell`）变更；发布前测上次发布以来的改动 |
| Linux x64 实机桌面 | `scripts/check.sh go` 和 `scripts/test.sh go`、引导全流程、采集、截图、托盘的菜单和面板、快捷键，GNOME 和 KDE 各一遍：Wayland 和 X11 在权限、快捷键和窗口位置上不一样 | Linux 自己的代码（`engine/linux`、`shell`）变更；发布前测上次发布以来的改动 |
| 选配真实评测 | 指定音频、模型或云端服务的质量与延迟 | 识别/断句/翻译效果变更 |

其他改动在开发它的平台上测，PR 里写明还有哪些平台没测；发布时在其他平台补测。

真实评测的输入、参数及评分见 [benchmark 指南](../bench/README_zh.md)。`TOMORU_E2E` 等变量启用真实端到端测试；`TOMORU_DOWNLOAD` 启用下载测试；普通检查保持这些变量未设置，避免自动下载或云端调用。UI gallery 通过 `TOMORU_GALLERY` 输出截图，是人工布局验收的补充。

`live` 的 `TestEndToEnd` 在外放一段录音时运行真实的引擎和翻译器，所以终端需要「系统录音」（或「屏幕录制」）权限：

| 变量 | 作用 |
| --- | --- |
| `TOMORU_E2E` | 录音和它的语言，`ja:/path/to/ja.wav`；不设置时跳过这个测试 |
| `TOMORU_E2E_LOCAL` | 改用一个本机模型文件翻译，而不是云端 |
| `TOMORU_E2E_ASR` | 一个识别模型的目录：由 tomoru-asr 而不是引擎识别 |
| `TOMORU_E2E_CLOUD` | 由千问云端的一个模型识别，需要 `DASHSCOPE_API_KEY` 和 `DASHSCOPE_API_HOST` |

`segment` 的 `TestLive` 在外放一段录音时用真实引擎运行断句，记录每句在说话人停顿后多久提交。`TOMORU_LIVE` 指定录音和它的语言，`zh:/path/to/zh.wav`；`TOMORU_LIVE_VOICE=0` 不用引擎的人声检测断句。

## 修改的落点

- UI 控件编辑副本；持久化、词表更新、会话切换放到应用命令。新增菜单需验证回调在绘制结束后仍能提交。
- 新增后台任务必须说明谁取消它、何时等待、如何拒绝旧结果。新子进程需测试无响应退出。
- 新增句子记录消费者订阅 `OnLine`，不能读取十行显示快照来猜完成状态。
- 不要为了让测试通过在分层规则里放开整个上层依赖。
- 界面上只有说法因平台不同时，用 `shared.MacOr`。

发布步骤与签名要求见 [发布指南](release_zh.md)。贡献流程见 [贡献指南](../CONTRIBUTING_zh.md)。
