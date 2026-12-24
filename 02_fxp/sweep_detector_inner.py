"""
Word lengths inside the detector, with the bit-true model detector_fxp.py: fraction bits of the subtraction (y, r s and z), of
the residual and of the constants cos and sin. They are not part of the SPEC, only a start for the RTL. The measure is how
much farther than the golden answer the answer is, in LSB of the distance and calculated in floating point (X_TOL and
DET_OVER of fixed.py), at SNR = 16 dB. It compares vector by vector, so it needs much less data than an error rate.

    one     each word length alone, the other two with 12 bits
            (bottom of results/fig/detector_width.png, the numbers behind it in results/csv/detector_inner.csv)
    joint   all combinations of 3 values each, from the smallest that are allowed alone or miss it by less than the
            statistical error, without a residual finer than z (results/csv/detector_inner_joint.csv)
    check   the default of detector_fxp.py with more data, also the loss of SNR, the laps and the output PED

    python sweep_detector_inner.py one | joint | check      simulate, about 1 minute each
    python sweep_detector.py --plot                         only draw again from the .csv files
"""
import argparse
import csv
import itertools
import os
from concurrent.futures import ProcessPoolExecutor

import numpy as np

from fixed import DET_OVER, PED, PED_TOL, X_TOL       # comes first, it makes the modules of 01_sw known
from detector_fxp import DetCfg, bestfirst_fxp
from models.bestfirst import MAX_LAPS
from plot_style import csv_path
from psk16 import SYM, idx_to_bits
from sweep_detector import inputs, mul, plot, search
from widths import save_widths

SEED = 2026
SNR = 16
FRAMES = 10                 # per batch
BATCHES = 24                # about 30000 vectors
BATCHES_CHECK = 160         # about 200000 vectors
WIDE = 12
ONE = {"sub": range(5, 11), "res": range(4, 10), "const": range(5, 11)}
SLOPE = 0.206               # of ln(bit error rate) per dB at 16 dB, from sweep_detector.py


def _job(args):
    """
    One batch, for every setting: mean excess, share above the maximum, laps, share at the lap limit, bit errors, bit errors of
    the golden search, mean PED error, share above its maximum.
    """
    cfgs, b = args
    k, r, yt = inputs(FRAMES, SNR, np.random.default_rng([SEED, 100_000, b]))
    dist = lambda x: np.minimum(np.sum(np.abs(yt - mul(r, SYM[x])) ** 2, axis=1), PED.limit)
    errors = lambda x: np.sum(idx_to_bits(x) != idx_to_bits(k))
    gold, d = search(r, yt)
    d = np.minimum(d, PED.limit)
    out = []
    for cfg in cfgs:
        x, ped, laps = bestfirst_fxp(r, yt, cfg)
        far = np.maximum(dist(x) - d, 0) / PED.lsb
        e = np.abs(np.minimum(dist(x), PED.limit - PED.lsb) - ped) / PED.lsb
        out.append((far.mean(), np.mean(far > X_TOL.max + 1e-6), laps.mean(), np.mean(laps == MAX_LAPS), errors(x), errors(gold),
                    e.mean(), np.mean(e > PED_TOL.max + 1e-6)))
    return out


def measure(cfgs, batches):
    """Results of _job as an array (batches, settings, 8)."""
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
            print(f"{c.sub} {c.res} {c.const}: mean {v[0]:.4f} LSB, above {X_TOL.max} LSB {v[1]:.2%}  {'ok' if allowed(v) else '-'}")


def check(cfg=DetCfg()):
    a = measure([cfg], BATCHES_CHECK)[:, 0]
    m, err = a.mean(axis=0), a.std(axis=0) / len(a) ** 0.5
    loss, loss_err = (v / m[5] / SLOPE for v in (m[4] - m[5], np.std(a[:, 4] - a[:, 5]) / len(a) ** 0.5))
    print(f"{cfg}, {len(a) * FRAMES * 127} vectors")
    print(f"farther than the golden answer: mean {m[0]:.4f} +- {err[0]:.4f} LSB (limit {X_TOL.mean}), above {X_TOL.max} LSB "
          f"{m[1]:.2%} +- {err[1]:.2%} (limit {DET_OVER:.1%})  {'ok' if allowed(m) else 'TOO MUCH'}")
    print(f"output PED: mean error {m[6]:.2f} LSB (limit {PED_TOL.mean}), above {PED_TOL.max} LSB {m[7]:.3%} (limit {DET_OVER:.1%})")
    print(f"loss of SNR {loss:+.4f} +- {loss_err:.4f} dB; laps: mean {m[2]:.2f}, stopped at {MAX_LAPS}: {m[3]:.3%}")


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
