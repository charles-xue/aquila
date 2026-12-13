# vendor/ — 本地依赖源码（只读）

本目录预留给上游第三方源码，与 Polaris 的 `vendor/vnpy/` 语义一致：
放入的都是**只读**的外部依赖源码，默认不修改、不提交改动。

Aquila 目前通过 `requirements.txt` 声明 PyPI 依赖（fastapi / uvicorn / httpx /
argostranslate），无需要 vendored 的上游源码。若日后要把某个上游库改为本地
可改源码（例如定制版 Argos Translate），放到本目录并在 `README.md` 注明来源与版本。
