# 引擎协议（v1）

[English](engine-protocol.md)

引擎是 Tomoru 里和平台相关的那一半：听电脑播放的声音，识别语音。识别之后的一切（断句、翻译、显示）都由 app 完成，用 Go 写，各平台相同。app 把引擎作为子进程运行，用 JSON lines 和它通信。

- **stdout** 只承载协议：每行一个 JSON 对象，每行刷新一次。
- **stderr** 是自由格式的日志。app 把它抄进日志文件，从不解析。
- **stdin** 承载 app 发来的命令，每行一个 JSON 对象。stdin 关闭时引擎退出，所以即使 app 崩溃，引擎也不会比它活得久。
- 每个对象都有 `type`。双方都忽略不认识的类型和字段，所以任何一方都可以加字段而不破坏另一方。

macOS 引擎是 `engine/mac`（Swift：Core Audio tap + SpeechAnalyzer），构建为 `tomoru-engine`，放进 `app/resources/darwin-arm64/bin/`。Windows 引擎是 `engine/windows`（Go，调用 Windows 的部分用 C：WASAPI 设备与进程环回、waveOut 播放，以及自己的框选窗口），由 `scripts/build-engine-windows.sh` 构建为 `tomoru-engine.exe`，放进 `app/resources/windows-<arch>/bin/`。Linux 引擎是 `engine/linux`（Go，调用 PulseAudio API 的部分用 C：默认输出的监听源与示例音频播放，PipeWire 也提供这套 API），由 `scripts/build-engine-linux.sh` 构建为 `tomoru-engine`，放进 `app/resources/linux-<arch>/bin/`；它调用 GTK 的部分也用 C：在截图上用自己的窗口框选，截图在 Wayland 下由截图门户截取，在 X11 下由引擎自己截取；暂不支持列出应用。两个 Go 引擎共用 `engine/shared`：协议、命令行、收听和人声检测。Windows 和 Linux 没有给应用用的语音识别，所以它们的引擎只收听：`listen` 必须带 `--asr none`，`prepare` 以 `unsupported-locale` 失败。

用下载的模型识别不属于平台：app 按引擎的 `voice` 事件，把平台引擎用 `listen --asr none` 听到的音频切成一段段语音，由 `tomoru-asr`（`engine/asr`，Go + sherpa-onnx，各平台相同）逐段解码（见下文「tomoru-asr」和[识别适配层](recognition_zh.md)）。app 用和自己会识别的引擎相同的事件报告识别结果。云端识别（`app/internal/asr/qwencloud`，阿里云百炼的 Qwen ASR）在 app 里接收同样的 `audio`，用同样的事件报告。

## 命令

```
tomoru-engine listen --locale <bcp47> [--app <id> | --file <audio>] [--vad <model> | none] [--asr none]
                                                     识别直到 stdin 关闭；带 --asr none 时只收听
tomoru-engine locales                                识别能听的 locale
tomoru-engine prepare --locale <bcp47>               准备好一种语言的识别
tomoru-engine speak --file <wav>                     从默认输出播放示例 WAV 音频
tomoru-engine access                                 引擎能听系统的声音吗？
tomoru-engine request-access                         让系统询问用户
tomoru-engine screen-access                          app 能截屏吗（屏幕录制）？
tomoru-engine request-screen-access                  让系统向用户申请这个权限
tomoru-engine apps                                   可以单独收听的应用
tomoru-engine select --out <png>                     让用户框选屏幕的一部分
tomoru-engine selection-access                       引擎能否读取选中的文字（辅助功能）？
tomoru-engine request-selection-access               装好读取它需要的东西（GNOME 的 Shell 扩展）
tomoru-engine watch-selection                        发送用户选中的文字，直到 stdin 关闭
tomoru-engine pointer-access                         引擎能否跟随其他 app 上的指针（Linux，Wayland）？
tomoru-engine request-pointer-access                 装好跟随它需要的东西（GNOME 的 Shell 扩展）
tomoru-engine watch-pointer                          发送指针的位置，直到 stdin 关闭
```

