"""
Error of the estimated channel against the true one, only the channel estimator: no QRD, detector or LDPC.

    error = mean |H_est - H|^2 / mean |H|^2, in dB

Both estimators see the same channels and noise. Writes results/fig/che_error.png and the numbers behind it to
results/csv/, in about 10 seconds:

    python run/run_che.py
"""
import csv
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import channel  # noqa: E402
from frame import pilot_symbols  # noqa: E402
from models.che import che_float, che_smooth_float  # noqa: E402
from plot_style import INK, MUTED, csv_path, new_axes, save_fig  # noqa: E402

SEED = 2026
FRAMES = 1000       # channels per SNR
SNR = range(10, 27)
SNR_WORK = 16       # the whole system works around this SNR
CHE = {"plain": che_float, "smooth": che_smooth_float}
STYLE = {
    "plain": dict(label="Without smoothing", color="#D63830", marker="s", markeredgecolor=INK, markersize=6),
    "smooth": dict(label="With smoothing, [1 2 1] / 4", color="#2A6FB0", marker="^", markersize=7),
}


def che_error(snr, frames=FRAMES):
    """Error of every estimator in dB. snr = None: no noise, only the error of the method itself."""
    seed = [SEED, 0 if snr is None else int(round(100 * snr)) + 30_000]
    rng = np.random.default_rng(seed)
    H = channel.gen_channel(frames, "tdl8", rng)
    x = np.broadcast_to(pilot_symbols(), (frames, 4, channel.N_SC, channel.N_TX))
    y = channel.apply_channel(x, H, 0 if snr is None else channel.snr_to_sigma2(snr), rng)
    return {n: 10 * np.log10(np.mean(np.abs(f(y) - H) ** 2) / np.mean(np.abs(H) ** 2)) for n, f in CHE.items()}


def plot(rows, floor):
    fig, ax = new_axes("Channel estimation only, 4x4, 8-tap Rayleigh channel, floating point", "SNR (dB)",
                       "Error of the estimated H (dB)")
    for n, st in STYLE.items():
        now = rows[SNR_WORK][n]
        ax.plot(list(rows), [r[n] for r in rows.values()], lw=2.2, zorder=3,
                **{**st, "label": f"{st['label']}  [{now:.1f} dB at SNR = {SNR_WORK} dB]"})
    ax.axhline(floor["smooth"], color=STYLE["smooth"]["color"], ls="--", lw=1.3, zorder=2,
               label=f"With smoothing, no noise  [{floor['smooth']:.1f} dB]")
    ax.axvline(SNR_WORK, color="#8C95A0", ls=":", lw=1.4, zorder=1)
    ax.text(SNR_WORK + 0.15, -29.9, "the system works around this SNR", fontsize=9.5, color=MUTED)
    ax.set_xticks(list(rows)[::2])
    ax.set_ylim(-31, -13)
    save_fig(fig, ax, "che_error", "upper right")


def main():
    floor = che_error(None)
    rows = {snr: che_error(snr) for snr in SNR}
    with open(csv_path("che_error"), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["snr_dB"] + [f"error_dB_{n}" for n in CHE])
        for snr, e in [*rows.items(), ("no noise", floor)]:
            w.writerow([snr] + [f"{e[n]:.3f}" for n in CHE])
            print(f"{snr:>8}  " + "  ".join(f"{n} {e[n]:.2f} dB" for n in CHE))
    plot(rows, floor)


if __name__ == "__main__":
    main()
