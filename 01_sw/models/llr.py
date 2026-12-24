"""
Max-log LLRs from the distances of the detector.

    LLR = +-(smallest distance with the other bit value - distance of the best leaf) / sigma2,  + if the best leaf has bit 0

The detector knows the second distance only for bits that had their other value in one of its laps. For about half of the
bits this never happens. Most of them are quite certain, so they get the largest LLR. This is too much for the others and
makes most of the loss against the exact max-log LLRs (run/run_llr.py).
"""
import numpy as np

from psk16 import BITS

# Limit of the LLRs, also the value for bits without a second distance. 6 and 8 give the same FER.
LLR_MAX = 8.0


def llr_float(leaf_k, leaf_ped, other_ped, sigma2, llr_max=LLR_MAX):
    """
    leaf_k (N, S, 4), leaf_ped (N, S), other_ped (N, S, 4, 4), noise variance per receive antenna
    -> LLR (N, S, 4, 4): layer (detector order), then bit (MSB first). LLR >= 0 means bit 0.
    """
    size = np.minimum((other_ped - leaf_ped[..., None, None]) / sigma2, llr_max)
    return np.where(BITS[leaf_k] == 1, -size, size)
