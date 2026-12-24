"""
Word length of the distances of the detector (PED), which the search compares and which are outputs, and a check of the
allowed error of the answers. The inputs R and Q^H y are rounded as in fixed.py, SNR = 16 dB. Everything is a loss of SNR
against the golden search.

    detector_width  top: distance with a fixed range, over the step size, and with a fixed step size, over the range
                    (results/csv/detector_width.csv), measured with the information of the LLRs that are made from the
                    outputs, statistical error 0.002 dB; bottom: the word lengths inside the detector, simulated by
                    sweep_detector_inner.py (results/fig/detector_width.png)
    printed         gap between the golden search and exact ML, and the loss with the worst answers that X_TOL allows, both
                    measured with the errors of the uncoded bits

    python sweep_detector.py          simulate and draw, about 40 seconds
    python sweep_detector.py --plot   only draw again from the .csv file
"""
import argparse
import os
from concurrent.futures import ProcessPoolExecutor

import numpy as np

from fixed import PED, QH, R, SNR, X_TOL, Y, YT, Fmt, quantize       # comes first, it makes the modules of 01_sw known
from channel import snr_to_sigma2
from detector_fxp import DetCfg
from information import loss_db, lost
from ml_ref import ml_float
from models.bestfirst import MARGIN, bestfirst_float
from models.llr import llr_float
from psk16 import SYM, idx_to_bits
from rounded import L2, search
from sweep_qrd import decompose, mul
from widths import Row, around, plot_widths, save_widths

SEED = 2026
BATCHES = 60
FRAMES = 100                # per batch
LIMIT = 0.05                # dB
RANGES = [Fmt(n + PED.frac, PED.frac, signed=False) for n in range(4)]


def inputs(frames, snr, rng):
    """Sent symbols k (N, 4) and the rounded inputs of the detector, R (N, 4, 4) and Q^H y (N, 4), N = 127 x frames."""
    k, y, r, qh = decompose(frames, snr, rng)
    return k, quantize(r, R), quantize(mul(quantize(qh, QH), quantize(y, Y)), YT)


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
    """One batch: bit errors, and for every fourth one the lost information of the LLRs."""
    errors, info = {}, {}
    for snr in (SNR - 0.5, SNR + 0.5, SNR):         # the same channels and noise, only the size of the noise changes
        k, r, yt = inputs(FRAMES, snr, np.random.default_rng([SEED, 80_000, b]))
        yt, sigma2 = yt[:, None], snr_to_sigma2(snr)
        count = lambda x: np.sum(idx_to_bits(x) != idx_to_bits(k))
        gold, d = (v[:, 0] for v in bestfirst_float(r, yt)[:2])
        errors[snr] = count(gold)
        if b % 4 == 0:
            info[snr] = lost(k, llr_float(*bestfirst_float(r, yt, margin=MARGIN * sigma2)[:3], sigma2))
    if b % 4 == 0:
        for f in {*around(PED), *RANGES}:
            info[f] = lost(k, llr_float(*search(r, yt, MARGIN * sigma2, f), sigma2))
        errors["ml"] = count(ml_float(r, yt, gold[:, None], d[:, None])[0][:, 0])
        errors["ml_ref"] = errors[SNR]

    # Worst case within X_TOL: always the farthest answer that is allowed, for as many vectors as the mean allows
    bad, d_bad = farthest(r, yt[:, 0], d, X_TOL.max * PED.lsb)
    share = X_TOL.mean * PED.lsb / np.mean(d_bad - d)
    pick = np.random.default_rng([SEED, 90_000, b]).random(len(d)) < share
    first = bestfirst_float(r, yt, max_laps=1)[0][:, 0]
    errors["worst"] = count(np.where((d >= PED.limit)[:, None], first, np.where(pick[:, None], bad, gold)))
    return errors, info


def simulate():
    with ProcessPoolExecutor(max(1, os.cpu_count() - 2)) as pool:
        errors, info = zip(*pool.map(_job, range(BATCHES)))
    e = {name: sum(int(r[name]) for r in errors if name in r) for name in errors[0]}
    slope = np.log(e[SNR - 0.5] / e[SNR + 0.5])     # per dB
    loss = lambda name, ref=SNR: np.log(e[name] / e[ref]) / slope
    info = {name: [r[name] for r in info if r] for name in info[0]}
    best = lambda name: np.mean(info[name], axis=0).min()
    print(f"Information of the LLRs {1 - best(SNR):.3f}, SLOPE of information.py: {best(SNR - 0.5) - best(SNR + 0.5):.4f}")

    ped = {f: loss_db(info[f], info[SNR]) for f in info if isinstance(f, Fmt)}
    save_widths("detector_width", {"PED": {f: ped[f][0] for f in around(PED)}, "PED_range": {f: ped[f][0] for f in RANGES}})
    print(f"Distances in {PED}: {ped[PED][0]:+.3f} +- {ped[PED][1]:.3f} dB")
    print(f"Golden search against exact ML: +{-loss('ml', 'ml_ref'):.3f} dB")
    print(f"RTL answer farther than the golden one by max {X_TOL.max} LSB, mean {X_TOL.mean} LSB (LSB = 1/{1 / PED.lsb:g}), "
          f"worst case: +{loss('worst'):.3f} dB, limit {LIMIT} dB, {'ok' if loss('worst') <= LIMIT else 'TOO MUCH'}")


def plot():
    f = DetCfg().formats()
    plot_widths("detector_width",
                Row("detector_width", {"PED": (f"Output distances, range 0 to {PED.limit:g}", PED),
                                       "PED_range": (f"Output distances, step size 1/{1 / PED.lsb:g}", PED)},
                    "Loss of SNR (dB)", LIMIT, 0.16),
                Row("detector_inner", {"sub": ("Inside: subtraction (y, rs, z)", f["sub"]),
                                       "res": ("Inside: residual", f["res"]),
                                       "const": ("Inside: constants (cos, sin)", f["const"])},
                    "Farther than the golden answer (LSB)", X_TOL.mean, 0.2, "LSB"))


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--plot", action="store_true")
    if not ap.parse_args().plot:
        simulate()
    plot()
