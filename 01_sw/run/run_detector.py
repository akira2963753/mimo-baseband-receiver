"""
Detector alone, with the true channel and without coding: BER of QRD + Best-First and sorted QRD + Best-First against exact
ML, all on the same bits, channels and noise. Best-First runs with the L2 and with the L1 norm. The system uses QRD +
Best-First with L2. There are no LLRs here, so the search has no margin, which does not change its best leaf. The figure
goes to results/fig/ber_ml_vs_bestfirst.png, the numbers behind it to results/csv/:

    python run/run_detector.py          simulate and draw, about 2 minutes
    python run/run_detector.py --plot   only draw again from the .csv file
"""
import argparse
import csv
import os
import sys
import time
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np
from matplotlib.ticker import FixedLocator, FuncFormatter

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from channel import N_SC  # noqa: E402
from plot_style import GRID, INK, MUTED, csv_path, new_axes, save_fig, snr_at  # noqa: E402
from system import SystemCfg, run_batch  # noqa: E402

NAME = "ber_ml_vs_bestfirst"
N_BIT = 16 * N_SC   # bits per frame
SEED = 2026
N_BATCH = 100       # frames per batch, one frame = 255 vectors
# SNR in dB: frames
FRAMES = {12: 2000, 14: 2000, 16: 2000, 18: 2000, 19: 4000, 20: 8000, 21: 8000, 22: 8000, 23: 8000, 24: 8000,
          25: 8000, 26: 8000}
# The ML result does not depend on the QRD, so it runs only once
CONFIGS = {name: SystemCfg(mode={"che": "perfect", "qrd": qrd, "det": det}, ml=name == "qrd") for name, qrd, det in (
    ("qrd", "float", "bestfirst_float"), ("sqrd", "sorted_float", "bestfirst_float"),
    ("qrd_l1", "float", "bestfirst_l1_float"), ("sqrd_l1", "sorted_float", "bestfirst_l1_float"))}
CURVES = ("ml", *CONFIGS)
BER_TARGET = 3e-3
STYLE = {
    "ber_ml": dict(color=INK, lw=2.8, marker="o", markersize=7.5, markerfacecolor="white", markeredgewidth=1.6,
                   zorder=3),
    "ber_qrd": dict(color="#D63830", lw=2.0, marker="s", markersize=5.5,
                    markeredgecolor=INK, markeredgewidth=1.0, zorder=4),
    "ber_sqrd": dict(color="#2A6FB0", lw=2.0, marker="^", markersize=5.5,
                     zorder=5),
    "ber_qrd_l1": dict(color="#E39A00", lw=2.0, marker="D", markersize=5,
                       markeredgecolor=INK, markeredgewidth=1.0, zorder=4),
    "ber_sqrd_l1": dict(color="#00A3A3", lw=2.0, marker="v", markersize=5.5, zorder=5),
}


def _job(args):
    snr, b = args
    seed = [SEED, int(round(100 * snr)) + 10_000, b]
    res = {name: run_batch(cfg, snr, N_BATCH, seed) for name, cfg in CONFIGS.items()}
    return {"ml": res["qrd"]["ml"]} | {name: r["det"] for name, r in res.items()}


def simulate():
    t0 = time.perf_counter()
    with ProcessPoolExecutor(max(1, os.cpu_count() - 2)) as pool, open(csv_path(NAME), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["snr_dB", "vectors"] + [f"ber_{c}" for c in CURVES] + [f"std_err_{c}" for c in CURVES])
        for snr, n_frame in FRAMES.items():
            res = list(pool.map(_job, [(snr, b) for b in range(n_frame // N_BATCH)]))
            # BER per frame: the vectors of one frame share a channel, so frames are the independent samples
            ber = [np.concatenate([r[c] for r in res]) / N_BIT for c in CURVES]
            mean = [b.mean() for b in ber]
            w.writerow([snr, len(ber[0]) * N_BIT // 16]
                       + [f"{v:.4e}" for v in mean + [b.std() / len(b) ** 0.5 for b in ber]])
            print(f"{snr:>3} dB  " + "  ".join(f"{c} {m:.3e}" for c, m in zip(CURVES, mean))
                  + f"  ({time.perf_counter() - t0:.0f} s)", flush=True)


def plot():
    """All curves with a zoom at the target BER."""
    with open(csv_path(NAME), newline="") as f:
        rows = list(csv.DictReader(f))
    snr = [float(r["snr_dB"]) for r in rows]
    ber = {c: [float(r[c]) for r in rows] for c in STYLE}
    cross = {c: snr_at(BER_TARGET, snr, ber[c]) for c in STYLE}
    found = all(cross.values())
    label = {c: "ML (exact)" if c == "ber_ml" else
             f"{'Sorted QRD' if 'sqrd' in c else 'QRD'} + Best-First ({'L1' if c.endswith('_l1') else 'L2'})" for c in STYLE}
    if found:
        for c in label:
            gap = cross[c] - cross["ber_ml"]
            label[c] += f"  [{cross[c]:.2f} dB]" if c == "ber_ml" else f"  (+{gap:.2f} dB vs. ML)"

    fig, ax = new_axes("4x4 16-PSK, 16-tap Rayleigh channel, floating point, perfect channel knowledge", "SNR (dB)",
                       "Uncoded bit error rate (BER)")
    for c, st in STYLE.items():
        ax.semilogy(snr, ber[c], label=label[c], **st)
    ax.axhline(BER_TARGET, color="#8C95A0", ls="--", lw=1.1, zorder=1)
    ax.text(snr[0] + 0.1, BER_TARGET * 0.88, r"BER = $3\times10^{-3}$", fontsize=9.5, color=MUTED, va="top")
    ax.set_ylim(1e-4, 1)
    ax.minorticks_off()

    if found:
        mid = (min(cross.values()) + max(cross.values())) / 2
        zoom = ax.inset_axes([0.61, 0.63, 0.37, 0.35])
        for c, st in STYLE.items():
            zoom.semilogy(snr, ber[c], **st)
        zoom.axhline(BER_TARGET, color="#8C95A0", ls="--", lw=1.0, zorder=1)
        zoom.set_xlim(mid - 0.6, mid + 0.6)
        zoom.set_ylim(1.7e-3, 4.8e-3)
        for c, st in STYLE.items():                 # crossing of every curve, down to the SNR axis
            zoom.plot([cross[c]] * 2, [1.7e-3, BER_TARGET], ls=":", lw=1.4, color=st["color"], zorder=2)
        zoom.yaxis.set_major_locator(FixedLocator([2e-3, 3e-3, 4e-3]))
        zoom.yaxis.set_major_formatter(FuncFormatter(lambda v, _: rf"${v * 1e3:.0f}\times10^{{-3}}$"))
        zoom.minorticks_off()
        zoom.grid(True, color=GRID, lw=0.7)
        zoom.set_axisbelow(True)
        zoom.tick_params(colors="#262626", labelsize=9)
        for t in zoom.get_xticklabels():            # keeps the lines of the zoom frame behind the numbers
            t.set_bbox(dict(facecolor="white", edgecolor="none", pad=1))
        ax.indicate_inset_zoom(zoom, edgecolor="#8C95A0", lw=1.0)

    save_fig(fig, ax, NAME, "lower left")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--plot", action="store_true")
    if not ap.parse_args().plot:
        simulate()
    plot()
