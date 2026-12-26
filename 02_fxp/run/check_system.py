"""
Whole receiver with the inputs and outputs of the modules rounded to the formats of fixed.py (rounded.py), against the same
receiver in floating point (01_sw/run/run_system.py). Both see the same bits, channels and noise. The LDPC decoder is the
integer one. The figure goes to results/fig/system_fer.png, the numbers behind it to results/csv/system_fer.csv.

    python run/check_system.py          simulate and draw, about half a minute
    python run/check_system.py --plot   only draw again from the .csv files
"""
import argparse
import csv
import os
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from fixed import HERE  # noqa: E402  (first: finds 01_sw)
import run_system as ref  # noqa: E402
import fxp_models.rounded  # noqa: E402, F401     adds the versions "rounded"
from plot_style import INK, MUTED, csv_path, fer_axes, save_fig, snr_at  # noqa: E402
from system import SystemCfg, run_coded_batch  # noqa: E402

CFG = SystemCfg(mode={m: "rounded" for m in ("che", "qrd", "det", "llr", "ldpc")})
BATCHES = ref.BATCHES["estimated_H"]
FLOAT = HERE.parent / "01_sw" / "results" / "csv" / "system_fer.csv"


def _job(args):
    """Wrong codewords per frame."""
    snr, b = args
    return run_coded_batch(CFG, snr, ref.N_BATCH, [ref.SEED, int(round(100 * snr)) + 20_000, b])["ldpc"][0]


def simulate():
    with ProcessPoolExecutor(max(1, os.cpu_count() - 2)) as pool, open(csv_path("system_fer"), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["snr_dB", "codewords", "errors", "fer"])
        res = pool.map(_job, [(s, b) for s, n in BATCHES.items() for b in range(n)])
        for s, n in BATCHES.items():
            wrong = np.concatenate([next(res) for _ in range(n)])
            w.writerow([s, ref.N_CW * len(wrong), wrong.sum(), f"{wrong.mean() / ref.N_CW:.4e}"])


def plot():
    low = 1e-3
    fig, ax = fer_axes("Whole receiver, 4x4 16-PSK, 16-tap Rayleigh channel, LDPC rate 1/2", "SNR (dB)", low)
    for path, label, st in ((FLOAT, "Floating point", dict(color=INK, marker="o", mfc="white", mew=1.6, ms=8, lw=2.6)),
                            (csv_path("system_fer"), "Fixed-point interfaces and LDPC decoder",
                             dict(color="#2A6FB0", marker="^", ms=7, lw=2.2, ls="--"))):
        with open(path, newline="") as f:
            rows = [r for r in csv.DictReader(f) if r.get("channel", "estimated_H") == "estimated_H"]
        snr, fer = zip(*[(float(r["snr_dB"]), float(r["fer"])) for r in rows])
        s = snr_at(ref.FER_TARGET, snr, fer)
        ax.plot(snr, fer, label=f"{label}  [{s:.2f} dB]", **st)
        print(f"{label}: FER = {ref.FER_TARGET:.0%} at {s:.2f} dB")
    ax.axhline(ref.FER_TARGET, color="#8C95A0", ls="--", lw=1.1, zorder=1)
    ax.text(min(BATCHES), ref.FER_TARGET * 0.92, "FER = 1%", fontsize=9.5, color=MUTED, va="top")
    ax.axvline(ref.SNR_TARGET, color="#D63830", ls="--", lw=1.6, zorder=2, label=f"Target, {ref.SNR_TARGET} dB")
    save_fig(fig, ax, "system_fer", "lower left")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--plot", action="store_true")
    if not ap.parse_args().plot:
        simulate()
    plot()
