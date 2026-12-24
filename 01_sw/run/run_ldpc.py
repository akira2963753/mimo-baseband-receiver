"""
LDPC decoder alone (802.11n, 648 bits, rate 1/2): no MIMO channel, QRD or detector. The codeword bits are sent as +1 and
-1 with white Gaussian noise and the LLRs are exact, so all errors come from the decoder.

A codeword is wrong if any of its 324 information bits is wrong. All decoders see the same codewords and noise. Two
comparisons, each changes one thing only; the figures go to results/fig/, the numbers behind them to results/csv/:

    ldpc_algorithm   Min-Sum against Normalized Min-Sum with two factors over Eb/N0 (layered, 8 iterations)
    ldpc_iteration   flooding against layered over the number of iterations (Normalized Min-Sum, fixed Eb/N0)

    python run/run_ldpc.py          simulate and draw
    python run/run_ldpc.py --plot   only draw again from the .csv files
"""
import argparse
import csv
import os
import sys
import time
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ldpc_code import N_CODE, N_INFO, encode  # noqa: E402
from models.ldpc import ldpc_float  # noqa: E402
from plot_style import INK, MUTED, csv_path, fer_axes, save_fig, snr_at  # noqa: E402

SEED = 2026
N_BATCH = 500           # codewords per batch
N_ITER = 8              # iterations of the design
MAX_ITER = 20
EBN0_ITER = 2.25        # Eb/N0 in dB of the comparison over the iterations, near FER = 1% of the design
FER_TARGET = 1e-2
MIN_ERRORS = 20         # points with fewer wrong codewords are too uncertain to draw
# Eb/N0 in dB: codewords
CODEWORDS = {1.0: 2000, 1.25: 2000, 1.5: 4000, 1.75: 6000, 2.0: 10000, 2.25: 20000, 2.5: 50000, 2.75: 60000, 3.0: 60000}
ALGORITHMS = {name: dict(beta=b, layered=True) for name, b in (("min_sum", 1.0), ("nms_0.75", 0.75), ("nms_0.875", 0.875))}
SCHEDULES = {name: dict(beta=0.875, layered=v) for name, v in (("flooding", False), ("layered", True))}
RED = dict(color="#D63830", marker="s", markeredgecolor=INK, markersize=6, lw=2.2, zorder=3)
BLUE = dict(color="#2A6FB0", marker="^", markersize=7, lw=2.2, zorder=4)
TEAL = dict(color="#00A3A3", marker="D", markeredgecolor=INK, markersize=5.5, lw=2.2, zorder=5)


def channel_llr(c, ebn0_db, rng):
    """Codewords (M, 648) -> exact LLRs after +1 / -1 transmission with noise."""
    sigma2 = 1 / (2 * N_INFO / N_CODE * 10 ** (ebn0_db / 10))
    return 2 / sigma2 * (1.0 - 2.0 * c + sigma2 ** 0.5 * rng.standard_normal(c.shape))


def wrong_words(bits, c):
    return (bits[:, :N_INFO] != c[:, :N_INFO]).any(axis=1)


def wrong_per_limit(llr, c, **decoder):
    """Wrong codewords (MAX_ITER,) for an iteration limit of 1 .. MAX_ITER. A word whose checks hold stays as it is."""
    out, done = np.zeros(MAX_ITER, dtype=int), 0
    for k in range(1, MAX_ITER + 1):
        bits, _, ok = ldpc_float(llr, k, **decoder)
        bad = wrong_words(bits, c)
        out[k - 1] = done + bad.sum()
        done += (bad & ok).sum()
        llr, c = llr[~ok], c[~ok]
    return out


def _job(args):
    ebn0, b = args
    rng = np.random.default_rng([SEED, int(round(100 * ebn0)) + 40_000, b])
    c = encode(rng.integers(0, 2, size=(N_BATCH, N_INFO)))
    llr = channel_llr(c, ebn0, rng)
    out = {n: wrong_words(ldpc_float(llr, N_ITER, **d)[0], c).sum() for n, d in ALGORITHMS.items()}
    if ebn0 == EBN0_ITER:
        out |= {n: wrong_per_limit(llr, c, **d) for n, d in SCHEDULES.items()}
    return out


