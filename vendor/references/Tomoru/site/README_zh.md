# 官网

[English](README.md)

<https://tomoru.acane.dev>，用 Cloudflare Workers 的静态资源托管，下载由 `worker.js` 处理。

- `src/`：页面模板；`src/partials/`：各页共用的片段（页头、页脚、图标、作者的 JSON-LD）。
- `locales/`：页面文字，每种语言一个文件，`zh-Hans.json` 是源。`locales/help/` 以同样方式放帮助页的文字。
- `public/`：样式、脚本、图片等静态文件。`build.mjs` 把页面、`sitemap.xml`、`llms.txt` 和 `robots.txt` 写到这里，不进仓库。
- `build.mjs`：按语言生成页面，不依赖任何包。`wrangler dev` 和 `wrangler deploy` 之前，Wrangler 会先运行它。

在这里运行 `npx wrangler dev` 查看网站，`src/` 和 `locales/` 改了会自动重新生成。推到 `main` 就会部署（`.github/workflows/site.yml`）。

## 页面

页面里的 `{{key}}` 取自对应语言的文件，可以含 HTML；`{{key|plain}}` 是去掉标签的纯文本，用在属性和标题里；`{{key|json}}` 是 JSON，用在脚本里。`{{$name}}` 由 `build.mjs` 按页面和语言生成：`$lang`、`$url`、`$home`、`$homeUrl`、hreflang 链接和语言菜单。`{{>name}}` 放入 `src/partials/name`。`main.js` 的文字从页面的 `#strings` 读（`js` 这一组）。

首页的演示是用 HTML 画的录屏：每个 `.studio` 按 `--w`、`--h` 的尺寸排好画面，`studio.js` 把它缩放进页面，看得见时按脚本播放（光标、点击、镜头推近、按键）。HTML 里写的是没有脚本或要少动时显示的那一帧；画面里 app 界面的文字跟 `app/locales/` 里的一致。

直播演示里的主播是用 [Rev2D](https://github.com/RevStudio/Rev2D) 绑好的 Tomoru，渲染成 `assets/vtuber.mp4`：每帧并排三格，平时、说话和透明遮罩，`studio.js` 用 WebGL 合成，说一句话时显示说话那格。

`/llms.txt` 由 `src/llms.txt` 生成：给语言模型看的一段短的事实说明，版本号取自 `app/mygo.json`。网站地址只写一处，是 `build.mjs` 里的 `site`：页面用 `{{$site}}`，`src/llms.txt` 和 `src/robots.txt` 用 `{{site}}`。`app/design_test.go` 检查 `public/styles.css` 的颜色和 app 的浅色色板一致。

页面列在 `build.mjs` 里。帮助页 `/help/install/` 和 `/help/offline/` 还要用 `locales/help/<语言>.json`，放在 `help` 键下，只在这个文件完整的语言里生成，目前是简体中文、繁体中文、英文、日文和韩文；它们的 hreflang、语言菜单和 sitemap 也只列这些语言。帮助页的内容跟着 app 走：app 改了模型、大小、设置项名称或权限时，对照代码一起改。

### 贡献者

`/contributors/` 是维护者以外、issue 或 PR 进了某个版本的人的片尾名单。`credits.mjs` 从 `app/CHANGELOG.md` 每一条的 `[#N](…) by @login` 读出他们：每个人的每个 issue（或 PR、提交）算一条，放在它最早进入的版本下，链接是那一条的 issue 和改动；`## Unreleased` 下的条目要等这一节改成版本号才显示。每条做了什么是 `locales/contributors/<语言>.json` 里 `credits` 下的一句短话，键是小写的 `<login>-<编号>`（`gboxer-172`）；changelog 写了某人而简体中文里没有这句话，或者有一句话却对不上 changelog 里的任何人，构建就会停下。名单的滚动在 `contributors.js` 里；没有脚本或要少动时，它就是一张普通的列表。构建还会写出 `staff/`，就是 README 里“贡献者”下面那张横幅：每个人的头像和名字，issue 和 PR 多的在前（一样多时最近的在前），一个 PR 一个橙点，一个 issue 一个圈。README 里的一张图只能有一个链接，图里面也加载不了别的图片，所以横幅切成了小块：每个人一块，链接到他的主页，其余的链接到这个页面；头像在构建时下载并嵌进去，下载失败的画成首字母。构建会改写 `README.md` 和 `README_zh.md` 里的那一行，发版时一起提交。

## 下载

`/download/mac`、`/download/windows`、`/download/windows-arm64`、`/download/linux` 和 `/download/linux-arm64` 给出对应系统最新的安装包（Linux 是 Debian 包）。中国大陆访问 GitHub 常常很慢，那里的访客从 R2 存储桶 `tomoru-releases` 下载，别处的跳到 GitHub Release。`?from=github` 或 `?from=cloudflare` 指定来源，供下载按钮下面那一行用。`main.js` 把按钮指向访客的系统，Arm 的 Windows 或 Linux 电脑给 arm64 安装包；没有它时按钮打开最新版本的 Release 页面。

定时触发器每半小时把 GitHub 上最新发布的版本（不含草稿和预发布）的安装包复制进存储桶，按它的 `SHA256SUMS` 校验，然后把 `latest.json` 换成它，上一版留着，让正在下载的人下完。本地运行 `npx wrangler dev`，再 `curl "localhost:8787/cdn-cgi/handler/scheduled"` 就能跑一次复制。

## 语言

简体中文在 `/`；繁体中文、英文、日文、韩文在 `/zh-hant/`、`/en/`、`/ja/`、`/ko/`。每种语言的文件和 `zh-Hans.json` 键完全相同。`null` 表示还没翻译：还有 `null` 的语言不会生成，也就不上线、不出现在语言菜单里。缺键、多出不认识的键、有键没有页面用到，都会让生成失败。

改文字时，已上线的每种语言都要一起改；改帮助页文字时，有帮助页的每种语言都要一起改。加新语言要改 `build.mjs` 里的列表和 `.gitignore`，放在单独目录里的新页面也要加进 `.gitignore`。