`--app` 只听一个应用；它的 ID 按平台而定：macOS 上是 bundle ID，Windows 上是程序的文件名（`chrome.exe`），收听它的整个进程树，包括辅助进程。还没运行的应用，启动后开始收听。不带它时，引擎收听系统播放的一切声音，除了它自己。`--file` 改为收听一个录音，按它自己的速度播放，之后是静音，就像系统在播放它一样：评测（`bench/`）和测试用它，不需要扬声器，也不需要权限。

每个命令先输出 `hello`。失败的命令输出 `error`，以非零状态退出；成功的以 0 退出。

## 引擎 → app

### `hello`

```json
{"type":"hello","protocol":1,"engine":"mac","version":"0.1.0"}
```

每个命令的第一行。app 拒绝不认识的 `protocol`。stdout 为空也是无效的握手。JSON 格式错误或 `error` 事件会终止读取方和子进程，所以出错的协议流不会让进程卡在 stdout 上。app 停止子进程时先关闭 stdin，一秒后还没退出就杀掉它。音频写入阻塞也不妨碍这样关闭。

### `state`

```json
{"type":"state","state":"downloading"}
```

`listen`、`prepare` 和 `speak` 在进行中发送：

- `downloading`：正在下载这种语言的识别资源。macOS 上一种新语言用了 13–21 s，不报告进度。
- `ready`：识别准备好了（`prepare` 到此结束）。
- `listening`：采集已经开始，之后会有识别结果。
- `speaking`：`speak` 开始从默认输出播放示例 WAV 音频，`listen` 像听视频一样听到它。播完就退出。app 的首次引导用它来试翻译。

### `result`

一个识别结果：从 `start` 到 `end` 这段音频的假设。

```json
{"type":"result","final":false,"start":12.30,"end":13.10,
 "tokens":[{"text":"今日は","start":12.30,"end":12.80},{"text":"いい天気","start":12.80,"end":13.10,"conf":0.91}]}
```

- `final: false`：**临时**结果。它是上一个定稿结果之后的实时假设，整个替换上一个临时结果。之后的结果可能修改它。
- `final: true`：这些 token 确定了，不会再变。下一个临时结果从它们之后开始。
- **文本**是各 token 的 `text` 连起来，包括其中的空格和标点。
- **token 的时间**：临时结果里识别器还没给词计时时，可以没有 `start` 和 `end`。
- **`conf`** 是识别器给出的 0 到 1 的置信度（如果它给的话）。macOS 上只有定稿结果有。
- **`lang`** 是听出的语言，用 app 的语言代码（`ja`、`zh`），识别器说了才有：app 自己的识别器（tomoru-asr 的 SenseVoice、Qwen3-ASR）逐句给出，「自动检测」的会话靠它知道每行是哪种语言。采集引擎不带它。

### `clock`

```json
{"type":"clock","t":13.42}
```

音频时钟，收听期间每 100 ms 发一次。断句器按它判断停顿，从不读墙上时间，所以回放结果是确定的。

### 时间

所有时间都是从 `listening` 起算的音频秒数，精确到毫秒。静音时采集不再送来缓冲区，时钟就按墙上时间继续走，让停顿照样过去。

### `voice`

```json
{"type":"voice","on":false,"t":7.456}
```

说话人的声音在 `t` 开始（`on: true`）或停止，由人声检测判断（Silero VAD：macOS 上是 app 随包放在引擎 `bin/` 旁边 `vad/` 里的 Core ML 模型，Windows 上是那里的 ONNX 模型，经 sherpa-onnx 运行）。检测以 32 ms 为一步：超过阈值 64 ms 算开始，低于阈值 96 ms 算停止，停止时刻是这 96 ms 的开头。没有检测器的引擎不发（`listen --vad none` 关掉它）。带 `listen --asr none` 时，它在发出的音频上运行，并且先发一个 `{"on":false,"t":0}`，表示它开着：app 的云端识别在没人说话时挂断，本地模型的语音段也由它切分。

### `audio`

```json
{"type":"audio","t":12.300,"pcm":"AAD//wEA…"}
```

`listen --asr none` 用它代替 `result` 和 `clock`：引擎听到的声音，16 kHz 单声道 16 位小端 PCM，base64 编码，大约每 100 ms 一次。`t` 是第一个采样的时间。音频没有空隙：采集什么都没送来时，引擎发静音，让时间跟着音频走。

### `error`

