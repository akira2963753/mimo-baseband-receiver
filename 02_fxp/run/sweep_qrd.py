"""
Word lengths of the QR decomposition: the data input Y, the outputs R and Q^H of QRD and the output Q^H y of QHY, and a check
of the allowed error of the RTL. Everything is measured as the increase of the noise that the detector sees,
mean(|Q^H y - R s|^2) with the sent symbols s, over the floating-point decomposition at SNR = 16 dB. It counts directly as
loss of SNR. All steps together may cost LIMIT dB. H always comes from the channel estimator, rounded as in fixed.py.

    qrd_width   only one signal is rounded, over the word length; the range stays the same
                (results/fig/qrd_width.png, the numbers behind it in results/csv/qrd_width.csv)
    printed     all signals in the formats of fixed.py, and the largest errors that the tolerances allow

    python run/sweep_qrd.py          simulate and draw, about 15 seconds
    python run/sweep_qrd.py --plot   only draw again from the .csv file
"""
import argparse
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from fixed import QH, QH_TOL, R, R_TOL, SNR, Y, YT, YT_TOL, clip, quantize  # noqa: E402  (first: finds 01_sw)
from inputs import decompose, mul  # noqa: E402
from psk16 import SYM  # noqa: E402
from widths import Row, around, plot_widths, save_widths  # noqa: E402

SEED = 2026
FRAMES = 1000
LIMIT = 0.05                # dB


def simulate():
    rng = np.random.default_rng([SEED, 70_000])
    k, y, r, qh = decompose(FRAMES, SNR, rng)
    s = SYM[k]
    noise = lambda r, yt: np.mean(np.abs(yt - mul(r, s)) ** 2)
    ref = noise(r, mul(qh, y))
    loss = lambda r, yt: 10 * np.log10(noise(r, yt) / ref)

    save_widths("qrd_width", {
        "Y": {f: loss(r, mul(qh, quantize(y, f))) for f in around(Y)},
        "R": {f: loss(quantize(r, f), mul(qh, y)) for f in around(R)},
        "QH": {f: loss(r, mul(quantize(qh, f), y)) for f in around(QH)},
        "YT": {f: loss(r, quantize(mul(qh, y), f)) for f in around(YT)}})

    y = quantize(y, Y)
    rounded = loss(quantize(r, R), quantize(mul(quantize(qh, QH), y), YT))
    print(f"Y in {Y}, R in {R}, Q^H in {QH}, Q^H y in {YT}, all rounded: +{rounded:.3f} dB")

    # R has zeros below a real diagonal, there is no error. An error e of the product Q^H H reaches Q^H y as e s
    e_r = R_TOL.worst(r.shape, R, rng)
    e_r = np.triu(e_r.real) + 1j * np.triu(e_r.imag, 1)
    e_yt = mul(QH_TOL.worst(r.shape, R, rng), s) + YT_TOL.worst(y.shape, YT, rng)
    worst = loss(clip(r, R) + e_r, clip(mul(qh, y), YT) + e_yt)
    for name, t, f in (("R", R_TOL, R), ("Q^H H", QH_TOL, R), ("Q^H y", YT_TOL, YT)):
        print(f"  RTL error of {name:5}: max {t.max} LSB, mean {t.mean} LSB (LSB = 1/{1 / f.lsb:g})")
    print(f"  worst case: +{worst:.3f} dB, limit {LIMIT} dB, {'ok' if worst <= LIMIT else 'TOO MUCH'}")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--plot", action="store_true")
    if not ap.parse_args().plot:
        simulate()
    panels = ({"Y": ("Input Y (data)", Y), "R": ("Output R", R)}, {"QH": ("Output Qᴴ", QH), "YT": ("Output Qᴴy", YT)})
    plot_widths("qrd_width", *(Row("qrd_width", p, "Increase of the noise (dB)", LIMIT, 0.12) for p in panels))
