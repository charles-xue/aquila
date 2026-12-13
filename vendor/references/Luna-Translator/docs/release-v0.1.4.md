# Luna Translator v0.1.4

## 中文

这是基于 v0.1.3 的安全维护版本。自托管后端和 Go Quickstart 都升级了以下依赖。

- Gorilla WebSocket 升级至 `v1.5.4-0.20240701034025-d67f41855da4`，修复 [GO-2026-6278](https://pkg.go.dev/vuln/GO-2026-6278)。
- 间接依赖 `golang.org/x/net` 升级至 `v0.63.0`。
- Go 升级至 `1.26.11`，修复标准库公告 [GO-2026-6859](https://pkg.go.dev/vuln/GO-2026-6859)。Docker 构建镜像和 GitHub CI 使用同一版本。

自托管用户可用现有 `.env` 和 Compose 数据卷重新构建容器。Release 提供 ZIP、tar.gz、`SHA256SUMS.txt` 和 `SOURCE_COMMIT.txt`。[部署指南](https://github.com/VUILabsAI/Luna-Translator/blob/v0.1.4/docs/deployment.md)

## English

This security maintenance release is based on v0.1.3. It updates the self-hosted backend and Go Quickstart.

- Gorilla WebSocket moves to `v1.5.4-0.20240701034025-d67f41855da4` to address [GO-2026-6278](https://pkg.go.dev/vuln/GO-2026-6278).
- The indirect dependency `golang.org/x/net` moves to `v0.63.0`.
- Go moves to `1.26.11` to address the standard-library advisory [GO-2026-6859](https://pkg.go.dev/vuln/GO-2026-6859). The Docker build image and GitHub CI use the same version.

Self-hosted deployments can rebuild their containers with their existing `.env` and Compose data volume. Release assets include ZIP and tar.gz packages, `SHA256SUMS.txt`, and `SOURCE_COMMIT.txt`. [Deployment guide](https://github.com/VUILabsAI/Luna-Translator/blob/v0.1.4/docs/deployment.md)

[Changes since v0.1.3](https://github.com/VUILabsAI/Luna-Translator/compare/v0.1.3...v0.1.4)