```json
{"type":"error","code":"no-permission","message":"System Audio Recording is off for Tomoru"}
```

`message` 写进日志，app 按 `code` 显示自己的文字：

| code | 含义 |
|---|---|
| `no-permission` | 系统不让引擎听它的声音，或读取选中的文字 |
| `unsupported-locale` | 识别不支持这种语言 |
| `assets-failed` | 识别资源没下载下来 |
| `capture-failed` | 采集停止了，或者没能开始 |
| `model-failed` | 识别模型加载不了（`tomoru-asr`） |
| `runtime-failed` | 分辨说话人的运行库或模型加载不了（`tomoru-asr diarize`） |
| `internal` | 其他一切 |

出错后 `listen` 退出，所以采集或识别器失败就结束这次运行。是否重新开始由 app 决定。

### 一次性命令的回答

```json
{"type":"access","state":"granted"}
{"type":"app","id":"com.apple.Safari","name":"Safari","playing":true}
{"type":"locale","id":"ja-JP"}
```

- `access` 和 `request-access` 用一个 `access` 对象回答。它的 `state` 是 `granted`、`denied` 或 `unknown`（还没问过用户）。`screen-access` 和 `request-screen-access` 对屏幕录制做同样的回答，框选翻译需要它；系统把引擎的权限算作 app 的。在 Linux 的 Wayland 下，它们回答的是桌面的截图权限，引擎以 app 的身份（它的桌面条目 ID）申请：用户允许之前都是 `unknown`，拒绝过也一样，因为 `request-screen-access` 会忘掉拒绝并再问一次；GNOME 只在 app 拥有焦点时询问。`request-screen-access` 等用户回答后才回答，多晚都等：桌面借一次截图来询问，截下的图由引擎删掉。在 X11 下回答 `granted`。
- `locales` 对系统识别能听的每个 locale 发一个 `locale` 对象（macOS：`SpeechTranscriber.supportedLocales`），用 BCP 47 标签，然后退出；app 只让用户选这些语言作为说的语言。Apple 的 `zh-HK` 是粤语。`supportedLocale(equivalentTo:)` 不能用来判断支不支持：它对 `th-TH` 也有返回，而泰语并不在列表里。Windows 引擎没有识别，app 不会问它。
- `apps` 对每个可以单独收听声音的应用发一个 `app` 对象：在程序坞里有图标的运行中应用（Windows 上是在任务栏上有窗口的），以及任何正在播放声音的应用（`playing`），正在播放的排在前面。然后退出。
- Windows 收听播放的声音和截屏都不需要权限：几个权限命令都回答 `granted`。
- `select` 让用户框选屏幕的一部分，写成 PNG 存到 `--out`，发送它的位置，以 0 退出：`{"type":"area","x":1298,"y":654,"width":328,"height":106}`，单位是 app 摆放窗口用的屏幕点（DIP），从主显示器左上角算起，所以 `x` 和 `y` 可以是负数。Windows 上引擎按 MyGo 的方式换算像素：每块显示器从它左上角的像素乘以 96 再除以所有显示器里最小的 DPI 开始，往后按它自己的 DPI 算。像素乘以缩放比例的写法在旁边有另一种缩放的显示器时会有歧义。app 把译文显示在它旁边。按 Esc 取消：什么都不写，也不发。Windows 上引擎在所有屏幕上方显示各屏幕变暗的画面，用户在上面拖动（右键也能取消），结束时让 app 拿到键盘。macOS 上它运行系统的 `screencapture -i`，后者不告诉选区在哪：引擎在它运行时看鼠标左键和指针。单击（按空格之后，在那里是选一个窗口）不发送位置：译文显示在菜单栏图标下。app 用 SIGTERM 结束框选（Windows 上直接结束引擎进程）：引擎结束它运行的程序后退出。
- `selection-access` 用一个 `access` 对象回答能否读取其他 app 选中的文字：macOS 上是辅助功能权限，由用户在系统设置里打开（app 引导用户过去）；Windows 上总是 `granted`。Linux 上读 PRIMARY 选区：X11 下回答 `granted`；Wayland 下，桌面共享选区（`ext_data_control_manager_v1`）并能告诉指针位置（KWin 脚本）时回答 `granted`；GNOME 上通过 Tomoru 的 Shell 扩展读取（见下）；别处回答 `denied`，原因写在日志里。GNOME 上，引擎自带的扩展在运行时回答 `granted`；还没装或被关掉时回答 `unknown`；装好了但 GNOME Shell 要到下次登录才加载时回答 `relogin`；用户扩展被关掉或 Shell 运行不了它时回答 `denied`。`request-selection-access` 先安装扩展（装进 `$XDG_DATA_HOME/gnome-shell/extensions`）并打开它，再同样回答；别处它和 `selection-access` 一样回答。
- `watch-selection` 一直运行到 stdin 关闭（Linux 和 Windows 上收到 SIGTERM 也一样），然后以 0 退出。用户拖动或双击后松开左键时，它在引擎里读一次选中的文字（macOS：松开位置下面那个 app 的 AX `AXSelectedText`，或网页视图用的文本标记范围，这样在不拿焦点的窗口里拖动不会读到旧的选区；Windows：焦点元素的 UI Automation `TextPattern`），连同松开的位置一起发送，单位和 `area` 一样是点：`{"type":"selection","text":"チャプター7のボス戦","x":1280,"y":720}`。第一次什么都没读到时再读一次（刚变成活动的 app 常常回答得晚）；没有文字、是密码框、app 什么都不暴露，或者文字和这次点击第一次按下前选中的一样（比如拖动窗口标题栏）时不发送。它从不复制，也不碰剪贴板。任何按键按下和滚轮都会发送 `{"type":"dismiss","x":-1920,"y":40}`。没有权限时以 `no-permission` 失败。Linux 上它读 PRIMARY，从不读剪贴板。X11 下和 Windows 一样，靠 XInput 2 的原始按键事件和指针位置，再除以桌面的缩放比例。Wayland 下它看不到按键：PRIMARY 300 ms 不再变化时发送文字，位置是 KWin 报告的指针；PRIMARY 变化或清空、或不属于父进程（app）的窗口变成活动时发送 `dismiss`。GNOME 上由扩展在 GNOME Shell 里做同样的事，并等左键松开；按钮显示期间，任何鼠标键按下也会发送 `dismiss`。它通过 D-Bus 只发给这个引擎，没有引擎在监听时什么都不读。GNOME 关掉扩展时（锁屏期间就会），`watch-selection` 等它回来再接着监听。只由 `•` 或 `●` 组成的文字是密码框，会跳过；Chromium 会把密码框的明文放进 PRIMARY，所以那里跳不过。
- `pointer-access`、`request-pointer-access` 和 `watch-pointer` 只有 Linux 引擎有：别的系统和 X11 下 app 自己看得到指针，从不运行它们（X11 下 `pointer-access` 回答 `denied`，`watch-pointer` 以 `internal` 失败）。Wayland 下应用只能看到自己窗口上的指针，放行点击的字幕就永远不知道指针停在上面。`pointer-access` 在 Plasma 上 KWin 脚本能用时回答 `granted`；GNOME 上和 `selection-access` 一样通过同一个 Shell 扩展回答，但要求扩展的版本能跟随指针；别处回答 `denied`。GNOME 上两个 access 命令都会重装已打开的旧版扩展，GNOME Shell 加载新版之前回答 `relogin`，而 `selection-access` 仍按旧版回答 `granted`。`request-pointer-access` 和 `request-selection-access` 一样安装并打开扩展。
- `watch-pointer` 一直运行到 stdin 关闭或收到 SIGTERM，然后清理并以 0 退出。它立刻发送一次指针的位置，之后随移动发送，最多每 50 毫秒一次，最后一次总是指针停下的位置，单位和 `area` 一样是点：`{"type":"pointer","x":-1280,"y":900}`。GNOME 上由扩展在跟随期间通过 D-Bus 把 GNOME Shell 的指针只报告给这个引擎；Plasma 上由 KWin 脚本在 `cursorPosChanged` 时报告 `workspace.cursorPos`。GNOME 关掉扩展时它同样等待；KWin 停止时，它以 `internal` 失败。

