# 直播同传与 OBS 透明字幕源（Browser Source）

[解决方案索引](../README.md) · [English](README.en.md)

## 进程外防崩溃 OBS 浏览器字幕源

与运行在 OBS 进程内部、容易因音频设备或推理异常导致推流崩溃的原生 C++ 插件不同，Luna Translator 将实时同传运行在**进程外的独立 Go 中继服务**中，并通过只读字幕广播通道（`/ws/overlay`）向零依赖透明字幕页（`/overlay`）实时推送双语字幕：

- **内置路由**：`GET /overlay`（及 `GET /api/overlay`），由部署实例直接提供，无需额外配置跨域。
- **独立参考文件**：[`obs-overlay/index.html`](obs-overlay/index.html)（与后端内置字幕页完全一致）。
- **只读且无音频泄露**：`/ws/overlay` 使用可随时轮换/吊销的 `ov-...` 只读令牌，支持断线自动重连与近期字幕回放、按 `?lang=...` 过滤目标语种，绝不向 OBS 暴露原始音频或模型密钥。

### 2 分钟接入 OBS Studio

1. **启动 Luna Translator 自托管实例**（如通过 `./start.sh` 或 `docker compose` 启动在 `http://localhost:8088`）。
2. **登录并生成只读字幕令牌**：

   ```bash
   ACCESS_TOKEN=$(curl -sS -X POST http://localhost:8088/api/community/login \
     -H 'Content-Type: application/json' \
     -d '{"password":"YOUR_ADMIN_PASSWORD"}' | jq -r '.accessToken')

   curl -sS -X POST http://localhost:8088/api/overlay/token \
     -H "Authorization: Bearer ${ACCESS_TOKEN}"
   ```

   返回结果包含 `token`、`overlayPath`（`/overlay?token=ov-...`）与 `wsPath`（`/ws/overlay?token=ov-...`）。
   - 轮换令牌（立即断开旧字幕源）：`POST /api/overlay/token` 传 `{"rotate":true}`
   - 立即吊销令牌：`DELETE /api/overlay/token`

3. **在 OBS Studio 中添加“浏览器（Browser Source）”**：
   - **URL**：`http://localhost:8088/overlay?token=ov-YOUR_TOKEN&lang=en&fontSize=36&maxLines=2`
   - **宽度**：`1920` · **高度**：`300`（置于画面底部字幕区）
   - **自定义 CSS** 保持默认为空即可自动透明叠加。
   - 尚未配置 API Key 时，可先用 `http://localhost:8088/overlay?demo=1`（或本地打开 [`obs-overlay/index.html`](obs-overlay/index.html) 加 `?demo=1`）实时预览字幕动效与排版。

4. **开始同传**：在连接到同一实例的 Web / macOS / iOS / Android 客户端中开始同传，原文与译文字幕即会实时推送到 OBS。

### URL 参数说明

| 参数 | 默认值 | 可选值 / 范围 | 说明 |
| --- | --- | --- | --- |
| `token` | *（非 `demo=1` 必填）* | `ov-...` | 由 `POST /api/overlay/token` 生成的只读字幕令牌。 |
| `lang` | *（全部目标语种）* | `en`, `ja`, `ko`, `zh` 等 | 仅展示单个目标语种，便于多语种 OBS 场景分屏显示。 |
| `fontSize` | `34` | `16`–`96` | 译文字号（px），原文字号自动按 `0.64x` 缩放。 |
| `maxLines` | `2` | `1`–`6` | 屏幕最多同时显示的字幕条数。 |
| `showSource` | `1` | `1` / `0` | `1` 显示双语（原文 + 译文），`0` 仅显示译文。 |
| `bg` | `pill` | `pill`, `transparent`, `bar`, `chroma` | 半透明圆角卡片、纯透明描边文字、通栏底条或 `#00b140` 绿幕抠像背景。 |
| `align` | `bottom` | `bottom`, `top` | 字幕贴合浏览器源底部或顶部。 |
| `fadeSec` | `18` | `0`–`300` | 静音 N 秒后自动淡出（设为 `0` 关闭自动淡出）。 |
| `status` | `0` | `0` / `1` | `1` 在右上角常驻显示轻量连接状态圆点。 |
| `demo` | `0` | `0` / `1` | `1` 启动内置双语流式字幕预览，无需后端令牌即可调试版式。 |

---

## 同步输出独立翻译音轨

- 若仅需**双语直播字幕**，OBS 浏览器源开箱即用，无需额外音频路由。
- 若需在 Twitch / YouTube Live / B 站同步输出**独立译音轨道**，可将 Luna 客户端的译音输出通过虚拟声卡（macOS 使用 BlackHole，Windows 使用 VB-CABLE）送入 OBS 独立音轨完成混音与同步。原生多音轨辅助能力进展见 [Issue #61](https://github.com/VUILabsAI/Luna-Translator/issues/61)。

上线前建议验证原音与字幕同步、暂停再开播、断流重连与长直播会话切换。[单路 v3 示例](../classroom/README.md) · [同传 v3 音频与事件](https://doc.vuilabs.cn/api-reference/realtime-interpretation/#发送音频与读取结果)
