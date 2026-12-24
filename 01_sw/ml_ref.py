"""Exact ML detector and exact max-log LLRs: the performance limits to compare with, not part of the hardware."""
import numpy as np

from psk16 import BITS, SYM

CHUNK = 1024        # vectors per batch, keeps the candidate lists small
CHUNK_ALL = 8       # the same for the search over all 16^4 leaves, small enough for the cache


def ml_float(R, y_tilde, k_start, ped_start):
    """
    R (N, 4, 4), y_tilde (N, S, 4), any known solution k_start (N, S, 4) with its distance ped_start (N, S)
    -> k_ml (N, S, 4), ped_ml (N, S).
    Keeps every path that is still closer than the known solution. The distance only grows from layer to layer, so a
    dropped path can never win and the result equals the full search over 16^4 vectors.
    """
    N, S = y_tilde.shape[:2]
    k_ml = k_start.reshape(-1, 4).copy()
    ped_ml = ped_start.reshape(-1).copy()
    yt = y_tilde.reshape(-1, 4)
    ch = np.repeat(np.arange(N), S)                 # channel of every vector
    for a in range(0, N * S, CHUNK):
        s = slice(a, a + CHUNK)
        _search(R[ch[s]], yt[s], k_ml[s], ped_ml[s])
    return k_ml.reshape(N, S, 4), ped_ml.reshape(N, S)


def _search(R, yt, k_best, ped_best):
    """Improves k_best and ped_best in place."""
    v = np.arange(len(yt))                          # vector that each path belongs to
    T = np.zeros(len(yt))
    path = np.zeros((len(yt), 4), dtype=np.uint8)
    for i in (3, 2, 1, 0):
        z = yt[v, i]
        for j in range(i + 1, 4):
            z = z - R[v, i, j] * SYM[path[:, j]]
        res = z[:, None] - R[v, i, i, None] * SYM
        T_all = T[:, None] + res.real ** 2 + res.imag ** 2
        p, k = np.nonzero(T_all < ped_best[v, None])
        v, T, path = v[p], T_all[p, k], path[p]
        path[:, i] = k
    order = np.lexsort((T, v))                      # by vector, then by distance: the first one of a vector wins
    v, first = np.unique(v[order], return_index=True)
    k_best[v] = path[order[first]]
    ped_best[v] = T[order[first]]


def maxlog_float(R, y_tilde, sigma2):
    """
    R (N, 4, 4), y_tilde (N, S, 4) -> LLR (N, S, 4, 4) as in models/llr.py, but with the smallest distances of all 16^4
    leaves and without a limit.
    """
    N, S = y_tilde.shape[:2]
    R = np.repeat(R, S, axis=0).astype(np.complex64)
    y = y_tilde.reshape(-1, 4).astype(np.complex64)
    one = BITS.T == 1                                                   # (bit, symbol)
    out = np.empty((N * S, 4, 4))
    for a in range(0, N * S, CHUNK_ALL):
        s = slice(a, a + CHUNK_ALL)
        d = _symbol_distances(R[s], y[s])[:, :, None]                   # (n, layer, 1, symbol)
        out[s] = np.where(one, d, np.inf).min(axis=-1) - np.where(one, np.inf, d).min(axis=-1)
    return out.reshape(N, S, 4, 4) / sigma2


def _symbol_distances(R, y):
    """R (n, 4, 4), y (n, 4) -> (n, layer, symbol): smallest distance of all leaves that have this symbol in this layer."""
    n, x = len(y), SYM.astype(np.complex64)
    X = [None, x, x[:, None], x[:, None, None]]                         # layers 2..4 on the last three axes
    r = R.reshape(n, 4, 4, 1, 1, 1)
    z = [y[:, i].reshape(n, 1, 1, 1) - sum(r[:, i, j] * X[j] for j in range(i + 1, 4)) for i in range(4)]
    ped = sum(np.abs(z[i] - r[:, i, i] * X[i]) ** 2 for i in (1, 2, 3))
    leaf = (ped + np.abs(z[0]) ** 2 + np.abs(r[:, 0, 0]) ** 2)[..., None] \
        - 2 * r[:, 0, 0, ..., None].real * (z[0].real[..., None] * x.real + z[0].imag[..., None] * x.imag)
    best = leaf.min(axis=-1)                                            # (n, layer 4, layer 3, layer 2)
    return np.stack([leaf.min(axis=(1, 2, 3)), best.min(axis=(1, 2)), best.min(axis=(1, 3)), best.min(axis=(2, 3))], axis=1)
