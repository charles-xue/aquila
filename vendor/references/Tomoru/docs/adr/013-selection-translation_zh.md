# ADR 013：划词翻译

[English](013-selection-translation.md)

日期：2026-11-29。状态：已采纳。

## 背景

[#6](https://github.com/ACAne0320/Tomoru/issues/6) 要求翻译用户在其他 app 里选中的文字。这类工具通常模拟 Cmd+C 或 Ctrl+C 再读剪贴板：这会给另一个 app 发按键（在终端里可能中断程序），和用户自己的复制抢剪贴板，还得事后恢复。它们也会在用户开口之前就把每次选中的文字发给翻译。

spike 测了系统辅助功能接口不复制能读到什么。macOS 上，AX 能在浏览器、Electron app 和预览里读到选区，在 Telegram 和自己绘制文字的终端里读不到；app 刚变成活动时第一次读常常失败，第二次能读到；选区的边界经常不对。Windows 上，UI Automation 的 `TextPattern` 在记事本、Chrome、Word、Windows Terminal 和 Edge 的 PDF 阅读器里约 16 ms 读到，并且能识别密码框。

## 决定

1. 每次拖动或双击后松开左键时，引擎读一次选区，150 ms 后再试一次，连同松开的位置发给 app（`watch-selection`，见[引擎协议](../engine-protocol_zh.md)）。它从不复制。接口读不到的地方不出按钮；跳过密码框和 macOS 的安全输入。不监听键盘选区。
2. 文字留在 app 里，直到用户点按钮，才发给当前场景的翻译引擎（`c.Active(MT)`），或在划词翻译窗口里选的引擎（`Prefs.SelectionMT`，选回默认前一直记住；它翻译不了时窗口说明原因，不换别的引擎），译成图片用的语言（`ImageTgt`）。窗口里改语言会同时改这两处。不发送源语言：模型自己识别。不限制长度：显示引擎自己的错误。
3. 按钮和窗口放在松开的位置，而不是选区边界，因为 AX 常常给错。按钮是不激活的面板（`ShowInactive`），另一个 app 保留焦点和选区；它一直留到下一次选中，或在别处按下、右键、滚轮时关掉，没有时间限制。
4. 划词翻译窗口把焦点让给其他 app 时关闭，让给 Tomoru 自己的窗口或菜单时不关（`mygo.FocusedWindow`），这样它的语言和引擎菜单能用。
5. 选中的文字是书面文字，不是语音：`translate.Request.Written` 去掉提示词里的字幕风格，要求保留段落和换行，并给请求至少两分钟，因为云端引擎给一行字幕的 8 s 会截断一整页。
6. macOS 上需要辅助功能权限，和屏幕录制一样用系统设置的拖动面板（`permissionflow`）引导。Windows 不需要权限。Linux 也不需要，但不是每个桌面都共享选区：引擎回答 `denied` 时，设置和引导会说这个桌面不让 Tomoru 读取。GNOME 上设置和引导会提供安装 Tomoru 的 Shell 扩展（`unknown`），装好后请用户注销再登录（`relogin`）。
7. 默认关闭：读取每次选区，哪怕只在本机，也应由用户决定。首次引导在图片之后给它一步，可以跳过。这一步右边是一段用识别语言写的 Wiki 词条，可以真的选中，并用选定的引擎翻译。选区由引导自己读取，因为 Tomoru 自己的文字不向辅助功能暴露选区；按钮在指针松开选区时出现（`Element.Selecting`），和别的 app 一样。
8. Linux 上引擎读 PRIMARY，app 选中文字时就会设置它，所以不用复制。X11 下和 Windows 一样看按键。Wayland 不让 app 看到别的 app 的按键和指针：Plasma 上引擎通过 `ext_data_control_manager_v1` 读 PRIMARY，它 300 ms 不再变化时出按钮（GTK 和 Chromium 在拖动的每次移动时都会设置它），并用 KWin 脚本问指针在哪。这个协议的几张表直接写在引擎里，而不是生成的，这样构建不需要 `wayland-scanner` 和协议文件。GNOME 两样都不提供，而且在那里只有 GNOME Shell 能看到别的 app 的指针和按键，所以引擎自带一个 Shell 扩展（`engine/linux/gnome/extension`）。它是 Tomoru 唯一的 Shell 扩展，凡是需要 GNOME Shell 的功能都用它（uuid `tomoru@acane.dev`，在 GNOME 的“扩展”应用里叫 Tomoru）。引擎在用户点击后装进用户的扩展目录，而不是通过 extensions.gnome.org：它随 Tomoru 发布和更新。GNOME 只在登录时加载新扩展，所以要重新登录一次；扩展元数据里的 `version` 用来分辨旧扩展和引擎自带的这个。已打开的旧版在下次检查权限时被替换；每种用途只要求最早具备它的版本，所以下次登录加载新版之前，划词照常用旧版（版本 2 能跟随指针，见 ADR 008 第 22 条）。扩展只在有引擎请求时才监听 PRIMARY，和 Plasma 一样在左键松开后出按钮；GNOME Shell 收不到发给 app 窗口的事件，所以只在按钮显示期间轮询按键，直到第一次按下。它只把选区发给请求的那个引擎，不广播到整条总线。

## 后果

- 不暴露辅助功能文字的 app（macOS 上的 Telegram、部分游戏和终端）不出按钮。用键盘选中也不出。
- 统计里划词单独一栏，图片也是，按引擎记次数、划词字数、Token 和出译文的时间，从不记内容。
- 不点鼠标直接打字替换选区时，按钮留到下一次按下鼠标。
- Linux 上 Chromium 会把密码框的明文放进 PRIMARY；引擎分不出它和别的文字，所以选中的密码也会出按钮。用户不点它，它就留在 app 里。
- Wayland 下保留选区的点击和滚轮不会关掉按钮：引擎只看得到 PRIMARY 变化和窗口变成活动。GNOME 上点击会关掉它。
- Wayland 下用键盘选中，选区稳定后也会出按钮。
- 扩展列出它能运行的 GNOME 版本（`shell-version`）；每个新的 GNOME 版本都要加进去，否则 Shell 不加载它，引擎回答 `denied`。会话总线上的任何 app 都能向扩展要选区，就像 Plasma 上任何 app 都能用 data-control、X11 下都能读 PRIMARY 一样。
- 关掉划词翻译不会卸载扩展，它闲着不做事；可以在 GNOME 的“扩展”应用里删掉。
