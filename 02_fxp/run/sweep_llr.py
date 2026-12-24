"""
Word lengths of the LLR calculation: the input 1 / sigma2 and the LLRs. The distances come from the golden search, rounded as
in fixed.py. The measure is the information of the LLRs at SNR = 16 dB, converted to a loss of SNR against exact LLRs from the
same distances, with a limit of +-8. The statistical error is about 0.002 dB. All steps together may cost LIMIT dB.

    llr_width   1 / sigma2 over the step size; LLR with a fixed range, over the step size, and with a fixed step size, over the
                range. For 1 / sigma2 it is the worst rounding, half a step up or down, because its value depends on the SNR
                (results/fig/llr_width.png, the numbers behind it in results/csv/llr_width.csv)
    printed     both in the formats of fixed.py, the largest errors that LLR_TOL allows, and a wrong sigma2

    python run/sweep_llr.py          simulate and draw, about 15 seconds
    python run/sweep_llr.py --plot   only draw again from the .csv file
"""
import argparse
import os
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from fixed import INV_N0, LLR, LLR_TOL, SNR, Fmt  # noqa: E402  (first: finds 01_sw)
from channel import snr_to_sigma2  # noqa: E402
from fxp_models.rounded import llr, search  # noqa: E402
from information import loss_db, lost  # noqa: E402
from inputs import detector_inputs  # noqa: E402
from models.bestfirst import MARGIN  # noqa: E402
from models.llr import llr_float  # noqa: E402
from widths import Row, around, plot_widths, save_widths  # noqa: E402

SEED = 2026
BATCHES = 28
FRAMES = 60                 # per batch
LIMIT = 0.05                # dB
RANGES = [Fmt(LLR.bits + n, LLR.frac) for n in range(-2, 3)]
WRONG = (0.8, 0.9, 1.1, 1.25)
FINE = Fmt(20, 14, signed=False)


def _job(b):
    """Lost information of one batch for every setting."""
    rng, sigma2 = np.random.default_rng([SEED, 110_000, b]), snr_to_sigma2(SNR)
    k, r, yt = detector_inputs(FRAMES, SNR, rng)
    out = search(r, yt[:, None], MARGIN * sigma2)
    v = {"exact": llr_float(*out, sigma2), "rounded": llr(*out, sigma2)}
    for f in {*around(LLR), *RANGES}:
        v[f] = llr(*out, sigma2, f, inv=FINE)
    for f in around(INV_N0):
        for d in (-0.5, 0.5):
            v["inv", f, d] = llr_float(*out, 1 / (1 / sigma2 + d * f.lsb))
    for c in WRONG:
        v["wrong", c] = llr(*out, sigma2 / c)
    e = LLR_TOL.worst(v["rounded"].shape, LLR, rng).real
    v["worst"] = np.clip(v["rounded"] + e, LLR.lsb - LLR.limit, LLR.limit - LLR.lsb)
    return {name: lost(k, x) for name, x in v.items()}


def simulate():
    with ProcessPoolExecutor(max(1, os.cpu_count() - 2)) as pool:
        res = list(pool.map(_job, range(BATCHES)))
    loss = {name: loss_db([r[name] for r in res], [r["exact"] for r in res]) for name in res[0]}
    save_widths("llr_width", {
        "inv": {f: max(loss["inv", f, d][0] for d in (-0.5, 0.5)) for f in around(INV_N0)},
        "LLR": {f: loss[f][0] for f in around(LLR)},
        "LLR_range": {f: loss[f][0] for f in RANGES}})
    print(f"1/sigma2 in {INV_N0} and LLR in {LLR}: {loss['rounded'][0]:+.3f} +- {loss['rounded'][1]:.3f} dB")
    print(f"RTL error of the LLR max {LLR_TOL.max} LSB, mean {LLR_TOL.mean} LSB (LSB = 1/{1 / LLR.lsb:g}), worst case: "
          f"{loss['worst'][0]:+.3f} dB, limit {LIMIT} dB, {'ok' if loss['worst'][0] <= LIMIT else 'TOO MUCH'}")
    print("1/sigma2 wrong by a factor:", ", ".join(f"{c}: {loss['wrong', c][0]:+.3f} dB" for c in WRONG))


def plot():
    plot_widths("llr_width", Row("llr_width", {"inv": ("Input 1/σ², range 0 to 32", INV_N0),
                                               "LLR": (f"Output LLR, range ±{LLR.limit:g}", LLR),
                                               "LLR_range": (f"Output LLR, step size 1/{1 / LLR.lsb:g}", LLR)},
                                 "Loss of SNR (dB)", LIMIT, 0.12))


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--plot", action="store_true")
    if not ap.parse_args().plot:
        simulate()
    plot()
