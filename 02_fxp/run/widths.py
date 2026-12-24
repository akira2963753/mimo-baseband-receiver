"""Common part of the sweeps: tries several word lengths of a signal and draws one panel with a line per signal."""
import csv
from typing import NamedTuple

from matplotlib.gridspec import GridSpec
from matplotlib.lines import Line2D
from matplotlib.patches import Patch

from fixed import Fmt       # comes first, it makes the modules of 01_sw known
from plot_style import INK, csv_path, fig_path, new_axes

LINE, CHOSEN, GOOD, BAD = "#1F77B4", "#6B7380", "#E4F3E7", "#FBE4E2"


def around(f):
    """The format f with 3 bits less to 2 bits more behind the binary point. The range stays the same."""
    return [Fmt(f.bits + n, f.frac + n, f.signed) for n in range(-3, 3)]


def save_widths(name, loss, unit="dB"):
    """loss: {signal: {format: loss}} -> results/csv/name.csv"""
    with open(csv_path(name), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["signal", "bits", "format", f"loss_{unit}"])
        w.writerows([s, f.bits, f, f"{v:.4f}"] for s, d in loss.items() for f, v in d.items())


class Row(NamedTuple):
    """One row of panels with the same vertical axis."""
    csv: str            # results/csv/<csv>.csv
    panels: dict        # {signal: (title, chosen format)}
    ylabel: str
    limit: float        # largest loss that is allowed
    top: float          # upper end of the axis
    unit: str = "dB"


def plot_widths(name, *rows):
    """
    Draws results/fig/name.png. Green background up to the limit, red above it, a dashed line at the chosen format. Values above
    the axis are hollow points at the upper edge, with the value above them. Shorter rows are centered.
    """
    cols = max(len(row.panels) for row in rows)
    grid = GridSpec(len(rows), 2 * cols)
    fig, pinned = None, False
    for (i, row), (n, (signal, (title, chosen))) in ((r, p) for r in enumerate(rows) for p in enumerate(r[1].panels.items())):
        limit, top, unit = row.limit, row.top, row.unit
        with open(csv_path(row.csv), newline="") as f:
            rs = [(r["signal"], int(r["bits"]), r["format"], float(r[f"loss_{unit}"])) for r in csv.DictReader(f)]
        d = [r[1:] for r in rs if r[0] == signal]
        low = min(0, *(r[3] for r in rs if r[0] in row.panels)) - 0.06 * top
        assert str(chosen) in [r[1] for r in d], f"The chosen format of {signal} changed: simulate again"
        c = cols - len(row.panels) + 2 * n
        fig, ax = new_axes(title, "Bits per real value, and format", "" if n else row.ylabel, fig, (grid[i, c:c + 2],))
        ax.axhspan(low, limit, color=GOOD, lw=0, zorder=0)
        ax.axhspan(limit, top, color=BAD, lw=0, zorder=0)
        ax.grid(True, color="white", lw=1.2)
        ax.axvline(chosen.bits, color=CHOSEN, ls=(0, (4, 3)), lw=1.8, zorder=2)
        y = [v if v <= top else top - 0.1 * (top - low) for _, _, v in d]
        ax.plot([r[0] for r in d], y, color=LINE, lw=2.8, marker="o", ms=8, mec=INK, mew=1.3, zorder=3)
        for (b, _, v), p in zip(d, y):
            if p != v:
                pinned = True
                ax.plot(b, p, marker="o", ms=8, mfc="white", mec=LINE, mew=2, zorder=4)
                ax.text(b - 0.4, p + 0.035 * (top - low), f"{v:.2g} {unit}", fontsize=11, color=LINE, zorder=5)
        ax.set_xticks([r[0] for r in d], [f"{r[0]}\n{r[1]}" for r in d])
        ax.set_xlim(d[0][0] - 0.5, d[-1][0] + 0.5)
        ax.set_ylim(low, top)
        ax.spines[:].set_linewidth(1.5)
    limits = list(dict.fromkeys(f"{row.limit:.3g} {row.unit}" for row in rows))
    limits = limits[0] if len(limits) == 1 else f"{limits[0]} (top), {limits[1]} (bottom)"
    keys = [Patch(facecolor=GOOD, edgecolor="#C9CED4", label=f"Within the limit of {limits}"),
            Patch(facecolor=BAD, edgecolor="#C9CED4", label="Above the limit"),
            Line2D([], [], color=CHOSEN, ls=(0, (4, 3)), lw=1.8, label="Chosen format")]
    if pinned:
        keys.append(Line2D([], [], ls="none", marker="o", ms=8, mfc="white", mec=LINE, mew=2, label="Off the scale"))
    fig.set_size_inches(5.5 * cols, 4.6 * len(rows))
    fig.subplots_adjust(wspace=0.38, hspace=0.42, bottom=0.28 / len(rows))
    fig.legend(handles=keys, loc="lower center", bbox_to_anchor=(0.51, 0), ncol=len(keys), fontsize=11.5, edgecolor="#404040",
               fancybox=False, framealpha=1, borderpad=0.7, columnspacing=2.2)
    fig.savefig(fig_path(name), bbox_inches="tight", facecolor="white")
    print("Saved", fig_path(name))
