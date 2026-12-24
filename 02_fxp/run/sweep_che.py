"""
Word lengths of the channel estimator: its input Y and its output H, and a check of the allowed error of the RTL.
Everything is measured as the increase of the MSE of H, mean(|estimated H - true H|^2), over the floating-point estimator:
10 log10(MSE / MSE of the floating-point estimator) at SNR = 16 dB. All steps together may cost LIMIT dB.

    che_width   only Y or only H is rounded, over the word length; the range stays the same
                (results/fig/che_width.png, the numbers behind it in results/csv/che_width.csv)
    printed     Y and H in the formats of fixed.py, and the largest error that H_TOL allows on top of the golden H

    python run/sweep_che.py          simulate and draw, about 10 seconds
    python run/sweep_che.py --plot   only draw again from the .csv file
"""
import argparse
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from fixed import H, H_TOL, SNR, Y, clip, quantize  # noqa: E402  (first: finds 01_sw)
from channel import N_SC, N_TX, apply_channel, gen_channel, snr_to_sigma2  # noqa: E402
from frame import pilot_symbols  # noqa: E402
from models.che import che_smooth_float  # noqa: E402
from widths import Row, around, plot_widths, save_widths  # noqa: E402

SEED = 2026
FRAMES = 1000
LIMIT = 0.2                 # dB


def simulate():
    rng = np.random.default_rng([SEED, 60_000])
    h = gen_channel(FRAMES, "tdl8", rng)
    y = apply_channel(np.broadcast_to(pilot_symbols(), (FRAMES, N_TX, N_SC, N_TX)), h, snr_to_sigma2(SNR), rng)
    mse = lambda est: np.mean(np.abs(est - h) ** 2)
    ref = che_smooth_float(y)
    loss = lambda est: 10 * np.log10(mse(est) / mse(ref))

    save_widths("che_width", {"Y": {f: loss(che_smooth_float(quantize(y, f))) for f in around(Y)},
                              "H": {f: loss(quantize(ref, f)) for f in around(H)}})

    golden = clip(che_smooth_float(quantize(y, Y)), H)
    worst = loss(golden + H_TOL.worst(golden.shape, H, rng))
    print(f"Y in {Y}, H in {H}, both rounded: +{loss(quantize(golden, H)):.3f} dB")
    print(f"RTL error of max {H_TOL.max} LSB, mean {H_TOL.mean} LSB, worst case: +{worst:.3f} dB, "
          f"limit {LIMIT} dB, {'ok' if worst <= LIMIT else 'TOO MUCH'}")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--plot", action="store_true")
    if not ap.parse_args().plot:
        simulate()
    panels = {"Y": ("Input Y", Y), "H": ("Output H", H)}
    plot_widths("che_width", Row("che_width", panels, "Increase of the MSE of H (dB)", LIMIT, 0.6))
