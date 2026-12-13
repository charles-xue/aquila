---
license: apache-2.0
---

# NeMo-Speech.cpp release mirror

[中文](README_zh.md)

A mirror of the [NVIDIA/NeMo-Speech.cpp](https://github.com/NVIDIA/NeMo-Speech.cpp) GitHub releases, for people who cannot reach GitHub quickly. It is maintained by [Tomoru](https://github.com/ACAne0320/Tomoru), not by NVIDIA, and synced from GitHub once a day.

- Each release is in a folder named after its tag (`v0.3.0/`). Its files are the upstream assets, byte for byte, under the same names. Prereleases such as `nightly` are not mirrored.
- Every asset except the CUDA builds is here. The CUDA builds bundle NVIDIA's CUDA libraries, which come under the CUDA EULA rather than Apache-2.0; get them from GitHub.
- Each archive comes with the upstream `.sha256` file, and newer releases also with `SHA256SUMS`, which lists the CUDA builds that are not here too: check with `sha256sum -c <archive>.sha256` or `sha256sum -c --ignore-missing SHA256SUMS`.
- NeMo-Speech.cpp is licensed under Apache-2.0 (`LICENSE`).
