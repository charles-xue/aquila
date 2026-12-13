# Aquila 目录结构

按 Polaris Monorepo（`apps/` + `packages/`）架构分层组织：

```text
.
├── apps/                        # 可独立运行/部署的应用入口
│   ├── server/                  # FastAPI 翻译后端（interfaces 层）
│   │   ├── main.py              # 启动入口（uvicorn :8002）
│   │   └── aquila_api/          # app.py 路由 + config.py 路径配置
│   └── web/                     # 单页前端（HTML + CSS + JS，index.html）
├── packages/                    # 被多个 app 复用的 Python 核心库
│   └── core/aquila/             # PEP 420 风格，无需安装即可 import
│       ├── domain/              # 领域层：BaseTranslator / BaseTTS 抽象（端口）
│       └── infrastructure/      # 基础设施层：translators + tts 具体实现（适配器）
├── data/                        # 统一运行时数据（缓存/配置，git 忽略）
├── vendor/                      # 上游第三方源码（只读，当前为空占位）
├── scripts/                     # 跨平台启动脚本
├── docs/                        # 设计文档与本结构说明
├── requirements.txt             # 顶层统一依赖
└── README.md
```

## 分层依赖方向

`apps/server/aquila_api`（接口） → `aquila.infrastructure`（适配器） → `aquila.domain`（抽象）。
domain 不依赖任何上层，translators / tts 实现都面向 domain 定义的抽象接口。

## 启动

```bash
python apps/server/main.py        # 或 scripts/start.sh / scripts/start_win.ps1
```

服务在 http://localhost:8002 ，前端由后端在 `/` 直接托管。
