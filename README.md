# Aquila · 实时翻译耳机 Demo

一个低延迟的实时翻译系统，支持云端翻译和离线翻译两种模式。

## 功能特性

- **流式翻译**：边说边译，不等对方说完就输出
- **语音识别**：使用 Web Speech API 实现实时语音识别
- **语音合成**：翻译结果自动语音播报
- **双模式支持**：
  - 云端翻译：豆包/阿里云/百度翻译 API（填凭证走真实接口，未配置自动降级 MyMemory，零配置可用）
  - 离线翻译：Argos Translate 本地模型
- **WebSocket 实时通信**：低延迟的双向通信
- **双向同传房间**（`/ws/conference`）：两人加入同一房间，各自设定源/目标语言，一方说话后按对方语言实时互译并播报，附双语会话记录
- **专业术语表**：按语言对配置「原文→期望译文」，翻译时用掩码占位保证术语不被模型改写，SQLite 持久化
- **翻译历史**：每次翻译自动入库，可查询/清空（前端「历史」标签页）

## 快速开始

### 1. 安装依赖

```bash
pip install -r requirements.txt
```

### 2. 启动服务器

```bash
python apps/server/main.py
# 或：scripts/start.sh（macOS/Linux）、scripts/start_win.ps1（Windows）
```

服务器将在 http://localhost:8002 启动。

### 3. 打开浏览器

访问 http://localhost:8002 即可使用。

## 使用方法

### 文字翻译
1. 在输入框输入文字
2. 点击"发送"或按 Enter 键
3. 查看翻译结果

### 语音翻译
1. 点击 🎤 按钮开始录音
2. 对着麦克风说话
3. 系统会实时识别并翻译
4. 再次点击按钮停止录音

### 切换翻译模式
- **云端翻译**：使用云端 API，翻译质量高，需要网络
- **离线翻译**：使用本地模型，保护隐私，无需网络

## 项目结构

按 Polaris 同款 **Monorepo（`apps/` + `packages/`）+ DDD 分层** 组织，详见 `docs/STRUCTURE.md`：

```text
Aquila/
├── apps/
│   ├── server/                  # 可运行后端应用（interfaces 层）
│   │   ├── main.py              # 启动入口（uvicorn :8002）
│   │   └── aquila_api/          # app.py 路由 + config.py 路径配置
│   └── web/index.html           # 单页前端（HTML + CSS + JS）
├── packages/core/aquila/        # 可复用核心库（无需安装即可 import）
│   ├── domain/                  # 领域层：BaseTranslator / BaseTTS 抽象
│   └── infrastructure/          # 基础设施层：translators + tts 实现
├── data/                        # 运行时数据（git 忽略）
├── vendor/                      # 上游第三方源码（只读占位）
├── scripts/                     # 跨平台启动脚本
├── docs/                        # 设计文档
├── requirements.txt             # 顶层统一依赖
└── README.md
```

分层依赖方向：`apps/server`（接口） → `aquila.infrastructure`（适配器） → `aquila.domain`（抽象）。

## 接入真实翻译 API

### 阿里云机器翻译

1. 注册阿里云账号并开通机器翻译服务
2. 获取 AccessKey
3. 在 `cloud_translator.py` 中配置：

```python
# TODO: 填写你的 AccessKey
access_key_id = "YOUR_ACCESS_KEY_ID"
access_key_secret = "YOUR_ACCESS_KEY_SECRET"
```

### 百度翻译

1. 注册百度翻译开放平台账号
2. 创建应用获取 App ID 和密钥
3. 在 `cloud_translator.py` 中配置

### 豆包/字节跳动

联系字节跳动获取 API 接入权限。

## 启用离线翻译

取消 `requirements.txt` 中的注释：

```
argostranslate>=1.8.0
```

然后重新安装依赖：

```bash
pip install -r requirements.txt
```

首次使用时会自动下载语言包（约 100-200MB/语言对）。

## 新增 API

| 接口 | 说明 |
|------|------|
| `GET /history?limit=&offset=` | 翻译历史（最新在前） |
| `DELETE /history` | 清空历史 |
| `GET /glossary?source_lang=&target_lang=` | 查询术语表 |
| `POST /glossary` | 新增术语 `{source, target, source_lang, target_lang}` |
| `DELETE /glossary/{id}` | 删除术语 |
| `POST /glossary/reload` | 重新加载术语掩码 |
| `WS /ws/conference` | 双向同传房间：首帧 `{type:join, room, name, source_lang, target_lang, mode}`，随后 `{type:text, text}` |

## 运行测试

```bash
.venv/Scripts/python.exe -m unittest discover -s packages/core/aquila/tests -v
.venv/Scripts/python.exe -m unittest discover -s apps/server/tests -v
```

## 技术栈

- **后端**：Python + FastAPI + WebSocket
- **前端**：HTML5 + CSS3 + JavaScript
- **语音识别**：Web Speech API
- **语音合成**：Web Speech API
- **翻译**：
  - 云端：阿里云/百度/豆包 API
  - 离线：Argos Translate (OpenNMT)

## 延迟优化建议

1. **使用 WebSocket**：避免 HTTP 请求开销
2. **流式处理**：边识别边翻译，不等待完整句子
3. **本地缓存**：缓存常用翻译结果
4. **预测翻译**：基于上下文预测翻译结果

## License

MIT