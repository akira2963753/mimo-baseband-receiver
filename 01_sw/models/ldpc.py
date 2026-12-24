"""
LDPC decoder: normalized min-sum with layered or flooding schedule.

Layered: one block row after the other, each uses the values the rows before have just improved. Flooding: all rows use
the values from the start of the iteration. Decoding stops when all parity checks hold. LLR >= 0 means bit 0.
"""
import numpy as np

from ldpc_code import layer_index


def ldpc_float(llr, n_iter=8, beta=0.875, layered=True):
    """LLRs (M, 648) -> bits (M, 648), iterations used (M,), all checks hold (M,)."""
    llr, layers = np.asarray(llr, dtype=np.float32), layer_index()
    out, it, ok = np.empty(llr.shape, dtype=np.uint8), np.full(len(llr), n_iter), np.zeros(len(llr), dtype=bool)
    act = np.arange(len(llr))                           # codewords still being decoded
    app = llr.copy()
    c2v = [np.zeros((len(llr), *idx.shape), dtype=llr.dtype) for idx in layers]
    for t in range(n_iter):
        src = app if layered else app.copy()
        for n, idx in enumerate(layers):
            v2c = src[:, idx] - c2v[n]
            new = _check_node(v2c, np.float32(beta))
            app[:, idx] += new - c2v[n]
            c2v[n] = new
        bit = app < 0
        good = ~np.any([np.bitwise_xor.reduce(bit[:, idx], axis=1).any(axis=1) for idx in layers], axis=0)
        out[act] = bit
        it[act[good]] = t + 1
        ok[act[good]] = True
        act, app = act[~good], app[~good]
        if not len(act):
            break
        c2v = [m[~good] for m in c2v]
    return out, it, ok


def _check_node(v2c, beta):
    """(M, edges, z) -> messages back: beta times the smallest magnitude, and the sign product, of the other edges."""
    mag, neg = np.abs(v2c), v2c < 0
    low = np.partition(mag, 1, axis=1)
    first = mag.argmin(axis=1)[:, None]
    out = np.repeat(low[:, :1], mag.shape[1], axis=1)
    np.put_along_axis(out, first, low[:, 1:2], axis=1)
    out *= beta
    return np.where(neg ^ np.bitwise_xor.reduce(neg, axis=1, keepdims=True), -out, out)
