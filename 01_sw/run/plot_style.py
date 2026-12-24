"""Common style of the figures, and where the results go: results/fig/<name>.png, the numbers in results/csv/<name>.csv."""
import math
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

INK, MUTED, GRID = "#1E232D", "#555C65", "#DFE2E6"
RESULTS = Path(__file__).resolve().parents[1] / "results"         # 02_fxp sets its own folder


def snr_at(target, snr, rate):
    """SNR where an error rate crosses the target (straight line in log rate between two points), None if it does not."""
    for s0, s1, b0, b1 in zip(snr, snr[1:], rate, rate[1:]):
        if b0 >= target >= b1 > 0:
            return s0 + (s1 - s0) * math.log(b0 / target) / math.log(b0 / b1)
    return None


def csv_path(name):
    """results/csv/<name>.csv, the numbers behind a figure."""
    return _result("csv", f"{name}.csv")


def fig_path(name):
    """results/fig/<name>.png"""
    return _result("fig", f"{name}.png")


def _result(folder, file):
    d = RESULTS / folder
    d.mkdir(parents=True, exist_ok=True)
    return d / file


def new_axes(title, xlabel, ylabel, fig=None, pos=(1, 1, 1)):
    """Figure and axes in the common style, or one more panel at pos of the figure fig."""
    plt.rcParams.update({"font.family": "sans-serif", "font.sans-serif": ["Arial", "Helvetica", "DejaVu Sans"],
                         "axes.edgecolor": "#404040", "text.color": INK})
    fig = fig or plt.figure(figsize=(9.6, 5.6), dpi=200, facecolor="white")
    ax = fig.add_subplot(*pos)
    ax.set_xlabel(xlabel, fontsize=12, color=INK)
    ax.set_ylabel(ylabel, fontsize=12, color=INK)
    ax.set_title(title, fontsize=12, color=INK, pad=10)
    ax.grid(True, color=GRID, lw=0.8)
    ax.set_axisbelow(True)
    ax.tick_params(colors="#262626", labelsize=10.5)
    return fig, ax


def fer_axes(title, xlabel, low):
    """The same with a logarithmic axis for the FER, from low to 1."""
    fig, ax = new_axes(title, xlabel, "Codeword error rate (FER)")
    ax.set_yscale("log")
    ax.set_ylim(low, 1.4)
    ax.minorticks_off()
    return fig, ax


def save_fig(fig, ax, name, loc):
    """Adds the legend and writes results/fig/<name>.png."""
    ax.legend(loc=loc, fontsize=10.5, facecolor="#F3F5F7", edgecolor="#B3B9C0", handlelength=3)
    fig.savefig(fig_path(name), bbox_inches="tight", facecolor="white")
    plt.close(fig)
    print("Saved", fig_path(name))
