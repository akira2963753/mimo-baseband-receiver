"""IEEE 802.11n LDPC code with 648 bits and rate 1/2, shared by the transmitter and the decoder model."""
import numpy as np

Z = 27              # size of one circulant block
N_CODE = 648        # bits per codeword, the first N_INFO are the information bits
N_INFO = 324

# Shift of every block, -1 = zero block. In a block with shift s, row r has its 1 in column (r + s) mod Z.
BASE = np.array([
    [0, -1, -1, -1, 0, 0, -1, -1, 0, -1, -1, 0, 1, 0, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1],
    [22, 0, -1, -1, 17, -1, 0, 0, 12, -1, -1, -1, -1, 0, 0, -1, -1, -1, -1, -1, -1, -1, -1, -1],
    [6, -1, 0, -1, 10, -1, -1, -1, 24, -1, 0, -1, -1, -1, 0, 0, -1, -1, -1, -1, -1, -1, -1, -1],
    [2, -1, -1, 0, 20, -1, -1, -1, 25, 0, -1, -1, -1, -1, -1, 0, 0, -1, -1, -1, -1, -1, -1, -1],
    [23, -1, -1, -1, 3, -1, -1, -1, 0, -1, 9, 11, -1, -1, -1, -1, 0, 0, -1, -1, -1, -1, -1, -1],
    [24, -1, 23, 1, 17, -1, 3, -1, 10, -1, -1, -1, -1, -1, -1, -1, -1, 0, 0, -1, -1, -1, -1, -1],
    [25, -1, -1, -1, 8, -1, -1, -1, 7, 18, -1, -1, 0, -1, -1, -1, -1, -1, 0, 0, -1, -1, -1, -1],
    [13, 24, -1, -1, 0, -1, 8, -1, 6, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0, 0, -1, -1, -1],
    [7, 20, -1, 16, 22, 10, -1, -1, 23, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0, 0, -1, -1],
    [11, -1, -1, -1, 19, -1, -1, -1, 13, -1, 3, 17, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0, 0, -1],
    [25, -1, 8, -1, 23, 18, -1, 14, 9, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0, 0],
    [3, -1, -1, -1, 16, -1, -1, 2, 25, 5, -1, -1, 1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0],
])


def layer_index():
    """For every block row (layer) the bit positions of its checks: list of (edges per check, Z) arrays."""
    r = np.arange(Z)
    return [np.array([c * Z + (r + s) % Z for c, s in enumerate(row) if s >= 0]) for row in BASE]


def encode(u):
    """Information bits (..., 324) -> codewords (..., 648), the parity bits follow from the two diagonals of BASE."""
    u = np.asarray(u, dtype=np.uint8)
    b = u.reshape(*u.shape[:-1], -1, Z)
    n_row, n_u = len(BASE), b.shape[-2]
    lam = np.zeros((*u.shape[:-1], n_row, Z), dtype=np.uint8)       # what the information bits add to every check
    for i in range(n_row):
        for c in range(n_u):
            if BASE[i, c] >= 0:
                lam[..., i, :] ^= np.roll(b[..., c, :], -BASE[i, c], axis=-1)
    p = np.zeros_like(lam)
    p[..., 0, :] = np.bitwise_xor.reduce(lam, axis=-2)              # in the sum of all rows only p0 is left
    for i in range(n_row - 1):
        p[..., i + 1, :] = lam[..., i, :]
        if i > 0:
            p[..., i + 1, :] ^= p[..., i, :]
        if BASE[i, n_u] >= 0:
            p[..., i + 1, :] ^= np.roll(p[..., 0, :], -BASE[i, n_u], axis=-1)
    return np.concatenate([u, p.reshape(*u.shape[:-1], -1)], axis=-1)
