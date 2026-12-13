"""Wait-k chunk output decision, standard-library only.

SimulWhisper/ufal-whisper_streaming idea: in simultaneous translation the decoder
waits until ``k`` source tokens have arrived before emitting the first output
token, then is allowed to emit one more token for each additional source token.
A lower k means lower latency but higher revision risk; a higher k is more
stable but laggier. This module models that trade-off purely on token counts and
punctuation boundaries -- no attention weights, no model, no GPU.

The decision is advisory: callers feed incremental source tokens (words/chars)
and ask ``should_emit`` / ``emit_until``; nothing here translates or executes.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Iterable

# 标点边界：在这些 token 后优先结束一个输出块，听感更自然。
BOUNDARY_PUNCT = frozenset("。！？!?；;,.，、\n")
# 弱边界：可结束但不强制。
SOFT_BOUNDARY = frozenset("：:——")


@dataclass
class ChunkDecision:
    """一次分块输出决策。"""

    can_emit: bool
    allowed_tokens: int  # 当前允许输出的目标 token 上限
    start_index: int  # 本块在源 token 序列中的起始下标
    reason: str
    at_boundary: bool = False


@dataclass
class WaitKPolicy:
    """wait-k 决策器：按源 token 计数与标点边界给出输出许可。

    ``k`` 是在输出第一个 token 前需要等待的源 token 数。
    """

    k: int = 3
    source_tokens: list[str] = field(default_factory=list)
    emitted: int = 0
    history: list[ChunkDecision] = field(default_factory=list)

    def __post_init__(self) -> None:
        if self.k < 1:
            raise ValueError("k must be >= 1")

    def reset(self) -> None:
        self.source_tokens.clear()
        self.emitted = 0
        self.history.clear()

    def feed(self, tokens: Iterable[str]) -> None:
        """追加增量源 token（调用方按流式 ASR 片段喂入）。"""
        for tok in tokens:
            if tok:
                self.source_tokens.append(tok)

    @property
    def n_source(self) -> int:
        return len(self.source_tokens)

    def allowed_tokens(self) -> int:
        """wait-k 规则：允许输出的目标 token 数 = max(0, n_source - k + 1)。"""
        return max(0, self.n_source - self.k + 1)

    def pending(self) -> int:
        """尚未输出的配额。"""
        return max(0, self.allowed_tokens() - self.emitted)

    def last_token_is_boundary(self) -> bool:
        if not self.source_tokens:
            return False
        last = self.source_tokens[-1]
        return bool(last) and (last[-1] in BOUNDARY_PUNCT or last[-1] in SOFT_BOUNDARY)

    def should_emit(self, *, require_boundary: bool = False) -> ChunkDecision:
        """判断是否应该输出一个块。

        规则：
        - 未达到 wait-k 门槛（allowed<=0）时不输出；
        - 有未输出配额时输出；若要求边界则只在标点边界处输出；
        - 若已无配额但位于句末标点，仍输出一个"收尾块"。
        """
        allowed = self.allowed_tokens()
        pending = self.pending()
        boundary = self.last_token_is_boundary()
        start = self.emitted

        if pending <= 0 and not boundary:
            dec = ChunkDecision(False, allowed, start, "wait-k 门槛未到或无待输出配额", boundary)
            self.history.append(dec)
            return dec

        if require_boundary and not boundary and pending > 0:
            dec = ChunkDecision(False, allowed, start, "有配额但未到标点边界（require_boundary）", boundary)
            self.history.append(dec)
            return dec

        if boundary and pending <= 0:
            dec = ChunkDecision(True, allowed, start, "句末标点，输出收尾块", True)
        elif boundary:
            dec = ChunkDecision(True, allowed, start, "标点边界，输出稳定块", True)
        else:
            dec = ChunkDecision(True, allowed, start, "wait-k 配额可用，输出块", False)
        self.history.append(dec)
        return dec

    def commit(self, n_tokens: int) -> int:
        """确认已输出 n_tokens 个目标 token，返回实际可确认数（受配额限制）。"""
        n = max(0, min(n_tokens, self.pending()))
        self.emitted += n
        return n

    def emit_until_boundary(self) -> ChunkDecision:
        """便捷方法：等待到标点边界再输出（更长但更稳）。"""
        return self.should_emit(require_boundary=True)

    def latency_proxy(self) -> float:
        """延迟代理指标：首个 token 输出前等待的源 token 数（=k）。"""
        return float(self.k)

    def stability_proxy(self) -> float:
        """稳定性代理指标：k 越大越稳（0..1）。"""
        return min(1.0, self.k / 10.0)


def compare_wait_k(ks: list[int], n_source: int) -> list[dict]:
    """对比不同 k 的延迟/稳定性权衡，供调参展示。"""
    out = []
    for k in ks:
        if k < 1:
            continue
        allowed = max(0, n_source - k + 1)
        out.append({
            "k": k,
            "latency_proxy": float(k),
            "stability_proxy": round(min(1.0, k / 10.0), 3),
            "allowed_tokens": allowed,
            "first_output_after": k,
        })
    return out


__all__ = [
    "BOUNDARY_PUNCT", "SOFT_BOUNDARY", "ChunkDecision", "WaitKPolicy", "compare_wait_k",
]
