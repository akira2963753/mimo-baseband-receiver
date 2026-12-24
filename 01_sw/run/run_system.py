"""
Whole receiver: channel estimator, QRD, Best-First, LLRs and LDPC decoder, all in floating point with the settings of
system.py. Counts the wrong codewords (any of the 324 information bits wrong) over the SNR, once with the true channel and
once with the channel from the estimator. Both see the same bits, channels and noise, so the distance between the curves
is the price of the channel estimation. The noise variance is always the true one.

The figure goes to results/fig/system_fer.png, the numbers behind it to results/csv/:

    python run/run_system.py          simulate and draw, under a minute
    python run/run_system.py --plot   only draw again from the .csv file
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
from frame import N_CW  # noqa: E402
from plot_style import INK, MUTED, csv_path, fer_axes, save_fig, snr_at  # noqa: E402
from system import SystemCfg, run_coded_batch  # noqa: E402

SEED = 2026
N_BATCH = 100           # frames per batch: 1 data symbol, so 3 codewords, and a new channel in every frame
FER_TARGET = 1e-2
SNR_TARGET = 16.5       # dB, the system has to reach FER_TARGET here, fixed point included
MIN_ERRORS = 20         # points with fewer wrong codewords are too uncertain to draw
CFG = {"true_H": SystemCfg(mode={"che": "perfect"}), "estimated_H": SystemCfg()}
# SNR in dB: batches
BATCHES = {
    "true_H": {13: 10, 13.5: 10, 14: 15, 14.5: 25, 15: 50, 15.5: 80},
    "estimated_H": {13: 10, 13.5: 10, 14: 10, 14.5: 10, 15: 20, 15.5: 30, 16: 60, 16.5: 120},
}
STYLE = {
    "true_H": dict(label="True channel", color=INK, marker="o", markerfacecolor="white", markeredgewidth=1.6,
                   markersize=7.5, lw=2.6, zorder=3),
    "estimated_H": dict(label="Estimated channel, the whole receiver", color="#2A6FB0", marker="^", markersize=7, lw=2.2,
                        zorder=4),
}


def _job(args):
    """Wrong codewords per frame and LDPC iterations per frame."""
    curve, snr, b = args
    wrong, _, it = run_coded_batch(CFG[curve], snr, N_BATCH, [SEED, int(round(100 * snr)) + 20_000, b])["ldpc"]
    return wrong, it


def simulate():
    t0 = time.perf_counter()
    points = [(c, s, n) for c, d in BATCHES.items() for s, n in d.items()]
    with ProcessPoolExecutor(max(1, os.cpu_count() - 2)) as pool, open(csv_path("system_fer"), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["channel", "snr_dB", "codewords", "errors", "fer", "std_err", "mean_iterations"])
        res = pool.map(_job, [(c, s, b) for c, s, n in points for b in range(n)])
        for c, s, n in points:
            wrong, it = (np.concatenate(v) for v in zip(*[next(res) for _ in range(n)]))
            # The codewords of one frame share a channel, so frames are the independent samples
            fer, err = wrong.mean() / N_CW, wrong.std(ddof=1) / N_CW / len(wrong) ** 0.5
            w.writerow([c, s, N_CW * len(wrong), wrong.sum(), f"{fer:.4e}", f"{err:.1e}", f"{it.mean() / N_CW:.2f}"])
            print(f"{c:>12} {s:5.1f} dB  FER {fer:.2e} +- {err:.0e}  {wrong.sum()} of {N_CW * len(wrong)}"
                  f"  iterations {it.mean() / N_CW:.2f}  ({time.perf_counter() - t0:.0f} s)", flush=True)


def plot():
    low = 1e-3
    with open(csv_path("system_fer"), newline="") as f:
        rows = [r for r in csv.DictReader(f) if int(r["errors"]) >= MIN_ERRORS]
    fig, ax = fer_axes("Whole receiver, 4x4 16-PSK, 8-tap Rayleigh channel, LDPC rate 1/2, floating point", "SNR (dB)", low)
    for c, st in STYLE.items():
        snr, fer = zip(*[(float(r["snr_dB"]), float(r["fer"])) for r in rows if r["channel"] == c])
        s = snr_at(FER_TARGET, snr, fer)
        ax.plot(snr, fer, **{**st, "label": f"{st['label']}  [{s:.1f} dB]"})
        ax.plot([s, s], [low, FER_TARGET], ls=":", lw=1.4, color=st["color"], zorder=2)
        print(f"{c}: FER = {FER_TARGET:.0%} at {s:.2f} dB")
    ax.axhline(FER_TARGET, color="#8C95A0", ls="--", lw=1.1, zorder=1)
    ax.text(min(BATCHES["true_H"]), FER_TARGET * 0.92, "FER = 1%", fontsize=9.5, color=MUTED, va="top")
    ax.axvline(SNR_TARGET, color="#D63830", ls="--", lw=1.6, zorder=2, label=f"Target of the fixed-point receiver, {SNR_TARGET} dB")
    save_fig(fig, ax, "system_fer", "lower left")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--plot", action="store_true")
    if not ap.parse_args().plot:
        simulate()
    plot()
