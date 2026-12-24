"""
Quality of the LLRs as the information that they carry, see 01_sw/run/run_llr.py. A loss of information is converted to the SNR
that makes up for it. The LLRs are compared on the same data, so this needs much less data than a FER.
"""
import numpy as np

import fixed  # noqa: F401      comes first, it makes the modules of 01_sw known
from psk16 import idx_to_bits

SCALES = np.geomspace(0.2, 2, 47)       # common factors on all LLRs, the best one counts
SLOPE = 0.0488                          # information per dB at 16 dB, printed by sweep_detector.py


def lost(k, llr):
    """Information per bit that is missing to 1, for every scale (47,). Sent symbols k (N, 4), LLRs (N, ..., 4, 4)."""
    v = (1 - 2.0 * idx_to_bits(k)).ravel() * llr.ravel()
    return np.array([np.logaddexp(0, -a * v).mean() for a in SCALES]) / np.log(2)


def loss_db(v, ref):
    """Loss of SNR and its statistical error; v and ref are lists of lost() over the same batches."""
    v, ref = np.array(v), np.array(ref)
    n, best = len(v), lambda a: a.min(axis=-1)
    without = [best((a.sum(axis=0) - a) / (n - 1)) for a in (v, ref)]       # one batch left out
    return (best(v.mean(axis=0)) - best(ref.mean(axis=0))) / SLOPE, np.std(without[0] - without[1]) * (n - 1) ** 0.5 / SLOPE
