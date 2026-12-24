"""
LDPC decoder with the integer arithmetic of the RTL: the layered normalized min-sum of 01_sw/models/ldpc.py. It is a tool to
choose the word lengths inside LDPC_DEC and to compare the RTL step by step. The golden model is still ldpc.py.

For every check of a layer, with the sums (648) and the messages (2376), which are all integers with frac fraction bits:
    v = sum - old message
    size = min(|v|, largest message), then the smallest one of the other bits of the check
    new message = +-0.875 size, rounded down (or in another way, to compare)
    sum = v + new message, limited to the range of the sums
"""
from dataclasses import dataclass

import numpy as np

from fixed import LLR, Fmt          # comes first, it makes the modules of 01_sw known
from ldpc_code import layer_index

# How 0.875 x becomes an integer. The hardware subtracts x from 8 x and cuts the lowest 3 bits
SCALE = {"down": lambda x: (8 * x - x) >> 3, "nearest": lambda x: (8 * x - x + 4) >> 3, "up": lambda x: (8 * x - x + 7) >> 3}


@dataclass(frozen=True)
class LdpcFxpCfg:
    sum_bits: int = 8
    msg_bits: int = 6
    frac: int = LLR.frac
    rounding: str = "down"

    def formats(self):
        return {"sum": Fmt(self.sum_bits, self.frac), "msg": Fmt(self.msg_bits, self.frac)}


def ldpc_fxp(llr, cfg=LdpcFxpCfg(), n_iter=8):
    """LLRs (M, 648) in the format LLR -> bits (M, 648), iterations used (M,), all checks hold (M,)."""
    layers, scale = layer_index(), SCALE[cfg.rounding]
    top_sum, top_msg = (np.int16((1 << b - 1) - 1) for b in (cfg.sum_bits, cfg.msg_bits))
    total = np.clip(np.round(np.asarray(llr) * 2.0 ** cfg.frac).astype(np.int16), -top_sum, top_sum)
    out, it, ok = np.empty(total.shape, dtype=np.uint8), np.full(len(total), n_iter), np.zeros(len(total), dtype=bool)
    act = np.arange(len(total))                         # codewords still being decoded
    msg = [np.zeros((len(total), *idx.shape), dtype=np.int16) for idx in layers]
    for t in range(n_iter):
        for n, idx in enumerate(layers):
            v = total[:, idx] - msg[n]
            size, neg = np.minimum(np.abs(v), top_msg), v < 0
            low = np.partition(size, 1, axis=1)
            low = scale(low[:, :2])
            new = np.where(np.arange(size.shape[1])[:, None] == size.argmin(axis=1)[:, None], low[:, 1:2], low[:, :1])
            msg[n] = np.where(neg ^ np.bitwise_xor.reduce(neg, axis=1, keepdims=True), -new, new)
            total[:, idx] = np.clip(v + msg[n], -top_sum, top_sum)
        bit = total < 0
        good = ~np.any([np.bitwise_xor.reduce(bit[:, idx], axis=1).any(axis=1) for idx in layers], axis=0)
        out[act] = bit
        it[act[good]] = t + 1
        ok[act[good]] = True
        act, total, msg = act[~good], total[~good], [m[~good] for m in msg]
        if not len(act):
            break
    return out, it, ok
