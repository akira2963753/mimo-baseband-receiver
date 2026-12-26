"""
Word lengths inside the LDPC decoder, with the integer model ldpc_fxp.py: the messages, the sums and the step size of both.
The SPEC only recommends them, the RTL may use others. The LLRs come from the receiver with rounded interfaces (rounded.py) at
SNR_LDPC, near FER = 1%, because the decoder hardly ever fails at 16 dB. The FER is compared with the floating-point decoder on
the same LLRs and converted to a loss of SNR. The statistical error is about 0.03 dB near the limit.

    ldpc_width  loss over the range of the messages, over the range of the sums, both with the step size of the LLRs, and over
                the step size with the same ranges (results/fig/ldpc_width.png, the numbers behind it in
                results/csv/ldpc_width.csv)
    printed     the chosen settings with all three ways to round 0.875 x

    python run/sweep_ldpc.py          simulate and draw, about 1.5 minutes
    python run/sweep_ldpc.py --plot   only draw again from the .csv file
"""
import argparse
import os
import sys
from concurrent.futures import ProcessPoolExecutor
from dataclasses import replace
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from fixed import FER_TOL  # noqa: E402  (first: finds 01_sw)
import fxp_models.rounded  # noqa: E402, F401     adds the versions "rounded"
from fxp_models.ldpc_fxp import SCALE, LdpcFxpCfg, ldpc_fxp  # noqa: E402
from models.ldpc import ldpc_float  # noqa: E402
from system import SystemCfg, coded_llrs  # noqa: E402
from widths import Row, plot_widths, save_widths  # noqa: E402

SEED = 2026
SNR_LDPC = 15.5             # dB
BATCHES = 112
FRAMES = 100                # per batch, 6 codewords each
SLOPE = 2.6                 # of ln(FER) per dB, from results/csv/system_fer.csv between 15 and 15.5 dB
FRONT = SystemCfg(mode={m: "rounded" for m in ("che", "qrd", "det", "llr")})
BEST = LdpcFxpCfg()
SWEEP = {
    "msg": [replace(BEST, msg_bits=BEST.msg_bits + n) for n in range(-2, 3)],
    "sum": [replace(BEST, sum_bits=BEST.sum_bits + n) for n in range(-2, 3)],
    "step": [LdpcFxpCfg(BEST.sum_bits + n, BEST.msg_bits + n, BEST.frac + n) for n in range(-1, 3)],
    "rounding": [replace(BEST, rounding=r) for r in SCALE],
}
CFGS = list(dict.fromkeys(c for cfgs in SWEEP.values() for c in cfgs))


def _job(b):
    """Wrong codewords of one batch: floating point, then every setting."""
    llr, info = coded_llrs(FRONT, SNR_LDPC, FRAMES, [SEED, 120_000, b])
    wrong = lambda bits: np.any(bits[:, :info.shape[1]] != info, axis=1).sum()
    return [wrong(ldpc_float(llr)[0])] + [wrong(ldpc_fxp(llr, c)[0]) for c in CFGS]


def simulate():
    with ProcessPoolExecutor(max(1, os.cpu_count() - 2)) as pool:
        e = np.array(list(pool.map(_job, range(BATCHES))), dtype=float)
    ref, e = e[:, 0], dict(zip(CFGS, e[:, 1:].T))
    loss = {c: np.log(v.mean() / ref.mean()) / SLOPE for c, v in e.items()}
    error = {c: np.std(v - ref) / BATCHES ** 0.5 / ref.mean() / SLOPE for c, v in e.items()}
    save_widths("ldpc_width", {name: {c.formats()["sum" if name == "sum" else "msg"]: loss[c] for c in SWEEP[name]}
                               for name in ("msg", "sum", "step")})
    print(f"Floating point: {ref.sum():.0f} of {3 * FRAMES * BATCHES} codewords wrong")
    for c in CFGS:
        print(f"messages {c.formats()['msg']}, sums {c.formats()['sum']}, 0.875 x rounded {c.rounding:8} "
              f"{loss[c]:+.3f} +- {error[c]:.3f} dB  {'ok' if loss[c] <= FER_TOL else '-'}")


def plot():
    f = BEST.formats()
    plot_widths("ldpc_width", Row("ldpc_width", {"msg": ("Messages, step size 1/2", f["msg"]),
                                                 "sum": ("Sums, step size 1/2", f["sum"]),
                                                 "step": ("Step size of both, format of the messages", f["msg"])},
                                  "Loss of SNR (dB)", FER_TOL, 0.16))


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--plot", action="store_true")
    if not ap.parse_args().plot:
        simulate()
    plot()
