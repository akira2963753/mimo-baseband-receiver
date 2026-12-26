"""
Word lengths inside the detector, with the bit-true model detector_fxp.py: fraction bits of the subtraction (y, r s and z), of
the residual and of the constants cos and sin. They are not part of the SPEC, only a start for the RTL. The measure is how
much farther than the golden answer the answer is, in LSB of the distance and calculated in floating point (X_TOL and
DET_OVER of fixed.py), at SNR = 16 dB and with the margin for the LLRs. It compares vector by vector, so it needs much less
data than an error rate.

    one     each word length alone, the other two with 12 bits
            (bottom of results/fig/detector_width.png, the numbers behind it in results/csv/detector_inner.csv)
    joint   all combinations of 3 values each, from the smallest that are allowed alone or miss it by less than the
            statistical error, without a residual finer than z (results/csv/detector_inner_joint.csv)
    check   the default of detector_fxp.py with more data and all rules for the outputs, also the laps

    python run/sweep_detector_inner.py one | joint | check      simulate, about 1 minute each
    python run/sweep_detector.py --plot                         only draw again from the .csv files
"""
import argparse
import csv
import itertools
import os
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from fixed import DET_OVER, INFO_TOL, OTHER_MAX, OTHER_OVER, PED, PED_TOL, SNR, X_TOL  # noqa: E402  (first: finds 01_sw)
from channel import N_SC, snr_to_sigma2  # noqa: E402
from fxp_models.detector_fxp import DetCfg, bestfirst_fxp  # noqa: E402
from information import loss_db, lost  # noqa: E402
from inputs import detector_inputs, mul  # noqa: E402
from models.bestfirst import MARGIN, MAX_LAPS, bestfirst_float  # noqa: E402
from models.llr import llr_float  # noqa: E402
from plot_style import csv_path  # noqa: E402
from psk16 import SYM  # noqa: E402
from sweep_detector import plot  # noqa: E402
from widths import save_widths  # noqa: E402

SEED = 2026
TOP = PED.limit - PED.lsb
FRAMES = 5                  # per batch
BATCHES = 24                # about 30000 vectors
BATCHES_CHECK = 160         # about 200000 vectors
WIDE = 12
ONE = {"sub": range(5, 11), "res": range(4, 10), "const": range(5, 11)}


def _job(args):
    """
    One batch, for every setting: mean excess, share above the maximum, laps, share at the lap limit, mean PED error, share above
    its maximum, share of second distances above theirs, then the lost information of the LLRs, of this and of the golden search.
    """
    cfgs, b = args
    sigma2 = snr_to_sigma2(SNR)
    k, r, yt = detector_inputs(FRAMES, SNR, np.random.default_rng([SEED, 100_000, b]))
    dist = lambda x: np.minimum(np.sum(np.abs(yt - mul(r, SYM[x])) ** 2, axis=1), PED.limit)
    gold, d, other, _ = bestfirst_float(r, yt[:, None], margin=MARGIN * sigma2)
    golden = lost(k, llr_float(gold, d, other, sigma2))
    d, other = np.minimum(d[:, 0], PED.limit), np.minimum(other[:, 0], TOP)
    out = []
    for cfg in cfgs:
        x, ped, second, laps = bestfirst_fxp(r, yt, cfg, MARGIN * sigma2)
        far = np.maximum(dist(x) - d, 0) / PED.lsb
        e = np.abs(np.minimum(dist(x), TOP) - ped) / PED.lsb
        out.append((far.mean(), np.mean(far > X_TOL.max + 1e-6), laps.mean(), np.mean(laps == MAX_LAPS), e.mean(),
                    np.mean(e > PED_TOL.max + 1e-6), np.mean(np.abs(second - other) > OTHER_MAX * PED.lsb + 1e-6),
                    *lost(k, llr_float(x[:, None], ped[:, None], second[:, None], sigma2)), *golden))
    return out


def measure(cfgs, batches):
    """Results of _job as an array (batches, settings, values)."""
    with ProcessPoolExecutor(max(1, os.cpu_count() - 2)) as pool:
        return np.array(list(pool.map(_job, [(cfgs, b) for b in range(batches)])))


def allowed(m):
    return m[0] <= X_TOL.mean and m[1] <= DET_OVER


def one():
    cfgs = {}
    for name, bits in ONE.items():
        for n in bits:
            sub = n if name == "sub" else WIDE
            cfgs[name, n] = DetCfg(sub, min(n if name == "res" else WIDE, sub), n if name == "const" else WIDE)
    m = dict(zip(cfgs, measure(list(cfgs.values()), BATCHES).mean(axis=0)))
    save_widths("detector_inner", {name: {cfgs[name, n].formats()[name]: m[name, n][0] for n in bits}
                                   for name, bits in ONE.items()}, "LSB")
    for (name, n), v in m.items():
        print(f"{name:5} {n:2} bits: mean {v[0]:.4f} LSB, above {X_TOL.max} LSB {v[1]:.2%}  {'ok' if allowed(v) else '-'}")
    print("Smallest:", {name: min((n for n in bits if allowed(m[name, n])), default=None) for name, bits in ONE.items()})


def joint(start):
    cfgs = [DetCfg(*c) for c in itertools.product(*(range(n, n + 3) for n in start)) if c[1] <= c[0]]
    m = measure(cfgs, BATCHES).mean(axis=0)
    with open(csv_path("detector_inner_joint"), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["sub", "res", "const", "mean_LSB", "above_max", "allowed"])
        for c, v in zip(cfgs, m):
            w.writerow([c.sub, c.res, c.const, f"{v[0]:.4f}", f"{v[1]:.5f}", int(allowed(v))])
            print(f"{c.sub} {c.res} {c.const}: mean {v[0]:.4f} LSB, above {X_TOL.max} LSB {v[1]:.2%}  "
                  f"{'ok' if allowed(v) else '-'}")


def check(cfg=DetCfg()):
    a = measure([cfg], BATCHES_CHECK)[:, 0]
    m, err = a.mean(axis=0), a.std(axis=0) / len(a) ** 0.5
    loss, loss_err = loss_db(*np.split(a[:, 7:], 2, axis=1))
    print(f"{cfg}, {len(a) * FRAMES * N_SC} vectors")
    print(f"farther than the golden answer: mean {m[0]:.4f} +- {err[0]:.4f} LSB (limit {X_TOL.mean}), above {X_TOL.max} LSB "
          f"{m[1]:.2%} +- {err[1]:.2%} (limit {DET_OVER:.1%})  {'ok' if allowed(m) else 'TOO MUCH'}")
    print(f"distance of the answer: mean error {m[4]:.2f} LSB (limit {PED_TOL.mean}), above {PED_TOL.max} LSB {m[5]:.3%} "
          f"(limit {DET_OVER:.1%})")
    print(f"second distances: above {OTHER_MAX} LSB {m[6]:.2%} (limit {OTHER_OVER:.0%})")
    print(f"LLRs: loss {loss:+.4f} +- {loss_err:.4f} dB (limit {INFO_TOL})")
    print(f"laps: mean {m[2]:.2f}, stopped at {MAX_LAPS}: {m[3]:.3%}")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("step", choices=("one", "joint", "check"))
    ap.add_argument("--start", type=int, nargs=3, default=(7, 6, 6), help="joint: smallest sub, res and const")
    a = ap.parse_args()
    if a.step == "one":
        one()
        plot()
    elif a.step == "joint":
        joint(a.start)
    else:
        check()
