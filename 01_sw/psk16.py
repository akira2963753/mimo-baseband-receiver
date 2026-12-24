"""16-PSK constellation and Gray mapping, shared by the transmitter and the receiver models."""
import numpy as np

N_BIT = 4       # bits per symbol
N_TX = 4        # streams

SYM = np.exp(2j * np.pi * np.arange(16) / 16)                       # phase index k -> symbol, unit energy
GRAY = np.arange(16) ^ (np.arange(16) >> 1)                         # phase index k -> 4-bit label
BITS = ((GRAY[:, None] >> np.array([3, 2, 1, 0])) & 1).astype(np.uint8)     # (16, 4), MSB first
INV_GRAY = np.argsort(GRAY)                                         # 4-bit label -> phase index k


def bits_to_idx(bits):
    """(..., 4) bits, MSB first -> (...) phase index 0..15."""
    b = np.asarray(bits, dtype=np.int64)
    return INV_GRAY[8 * b[..., 0] + 4 * b[..., 1] + 2 * b[..., 2] + b[..., 3]]


def idx_to_bits(k):
    """(...) phase index -> (..., 4) bits, MSB first."""
    return BITS[k]


def nearest(z):
    """Phase index nearest to z, and the direction (+1 or -1) of the second nearest one."""
    p = np.angle(z) * 8 / np.pi % 16
    k = np.floor(p + 0.5).astype(np.int64)
    return k % 16, np.where(p >= k, 1, -1)