def simulate():
    t0, wrong = time.perf_counter(), {}
    with ProcessPoolExecutor(max(1, os.cpu_count() - 2)) as pool:
        res = pool.map(_job, [(e, b) for e, n in CODEWORDS.items() for b in range(n // N_BATCH)])
        for e, n in CODEWORDS.items():
            part = [next(res) for _ in range(n // N_BATCH)]
            wrong[e] = {d: sum(p[d] for p in part) for d in part[0]}
            print(f"{e:.2f} dB  " + "  ".join(f"{d} {wrong[e][d] / n:.2e}" for d in ALGORITHMS)
                  + f"  ({time.perf_counter() - t0:.0f} s)", flush=True)
    _write("ldpc_algorithm", "ebn0_dB", ALGORITHMS, [(e, CODEWORDS[e], [w[d] for d in ALGORITHMS]) for e, w in wrong.items()])
    _write("ldpc_iteration", "iterations", SCHEDULES,
           [(k + 1, CODEWORDS[EBN0_ITER], [wrong[EBN0_ITER][d][k] for d in SCHEDULES]) for k in range(MAX_ITER)])


def _write(name, x, curves, rows):
    with open(csv_path(name), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow([x, "codewords"] + [f"{v}_{c}" for v in ("errors", "fer") for c in curves])
        for q, n, err in rows:
            w.writerow([q, n, *err] + [f"{e / n:.4e}" for e in err])


def _read(name, curve):
    """Points (x, FER) of one curve that have enough errors."""
    with open(csv_path(name), newline="") as f:
        rows = list(csv.reader(f))
    e, fer = rows[0].index(f"errors_{curve}"), rows[0].index(f"fer_{curve}")
    return zip(*[(float(r[0]), float(r[fer])) for r in rows[1:] if int(r[e]) >= MIN_ERRORS])


def plot_algorithm():
    low = 1e-4
    fig, ax = fer_axes(f"LDPC decoder only (802.11n, 648 bits, rate 1/2), layered, {N_ITER} iterations", "Eb/N0 (dB)", low)
    for c, label, st in (("min_sum", "Min-Sum", RED), ("nms_0.75", "Normalized Min-Sum, factor 0.75", TEAL),
                         ("nms_0.875", "Normalized Min-Sum, factor 0.875", BLUE)):
        x, fer = _read("ldpc_algorithm", c)
        s = snr_at(FER_TARGET, x, fer)
        ax.plot(x, fer, label=f"{label}  [{s:.2f} dB]", **st)
        ax.plot([s, s], [low, FER_TARGET], ls=":", lw=1.4, color=st["color"], zorder=2)
    ax.axhline(FER_TARGET, color="#8C95A0", ls="--", lw=1.1, zorder=1)
    ax.text(min(CODEWORDS), FER_TARGET * 0.9, "FER = 1%", fontsize=9.5, color=MUTED, va="top")
    save_fig(fig, ax, "ldpc_algorithm", "lower left")


def plot_iteration():
    low = 1e-3
    fig, ax = fer_axes(f"LDPC decoder only (802.11n, 648 bits, rate 1/2), factor 0.875, Eb/N0 = {EBN0_ITER} dB",
                       "Maximum number of iterations", low)
    for c, label, st in (("flooding", "Flooding", RED), ("layered", "Layered", BLUE)):
        x, fer = _read("ldpc_iteration", c)
        ax.plot(x, fer, label=f"{label}  [{fer[N_ITER - 1]:.1%} at {N_ITER} iterations]", **st)
    ax.axvline(N_ITER, color="#8C95A0", ls=":", lw=1.4, zorder=1)
    ax.set_xticks(range(2, MAX_ITER + 1, 2))
    save_fig(fig, ax, "ldpc_iteration", "upper right")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--plot", action="store_true")
    if not ap.parse_args().plot:
        simulate()
    plot_algorithm()
    plot_iteration()
