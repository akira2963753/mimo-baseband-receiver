"""
Input of the MIMO_DET testbench at 16 dB SNR: received data after the floating-point CHE, QRD and QHY, every step rounded to
its format in the SPEC. The file goes to 03_hw/MIMO_DET/00_TESTBED/src/yr.hex.

One line is one subcarrier, 224 bits = {in_y_re, in_y_im, in_r_diag, in_r_re, in_r_im}, index 0 in the lowest bits of each.
The lines are in the order in which they are sent: symbol of a lane, in_k = 0..121. Two symbols share a channel.

    python gen/gen_det.py
"""
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "02_fxp"))
from fixed import R, SNR, YT  # noqa: E402  (first: finds 01_sw)
from frame import N_LANE  # noqa: E402
from inputs import detector_inputs, lane_order  # noqa: E402

SYMBOLS = 250               # 30500 vectors, the SPEC asks for at least 30000
SEED = 21
UPPER = ([0, 0, 0, 1, 1, 2], [1, 2, 3, 2, 3, 3])        # r01, r02, r03, r12, r13, r23


def bus(v, f):
    """Real values (n, index) -> one integer per line, index i in bits i * f.bits and up."""
    words = np.rint(v / f.lsb).astype(np.int64) & (2 ** f.bits - 1)
    return (words << (f.bits * np.arange(v.shape[1]))).sum(1)


if __name__ == "__main__":
    _, r, y = detector_inputs(SYMBOLS // N_LANE, SNR, np.random.default_rng(SEED))
    r, y = lane_order(r), lane_order(y)
    upper, diag = r[:, UPPER[0], UPPER[1]], r[:, range(4), range(4)].real
    fields = ((bus(y.real, YT), 40), (bus(y.imag, YT), 40), (bus(diag, R), 36), (bus(upper.real, R), 54), (bus(upper.imag, R), 54))
    lines = []
    for values in zip(*(f.tolist() for f, _ in fields)):
        word = 0
        for value, (_, bits) in zip(values, fields):
            word = word << bits | value
        lines.append(f"{word:056x}\n")
    path = ROOT / "03_hw" / "MIMO_DET" / "00_TESTBED" / "src" / "yr.hex"
    path.parent.mkdir(exist_ok=True)
    path.write_bytes("".join(lines).encode())
    print(f"{path.name}: {len(lines)} lines")
