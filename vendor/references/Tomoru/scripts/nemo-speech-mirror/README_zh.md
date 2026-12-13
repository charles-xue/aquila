# NeMo-Speech.cpp 发布镜像

[English](README.md)

[NVIDIA/NeMo-Speech.cpp](https://github.com/NVIDIA/NeMo-Speech.cpp) GitHub Release 的镜像，方便连不上或连 GitHub 很慢的用户下载。由 [Tomoru](https://github.com/ACAne0320/Tomoru) 维护，不是 NVIDIA 官方，每天从 GitHub 同步一次。

- 每个版本一个目录，用版本标签命名（`v0.3.0/`），文件和上游逐字节相同，文件名不变。`nightly` 这类预发布版本不镜像。
- 除了 CUDA 版本都在这里。CUDA 版本打包了 NVIDIA 的 CUDA 库，适用 CUDA EULA 而不是 Apache-2.0，请到 GitHub 下载。
- 每个压缩包都带着上游的 `.sha256` 文件，较新的版本还有 `SHA256SUMS`（里面也列着这里没有的 CUDA 包）。校验：`sha256sum -c <压缩包>.sha256` 或 `sha256sum -c --ignore-missing SHA256SUMS`。
- NeMo-Speech.cpp 使用 Apache-2.0 许可证（`LICENSE`）。
