"""
Word length of the detector: the distance (PED), which the search compares and which is an output, and a check of the allowed
error of the RTL. The inputs R and Q^H y are rounded as in fixed.py. Everything is measured as loss of SNR against the golden
search: the errors of the uncoded bits at SNR = 16 dB, converted with the slope of the bit error rate over the SNR. All steps
together may cost LIMIT dB. The statistical error is about 0.002 dB.

    detector_width  top: distance with a fixed range, over the step size, and with a fixed step size, over the range
                    (results/csv/detector_width.csv); bottom: the word lengths inside the detector, simulated by
                    sweep_detector_inner.py (results/fig/detector_width.png)
    printed         gap between the golden search and exact ML, and the loss with the worst answers that X_TOL allows

    python sweep_detector.py          simulate and draw, about 40 seconds
    python sweep_detector.py --plot   only draw again from the .csv file
"""
import argparse
import os
from concurrent.futures import ProcessPoolExecutor

import numpy as np

from fixed import PED, QH, R, X_TOL, Y, YT, Fmt, quantize       # comes first, it makes the modules of 01_sw known
from detector_fxp import DetCfg
from ml_ref import ml_float
from models import bestfirst
from psk16 import SYM, idx_to_bits
from sweep_qrd import decompose, mul
from widths import Row, around, plot_widths, save_widths

SEED = 2026
BATCHES = 60
FRAMES = 100                # per batch
SNR = 16
LIMIT = 0.05                # dB
RANGES = [Fmt(n + PED.frac, PED.frac, signed=False) for n in range(4)]
L2 = bestfirst.DIST["l2"]


def inputs(frames, snr, rng):
    """Sent symbols k (N, 4) and the rounded inputs of the detector, R (N, 4, 4) and Q^H y (N, 4), N = 127 x frames."""
    k, y, r, qh = decompose(frames, snr, rng)
    return k, quantize(r, R), quantize(mul(quantize(qh, QH), quantize(y, Y)), YT)


def search(r, yt, f=None, max_laps=bestfirst.MAX_LAPS):
    """
    Best-First, r (N, 4, 4), yt (N, 4) -> phase indices (N, 4) and distance (N,). With a format f every layer adds a rounded
    distance. If no answer is below the range of f, the one of the first lap stays.
    """
    if f:
        bestfirst.DIST["l2"] = lambda e: np.floor(L2(e) / f.lsb + 0.5) * f.lsb
    k, d, _ = bestfirst.bestfirst_float(r, yt[:, None], max_laps)
    bestfirst.DIST["l2"] = L2
    k, d = k[:, 0], d[:, 0]
    if f and (out := d >= f.limit).any():
        k[out] = search(r[out], yt[out], max_laps=1)[0]
    return k, d


def farthest(r, yt, d, tol):
    """Of all answers with a distance up to d + tol the one with the largest distance: phase indices (N, 4), distance (N,)."""
    v, ped, k = np.arange(len(yt)), np.zeros(len(yt)), np.zeros((len(yt), 4), dtype=int)
    for i in (3, 2, 1, 0):
        z = yt[v, i] - np.sum(r[v, i, i + 1:] * SYM[k[:, i + 1:]], axis=1)
        t = ped[:, None] + L2(z[:, None] - r[v, i, i, None] * SYM)
        p, s = np.nonzero(t <= d[v, None] + tol + 1e-9)
        v, ped, k = v[p], t[p, s], k[p]
        k[:, i] = s
    order = np.lexsort((-ped, v))                   # by vector, then the largest distance first
    first = order[np.unique(v[order], return_index=True)[1]]
    return k[first], ped[first]


def _job(b):
    """Bit errors of one batch."""
    out = {}
    for snr in (SNR - 0.5, SNR + 0.5, SNR):         # the same channels and noise, only the size of the noise changes
        k, r, yt = inputs(FRAMES, snr, np.random.default_rng([SEED, 80_000, b]))
        errors = lambda x: np.sum(idx_to_bits(x) != idx_to_bits(k))
        gold, d = search(r, yt)
        out[snr] = errors(gold)
    for f in {*around(PED), *RANGES}:
        out[f] = errors(search(r, yt, f)[0])
    if b % 4 == 0:
        out["ml"] = errors(ml_float(r, yt[:, None], gold[:, None], d[:, None])[0][:, 0])
        out["ml_ref"] = out[SNR]

    # Worst case within X_TOL: always the farthest answer that is allowed, for as many vectors as the mean allows
    bad, d_bad = farthest(r, yt, d, X_TOL.max * PED.lsb)
    share = X_TOL.mean * PED.lsb / np.mean(d_bad - d)
    pick = np.random.default_rng([SEED, 90_000, b]).random(len(d)) < share
    first = search(r, yt, max_laps=1)[0]
    out["worst"] = errors(np.where((d >= PED.limit)[:, None], first, np.where(pick[:, None], bad, gold)))
    return out


def simulate():
    with ProcessPoolExecutor(max(1, os.cpu_count() - 2)) as pool:
        res = list(pool.map(_job, range(BATCHES)))
    e = {name: sum(int(r[name]) for r in res if name in r) for name in res[0]}
    slope = np.log(e[SNR - 0.5] / e[SNR + 0.5])     # per dB
    loss = lambda name, ref=SNR: np.log(e[name] / e[ref]) / slope

    save_widths("detector_width", {"PED": {f: loss(f) for f in around(PED)}, "PED_range": {f: loss(f) for f in RANGES}})
    print(f"Golden search against exact ML: +{-loss('ml', 'ml_ref'):.3f} dB")
    print(f"Distance in {PED}: +{loss(PED):.3f} dB")
    print(f"RTL answer farther than the golden one by max {X_TOL.max} LSB, mean {X_TOL.mean} LSB (LSB = 1/{1 / PED.lsb:g}), "
          f"worst case: +{loss('worst'):.3f} dB, limit {LIMIT} dB, {'ok' if loss('worst') <= LIMIT else 'TOO MUCH'}")


def plot():
    f = DetCfg().formats()
    plot_widths("detector_width",
                Row("detector_width", {"PED": (f"Output distance, range 0 to {PED.limit:g}", PED),
                                       "PED_range": (f"Output distance, step size 1/{1 / PED.lsb:g}", PED)},
                    "Loss of SNR (dB)", LIMIT, 0.12),
                Row("detector_inner", {"sub": ("Inside: subtraction (y, rs, z)", f["sub"]), "res": ("Inside: residual", f["res"]),
                                       "const": ("Inside: constants (cos, sin)", f["const"])},
                    "Farther than the golden answer (LSB)", X_TOL.mean, 0.2, "LSB"))


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--plot", action="store_true")
    if not ap.parse_args().plot:
        simulate()
    plot()