## app → 引擎

### `finalize`

```json
{"type":"finalize","through":13.10}
```

要求识别器现在就把 `through` 之前的一切定稿，而不是等它自己的长停顿。app 只为 Apple 识别向 macOS 引擎发送它（`app/internal/asr/apple`），而且只在停顿中发送：临时结果不再变化时，以及中文在说话人停顿时。说话途中强制定稿会让识别器在那里结束这句话，插进标点，并丢掉或写坏词。

识别器做不到这一点的引擎忽略它。

## tomoru-asr

```
tomoru-asr serve --model <dir> --lang <auto|zh|en|ja|ko|yue> [--threads <n>]   解码一段段语音
tomoru-asr diarize --lib <dir> --model <file> [--gpu <n>] [--chunk <n>] [--right <n>] [--min <s>]   分辨说话人
```

`<dir>` 是一个下载好的模型（SenseVoice：`model.int8.onnx` 和 `tokens.txt`）。app 把语音切成段，每段在变长时和结束时请求解码（`app/internal/asr/batch`，[识别适配层](recognition_zh.md)）；tomoru-asr 只负责解码。

- **stdin** 承载 `decode` 命令，每条一段语音，16 kHz 单声道 16 位小端 PCM，base64 编码；其他命令忽略。stdin 关闭时退出。

  ```json
  {"type":"decode","id":"7","pcm":"AAD//wEA/38="}
  ```

