# Aquila · 实时翻译耳机 Demo

一个低延迟的实时翻译系统，支持云端翻译和离线翻译两种模式。

## 功能特性

- **流式翻译**：边说边译，不等对方说完就输出
- **语音识别**：使用 Web Speech API 实现实时语音识别
- **语音合成**：翻译结果自动语音播报
- **双模式支持**：
  - 云端翻译：豆包/阿里云/百度翻译 API
  - 离线翻译：Argos Translate 本地模型
- **WebSocket 实时通信**：低延迟的双向通信

## 快速开始

### 1. 安装依赖

```bash
cd backend
pip install -r requirements.txt
```

### 2. 启动服务器

```bash
cd backend
python main.py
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

```
Aquila/
├── frontend/
│   └── index.html      # 前端页面（HTML + CSS + JS）
├── backend/
│   ├── main.py         # FastAPI 后端服务
│   ├── requirements.txt # Python 依赖
│   └── translators/
│       ├── __init__.py
│       ├── base.py          # 翻译器基类
│       ├── cloud_translator.py   # 云端翻译
│       └── offline_translator.py # 离线翻译
└── README.md
```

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