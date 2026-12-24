"""
Word length of the distances of the detector (PED), which the search compares and which are outputs. The inputs R and Q^H y are
rounded as in fixed.py, SNR = 16 dB. The measure is the information of the LLRs that are made from the outputs, converted to a
loss of SNR against the golden search. The statistical error is 0.002 dB.

    detector_width  top: distance with a fixed range, over the step size, and with a fixed step size, over the range
                    (results/csv/detector_width.csv); bottom: the word lengths inside the detector, simulated by
                    sweep_detector_inner.py (results/fig/detector_width.png)

    python run/sweep_detector.py          simulate and draw, about 40 seconds
    python run/sweep_detector.py --plot   only draw again from the .csv file
"""
import argparse
import os
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from fixed import INFO_TOL, PED, SNR, X_TOL, Fmt  # noqa: E402  (first: finds 01_sw)
from channel import snr_to_sigma2  # noqa: E402
from fxp_models.detector_fxp import DetCfg  # noqa: E402
from fxp_models.rounded import search  # noqa: E402
from information import loss_db, lost  # noqa: E402
from inputs import detector_inputs  # noqa: E402
from models.bestfirst import MARGIN, bestfirst_float  # noqa: E402
from models.llr import llr_float  # noqa: E402
from widths import Row, around, plot_widths, save_widths  # noqa: E402

SEED = 2026
BATCHES = range(0, 60, 4)   # part of the seed
FRAMES = 100                # per batch
RANGES = [Fmt(n + PED.frac, PED.frac, signed=False) for n in range(4)]


def _job(b):
    """Lost information of the LLRs of one batch: golden search at three SNRs, then every format."""
    info = {}
    for snr in (SNR - 0.5, SNR + 0.5, SNR):         # the same channels and noise, only the size of the noise changes
        k, r, yt = detector_inputs(FRAMES, snr, np.random.default_rng([SEED, 80_000, b]))
        yt, sigma2 = yt[:, None], snr_to_sigma2(snr)
        info[snr] = lost(k, llr_float(*bestfirst_float(r, yt, margin=MARGIN * sigma2)[:3], sigma2))
    for f in {*around(PED), *RANGES}:
        info[f] = lost(k, llr_float(*search(r, yt, MARGIN * sigma2, f), sigma2))
    return info


def simulate():
    with ProcessPoolExecutor(max(1, os.cpu_count() - 2)) as pool:
        res = list(pool.map(_job, BATCHES))
    info = {name: [r[name] for r in res] for name in res[0]}
    best = lambda name: np.mean(info[name], axis=0).min()
    print(f"Information of the LLRs {1 - best(SNR):.3f}, SLOPE of information.py: {best(SNR - 0.5) - best(SNR + 0.5):.4f}")

    ped = {f: loss_db(info[f], info[SNR]) for f in info if isinstance(f, Fmt)}
    save_widths("detector_width", {"PED": {f: ped[f][0] for f in around(PED)}, "PED_range": {f: ped[f][0] for f in RANGES}})
    print(f"Distances in {PED}: {ped[PED][0]:+.3f} +- {ped[PED][1]:.3f} dB")


def plot():
    f = DetCfg().formats()
    plot_widths("detector_width",
                Row("detector_width", {"PED": (f"Output distances, range 0 to {PED.limit:g}", PED),
                                       "PED_range": (f"Output distances, step size 1/{1 / PED.lsb:g}", PED)},
                    "Loss of SNR (dB)", INFO_TOL, 0.16),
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