- **stdout** 承载 `hello`（`"engine":"asr"`），然后每个 `decode` 按顺序回一个 `decoded`，`id` 相同：这段的 token，每个带从这段开头算起的时间，没有 `end`；还有它的 `lang`：`--lang` 给的语言，`auto` 时是 SenseVoice 听出的语言，没听出就没有这个字段。SenseVoice 在中文、粤语、日语词之间插的空格已去掉。

  ```json
  {"type":"decoded","id":"7","tokens":[{"text":"Hello","start":0},{"text":".","start":0.48}],"lang":"en"}
  ```

- `diarize` 在运行时加载 NeMo-Speech.cpp 的运行库（purego，所以没有 Vulkan 的机器上别的命令照样能起），流式跑一个 Sortformer 模型：`diarize` 命令携带与 `decode` 相同的 16 kHz 单声道 PCM，每次换人发一条 `speaker`，带换人的时刻。只有新说话人单独说满 `--min` 秒（默认 0.4）才算换人，压着别人说或者只附和一句不算。加载成功后发一条 `ready`；第一次加载要几秒。

  ```json
  {"type":"diarize","pcm":"AAD//wEA/38="}
  {"type":"speaker","t":9.1,"speaker":2}
  {"type":"ready"}
  ```

- 它的 `error` code 是 `model-failed`、`runtime-failed`（`diarize`）和 `internal`（无效的 JSON、格式错误的 PCM 或读输入出错），出错即退出。

## 回放

一次 `listen` 运行的引擎 stdout，是 app 看到的一切的完整记录：结果和时钟，按顺序。存成文件后，可以在 Go 测试里通过断句器回放，不需要音频和引擎。断句器的改动就是这样做回归测试的（`app/internal/segment/testdata/`）。

## 版本

只有旧版 app 会读错的改动才提高 `protocol`。加字段或加类型不改它。

## 契约检查

`protocol/fixtures.json` 是共享的 v1 契约：合法的生产者记录、握手失败、可选的 token 时间、空的定稿结果、音频时钟、时间零点的 voice-off、向前兼容的字段和事件、出错终止，以及 stdin 命令。两个 Go module 在协议测试里加载它。ASR 的测试还验证 EOF 时的冲刷和格式错误的输入；app 的测试启动真实的子进程，验证正常 EOF、强制关闭、写入阻塞和协议失败。

Go 引擎的测试（`engine/shared`，在任何电脑上都能运行）用同样的 fixtures 检查它们的生产者和命令读取。

Swift 验证器把生产代码的 `Protocol.swift` 和 `engine/mac/Tests/ProtocolContract.swift` 一起编译。它用同样的 fixtures 检查有类型的生产者构造函数，并经过生产代码的命令解码器测试 stdin EOF。它只需要 Foundation，不需要音频权限或下载的模型。仓库的检查命令运行这个验证器，并构建完整的 macOS 引擎，从而检查所有协议调用点。

资源查找不在这个协议客户端里。桌面和评测的入口提供显式的资源根目录；客户端和契约检查不依赖 UI 框架。
