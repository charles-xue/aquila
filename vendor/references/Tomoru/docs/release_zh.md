# 发布

[English](release.md)

怎样为 macOS、Windows 10 和 11（x64 和 arm64）和 Linux（x64 和 arm64）构建并发布 Tomoru 的一个版本，让已安装的 app 更新到它。

贡献者在本机打包时，使用 [开发签名方式](development_zh.md#工具与启动)。下文的证书和更新密钥用于正式发布。

## 一次性准备

- **签名证书**：登录钥匙串里的「Tomoru Self-Signed」，备份（`.p12` 和它的密码）放在仓库以外。每个版本都必须用同一张证书签名：macOS 把「系统录音」权限绑定在证书上，换了证书就会再向用户要一次权限。
- **更新密钥**：`mygo-update.key`，用 `go tool mygo keygen` 生成，放在仓库以外（下面的命令假定在 `~/.config/tomoru/update-keys/`）。已安装的 app 只接受用它签名的更新，所以要在密码管理器里留一份：丢了它，所有已安装的 app 就再也收不到更新。它的公钥是 `app/mygo.json` 里的 `updates.publicKey`。
- **GitHub secret**，发布 workflow（`.github/workflows/release.yml`）用它们签名：

  ```sh
  base64 -i tomoru-signing.p12 | gh secret set MACOS_CERTIFICATE
  gh secret set MACOS_CERTIFICATE_PASSWORD   # .p12 的密码
  gh secret set MYGO_UPDATER_PRIVATE_KEY < ~/.config/tomoru/update-keys/mygo-update.key
  ```
- **ModelScope token**：ModelScope 账号 `ACAne0320` 的访问令牌，给 [NeMo-Speech.cpp 镜像](#nemo-speechcpp-镜像) 用：`gh secret set MODELSCOPE_API_TOKEN`。

## 每次发布

1. 改版本号之前，先在每个平台上测 `main`：上次发布以来写明某个平台没测的 PR，在那个平台上补测，并按用户的用法试一遍这次发布改了的地方。发现问题先修。tag 在这之后才打，这样现在发现的问题不会浪费一个版本号。
2. 在 `app/mygo.json` 里设版本号，把 `app/CHANGELOG.md` 里的 `## Unreleased` 改成这个版本号（`## 0.1.1`）。这一节就是这个版本的更新说明，GitHub 的 release 页面和 app 的更新窗口都显示它：先用几句话总结这个版本带来了什么，再把各条分到 `### New`、`### Improved`、`### Fixed` 下面（没有的就不写）。用户能感觉到的 PR 在合并时就把自己那一条写进 `## Unreleased`（没有这一节就新建），所以这里只写开头的几句话，再对照上次发布以来的 PR 检查各条。每一条写相对上一个版本的变化。PR 改的如果是还没发布的东西（比如新功能），就按最终行为改写那一条，并加上自己的 PR 链接，不另起一条。改动要用户操作才能生效时，条目写明做什么、在哪里做：默认关闭的功能写在哪里打开。每一条末尾先链接到它解决的 issue，再链接到它的 PR，没有 PR 就链接到它的提交，并用 `@` 写出提 issue 的人和做出改动的人（维护者本人不写）：`([#169](https://github.com/ACAne0320/Tomoru/issues/169) by @Axianixx, [#170](https://github.com/ACAne0320/Tomoru/pull/170))`。PR 的作者和它关闭的 issue：`gh pr view 170 --json author,closingIssuesReferences`。每个写出名字的人，在官网的 [贡献者页](../site/README_zh.md#贡献者) 上有一句话：用一句短话说他做了什么，写进 `site/locales/contributors/` 的每种语言；缺了哪一句，官网构建就会停下。然后运行 `node site/build.mjs`，把它改写的 README 那一行一起提交，新的人就加进了横幅。
3. 提交到 `main`，等 Checks 和 Tests 通过。
4. 推送这个版本的 tag：

   ```sh
   git tag v0.1.1
   git push origin v0.1.1
   ```

   Release workflow 检查 tag 和版本号一致、changelog 里有这一节，用这一节作说明创建草稿 release（每条折行的条目接成一行，因为 GitHub 会在说明的换行处断行），后面接安装包的下载链接（GitHub 的，以及给中国大陆用的官网链接），再接 New contributors：这一节为 pull request 或提交署名、或为 issue 署名的人里，此前各节没有为同一类署名过的，分两组列出。然后同时在 macOS、Windows x64 和 arm64（MSYS2）、Linux x64（Ubuntu 22.04）和 arm64（Ubuntu 24.04）上构建：`scripts/setup.sh`、许可证发布检查，再 `go tool mygo build`，签名 app 和更新包，把安装包和更新包上传到草稿。最后一个任务合并各构建的 `SHA256SUMS`，上传它、安装脚本和更新清单。全程约 7 分钟。带连字符的 tag（`v0.2.0-beta.1`）发成预发布版。某个平台失败时，点「Re-run failed jobs」重新构建它，上传到同一个草稿，再重新合并校验和。
5. 发布前先试用草稿里的文件。在 Mac 上用 `tomoru-<version>-arm64.dmg`：首次运行的权限、用 Apple 和本地识别听真实的声音、换语言和场景、快捷键、字幕位置、慢翻译之后的字幕记录、重开后的设置，以及工作中途退出。在 Windows 11 x64 上用 `tomoru-setup-<version>-amd64.exe`：从头走一遍引导、收听全部声音和单个应用、托盘的面板、快捷键、框选翻译、本地翻译模型，以及翻译中途退出。在 Linux x64 上，GNOME 和 KDE 各一遍，用 `install.sh` 装的和 `tomoru_<version>_amd64.deb`：从头走一遍引导、收听全部声音、托盘的菜单和面板、快捷键、框选翻译、本地翻译模型，以及翻译中途退出。在 Linux arm64 上，用 arm64 机器或虚拟机：`install.sh` 装的和 `tomoru_<version>_arm64.deb`，从头走一遍引导，收听全部声音出字幕。Windows arm64 没有测试机，它的安装包按 workflow 构建的原样发布。确认每个平台都能找到随包的引擎和库，且 `licenses/` 里有它们的 [许可证正文和声明](third-party-licenses_zh.md)：许可证检查只看打包前的资源，不看安装包。
6. 上面每个平台都测过了，才在 GitHub 上发布草稿。哪个平台的机器暂时不在，就等它：发布出去的版本一天之内就会到已安装的 app 上。已安装的 app 在启动后不久检查一次，之后每天一次，那时就会发现它。半小时内官网会把它的安装包复制到 R2，下载按钮随之给出新版（[site/README_zh.md](../site/README_zh.md)）。

## 手动构建

不用 workflow 时，每个平台在 `gh` 已登录、更新密钥放在 `~/.config/tomoru/update-keys/` 的电脑上构建；`go tool mygo build -upload` 上传到这个版本的草稿 release，没有就创建一个。在 Mac 上（证书在登录钥匙串里）：

```sh
scripts/setup.sh
scripts/package-licenses.sh --release-check darwin-arm64
cd app
MYGO_UPDATER_PRIVATE_KEY="$(cat ~/.config/tomoru/update-keys/mygo-update.key)" go tool mygo build -upload
```

在 Windows 11 上，用 MSYS2 的 MINGW64 终端（arm64 上用 CLANGARM64），工具见 [开发指南](development_zh.md#windows)，另需 `diffutils`（`pacman -S diffutils`）；安装包用的 NSIS 由 MyGo 第一次构建时自己下载：

```sh
export PATH="$PATH:/c/Program Files/Go/bin"
scripts/setup.sh
scripts/package-licenses.sh --release-check windows-amd64   # 或 windows-arm64
cd app
MYGO_UPDATER_PRIVATE_KEY="$(cat ~/.config/tomoru/update-keys/mygo-update.key)" go tool mygo build -upload
```

在 Linux x64 上，用 Ubuntu 22.04 构建，这样产物在它和更新的系统上都能运行（arm64 用 Ubuntu 24.04，llama.cpp 的 arm64 版需要它），工具见 [开发指南](development_zh.md#工具与启动)：

```sh
scripts/setup.sh
scripts/package-licenses.sh --release-check linux-amd64     # 或 linux-arm64
cd app
MYGO_UPDATER_PRIVATE_KEY="$(cat ~/.config/tomoru/update-keys/mygo-update.key)" go tool mygo build -upload
```

之后 `build/darwin-arm64/` 里有 app、磁盘映像、更新包、相对之前版本的增量包、`update-darwin-arm64.json` 和 `install.sh`；`build/windows-<arch>/` 里有 `Tomoru.exe` 和旁边的 `bin/`、`vad/`、`licenses/`，以及安装包；`build/linux-<arch>/` 里有 `tomoru` 和旁边同样的几个目录、它的 `tar.gz`（`install.sh` 和更新程序安装的就是它），以及 Debian 包。Windows 版没有签名：SmartScreen 会在第一次启动时警告（点「更多信息」，再点「仍要运行」）。

## 用户第一次要做的

app 有签名但没有公证：macOS 会在第一次启动时拦下它。在下载页上写明：

> 打开 Tomoru。macOS 提示无法验证它时，打开 系统设置 › 隐私与安全性，点 Tomoru 旁边的「仍要打开」。

Linux 上没有东西拦它。它的 Debian 包不会自己更新：写明用 `install.sh` 装的会。

更新不需要用户做什么：更新程序检查它们的签名，app 的证书不变，权限也就保留。

## NeMo-Speech.cpp 镜像

[ModelScope 镜像](https://modelscope.cn/models/ACAne0320/NeMo-Speech.cpp) 存着 [NeMo-Speech.cpp](https://github.com/NVIDIA/NeMo-Speech.cpp) 的各个版本，给连 GitHub 慢的用户下载。`.github/workflows/mirror-nemo-speech.yml` 负责让镜像跟上：每天一次，把镜像里还没有的版本上传上去（CUDA 版本除外），每个文件先和 GitHub 给的摘要核对（`scripts/nemo-speech-mirror/`）。想马上镜像某个版本，就手动运行这个 workflow：`gh workflow run mirror-nemo-speech.yml -f tag=v0.3.0`。把 app 换到 NeMo-Speech.cpp 的新版本是另一回事：镜像只负责让文件可以下载。
