"""
LLR calculation alone, with the true channel and the true noise variance: no channel estimator or LDPC. The LLRs of the
receiver, from the leaves that the search visits, are compared with the exact max-log LLRs, the smallest distances of all
16^4 leaves. Both see the same bits, channels and noise. The figures go to results/fig/, the numbers behind them to
results/csv/:

    llr_magnitude     size of the LLRs against the exact ones, at one SNR
    llr_information   information that the LLR of one coded bit carries over the SNR

Information = 1 - mean(log2(1 + exp(-a x LLR))) with x = +1 for bit 0 and -1 for bit 1: 1 if the LLRs always tell the bit,
0 if they tell nothing, and lower if wrong bits have large LLRs. The factor a is the best one for each curve, because a
common factor on all LLRs makes no difference to the Min-Sum decoder.

    python run/run_llr.py          simulate and draw, about half a minute
    python run/run_llr.py --plot   only draw again from the .csv files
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
import channel  # noqa: E402
from ml_ref import maxlog_float  # noqa: E402
from models.bestfirst import MARGIN, bestfirst_float  # noqa: E402
from models.llr import LLR_MAX, llr_float  # noqa: E402
from models.qrd import qrd_float  # noqa: E402
from plot_style import INK, MUTED, csv_path, new_axes, save_fig  # noqa: E402
from tx import gen_bits, psk16_map  # noqa: E402

SEED = 2026
N_BATCH = 500           # vectors per batch, each with its own channel
BATCHES = 20            # per SNR
SNR = range(10, 21)
SNR_WORK = 14           # with the true channel the whole system reaches FER = 1% near this SNR
INFO_WORK = 0.7         # information of the LLRs of the receiver at this point
SCALES = np.geomspace(0.2, 2, 47)
BINS = np.arange(0, 12.5, 0.5)
CURVES = {
    "exact": dict(label="Exact max-log, all 65536 leaves", color=INK, marker="o", markerfacecolor="white",
                  markeredgewidth=1.6, markersize=7.5, lw=2.6, zorder=3),
    "margin": dict(label=f"Visited leaves, margin {MARGIN} σ² (receiver)", color="#2A6FB0", marker="^",
                   markersize=7, lw=2.2, zorder=5),
    "no_margin": dict(label="Visited leaves, no margin", color="#D63830", marker="s", markeredgecolor=INK, markersize=6,
                      lw=2.2, zorder=4),
}


def _job(args):
    """-> x (n, 4, 4), LLRs of every curve and the laps of the receiver. All SNRs see the same bits and channels."""
    snr, b = args
    rng = np.random.default_rng([SEED, 50_000, b])
    sigma2 = channel.snr_to_sigma2(snr)
    bits = gen_bits(N_BATCH, 1, 1, rng)
    H = channel.gen_channel(N_BATCH, "flat", rng, n_sc=1)
    y = channel.apply_channel(psk16_map(bits), H, sigma2, rng)
    R, y_tilde, _ = qrd_float(H[:, 0], y[:, :, 0])
    llr = [maxlog_float(R, y_tilde, sigma2)[:, 0]]
    for margin in (MARGIN, 0):
        *leaf, laps = bestfirst_float(R, y_tilde, margin=margin * sigma2)
        llr.append(llr_float(*leaf, sigma2)[:, 0])
        if margin:
            receiver_laps = laps[:, 0]
    return 1.0 - 2.0 * bits.reshape(-1, 4, 4), *llr, receiver_laps


def information(x, llr):
    return max(1 - np.logaddexp(0, -a * x * llr).mean() / np.log(2) for a in SCALES)


def simulate():
    t0 = time.perf_counter()
    with ProcessPoolExecutor(max(1, os.cpu_count() - 2)) as pool, open(csv_path("llr_information"), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["snr_dB", "vectors", *CURVES])
        res = pool.map(_job, [(s, b) for s in SNR for b in range(BATCHES)])
        for s in SNR:
            x, *llr, laps = (np.concatenate(v) for v in zip(*[next(res) for _ in range(BATCHES)]))
            info = [information(x, v) for v in llr]
            w.writerow([s, len(x)] + [f"{v:.4f}" for v in info])
            print(f"{s} dB  " + "  ".join(f"{c} {v:.4f}" for c, v in zip(CURVES, info))
                  + f"  other sign {np.mean(llr[0] * llr[1] < 0):.2%}  laps {laps.mean():.1f}"
                  + f"  ({time.perf_counter() - t0:.0f} s)", flush=True)
            if s == SNR_WORK:
                _write_magnitude(np.abs(llr[0]), np.abs(llr[1]))


def _write_magnitude(exact, llr):
    with open(csv_path("llr_magnitude"), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["exact", "llrs", "p10", "median", "p90"])
        for a, b in zip(BINS, BINS[1:]):
            v = llr[(exact >= a) & (exact < b)]
            w.writerow([(a + b) / 2, len(v)] + [f"{q:.3f}" for q in np.percentile(v, (10, 50, 90))])


def _read(name):
    with open(csv_path(name), newline="") as f:
        rows = list(csv.DictReader(f))
    return {c: np.array([float(r[c]) for r in rows]) for c in rows[0]}


def plot_magnitude():
    d = _read("llr_magnitude")
    fig, ax = new_axes(f"LLR calculation only, 4x4 16-PSK, true channel, SNR = {SNR_WORK} dB",
                       "Size of the exact max-log LLR", "Size of the LLR of the receiver")
    ax.fill_between(d["exact"], d["p10"], d["p90"], color="#2A6FB0", alpha=0.18, lw=0, label="Middle 80% of the LLRs")
    ax.plot(d["exact"], d["median"], color="#2A6FB0", marker="^", markersize=6, lw=2.2, zorder=4, label="Median")
    ax.plot([0, LLR_MAX, BINS[-1]], [0, LLR_MAX, LLR_MAX], color=INK, ls="--", lw=1.6, zorder=5,
            label=f"Equal to the exact LLR, limit ±{LLR_MAX:g}")
    ax.set_xlim(0, BINS[-1])
    ax.set_ylim(0, 1.25 * LLR_MAX)
    ax.set_xticks(range(0, int(BINS[-1]) + 1, 2))
    save_fig(fig, ax, "llr_magnitude", "lower right")


def plot_information():
    d = _read("llr_information")
    low = 0.35
    fig, ax = new_axes("LLR calculation only, 4x4 16-PSK, true channel, floating point", "SNR (dB)",
                       "Information per coded bit")
    for c, st in CURVES.items():
        s = np.interp(INFO_WORK, d[c], d["snr_dB"])
        ax.plot(d["snr_dB"], d[c], **{**st, "label": f"{st['label']}  [{s:.1f} dB]"})
        ax.plot([s, s], [low, INFO_WORK], ls=":", lw=1.4, color=st["color"], zorder=2)
    ax.axhline(INFO_WORK, color="#8C95A0", ls="--", lw=1.1, zorder=1)
    ax.text(SNR[0], INFO_WORK + 0.008, f"information = {INFO_WORK}", fontsize=9.5, color=MUTED)
    ax.set_xticks(list(SNR))
    ax.set_ylim(low, 1)
    save_fig(fig, ax, "llr_information", "upper left")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--plot", action="store_true")
    if not ap.parse_args().plot:
        simulate()
    plot_magnitude()
    plot_information()
