"""
Max-log LLRs from the best leaf of the detector plus 16 flipped leaves.

Best-First gives only one leaf, so no bit has a distance for its other value. For each of the 16 bits the best leaf is
taken again with that bit inverted: the layers above keep their symbols, the layer of the bit takes the nearest symbol
with the other bit value, and the layers below follow with their nearest symbols. This needs 24 more expansions
(4 bits x (3 + 2 + 1) layers) and always gives both distances. The flipped leaves are not always the closest ones, which
costs 0.8 dB in information against exact max-log LLRs (run/run_llr.py) and about 1.2 dB in the FER of the whole receiver.

    LLR = (smallest distance with bit 1 - smallest distance with bit 0) / sigma2,  LLR >= 0 means bit 0
"""
import numpy as np

from psk16 import BITS, SYM, nearest

# Limit of the LLRs. A flipped leaf is often not the closest one with that bit, so large LLRs are too optimistic. Of the
# limits from 3 to 10, 6 keeps the most information at 15 dB; without a limit the loss is twice as large.
LLR_MAX = 6.0
CHUNK = 4096        # vectors per batch

OTHER = BITS[:, :, None] != BITS.T[None]        # (16, 4, 16): symbols whose bit b differs from bit b of symbol k


def llr_float(R, y_tilde, leaf_k, leaf_ped, sigma2, llr_max=LLR_MAX):
    """
    R (N, 4, 4), y_tilde (N, S, 4), leaf_k (N, S, 4), leaf_ped (N, S), noise variance per receive antenna
    -> LLR (N, S, 4, 4): layer (detector order), then bit (MSB first).
    """
    N, S = leaf_ped.shape
    R = np.repeat(R, S, axis=0)
    y, k, ped = y_tilde.reshape(-1, 4), leaf_k.reshape(-1, 4), leaf_ped.reshape(-1)
    out = np.empty((N * S, 4, 4))
    for a in range(0, N * S, CHUNK):
        s = slice(a, a + CHUNK)
        k_flip, ped_flip = flip_leaves(R[s], y[s], k[s])
        k_all = np.concatenate([k[s, None], k_flip.reshape(-1, 16, 4)], axis=1)
        d = np.concatenate([ped[s, None], ped_flip.reshape(-1, 16)], axis=1)[:, :, None, None]
        one = BITS[k_all] == 1                                          # (vectors, leaves, layer, bit)
        d1 = np.where(one, d, np.inf).min(axis=1)
        d0 = np.where(one, np.inf, d).min(axis=1)
        out[s] = (d1 - d0) / sigma2
    return np.clip(out, -llr_max, llr_max).reshape(N, S, 4, 4)


def flip_leaves(R, y, k_best):
    """
    R (n, 4, 4), y (n, 4), k_best (n, 4) -> k (n, 4, 4, 4), ped (n, 4, 4).
    Entry [:, i, b] is the leaf with bit b of layer i + 1 inverted.
    """
    n = len(y)
    k_out = np.empty((n, 4, 4, 4), dtype=np.uint8)
    ped = np.zeros((n, 4, 4))
    for i in range(4):
        k = np.repeat(k_best[:, None], 4, axis=1).astype(np.int64)      # (n, bit, layer)
        for m in (3, 2, 1, 0):
            z = np.repeat(y[:, m, None], 4, axis=1)
            for j in range(m + 1, 4):
                z = z - R[:, m, j, None] * SYM[k[..., j]]
            if m == i:                                                  # nearest = largest projection on the symbol
                proj = (z[..., None] * np.conj(SYM)).real
                k[..., m] = np.where(OTHER[k_best[:, i]], proj, -np.inf).argmax(axis=-1)
            elif m < i:
                k[..., m] = nearest(z)[0]
            d = z - R[:, m, m, None] * SYM[k[..., m]]
            ped[:, i] += d.real ** 2 + d.imag ** 2
        k_out[:, i] = k
    return k_out, ped
