"""
Input of the QHY testbench at 16 dB SNR: received data in S3.5 and Q^H of the floating-point CHE and QRD in S0.8. The file
goes to 03_hw/QHY/00_TESTBED/src/yq.hex.

One line is one subcarrier, 360 bits = {in_y_re, in_y_im, Q^H re, Q^H im}. Index 0 of y is in the lowest 9 bits, and row i of
column j of Q^H is in bits 36j + 9i and up. The lines are in the order in which they are sent: symbol of a lane, in_k = 0..121.
Two symbols share a channel. The last symbol is 4 times as strong, so that some results leave the range of the output.

    python gen/gen_qhy.py
"""
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "02_fxp"))
from fixed import QH, SNR, Y, YT, quantize  # noqa: E402  (first: finds 01_sw)
from frame import N_LANE, N_USED  # noqa: E402
from inputs import decompose, lane_order, mul  # noqa: E402

SYMBOLS = 250               # 30500 vectors, the SPEC asks for at least 30000
SEED = 31


def words(v, f):
    """Real values (n, index) -> one integer per line, index i in bits i * f.bits and up."""
    v = np.rint(v / f.lsb).astype(np.int64) & (2 ** f.bits - 1)
    return [sum(int(x) << (f.bits * i) for i, x in enumerate(line)) for line in v]


if __name__ == "__main__":
    _, y, _, qh = decompose(SYMBOLS // N_LANE, SNR, np.random.default_rng(SEED))
    y, qh = lane_order(y), lane_order(qh)
    y[-N_USED:] *= 4
    y, qh = quantize(y, Y), quantize(qh, QH)
    columns = qh.swapaxes(1, 2).reshape(-1, 16)
    fields = ((words(y.real, Y), 36), (words(y.imag, Y), 36), (words(columns.real, QH), 144), (words(columns.imag, QH), 144))
    lines = []
    for values in zip(*(f for f, _ in fields)):
        word = 0
        for value, (_, bits) in zip(values, fields):
            word = word << bits | value
        lines.append(f"{word:090x}\n")
    path = ROOT / "03_hw" / "QHY" / "00_TESTBED" / "src" / "yq.hex"
    path.parent.mkdir(exist_ok=True)
    path.write_bytes("".join(lines).encode())
    out = mul(qh, y)
    over = (abs(out.real) > YT.limit) | (abs(out.imag) > YT.limit)
    print(f"{path.name}: {len(lines)} lines, {over.any(1).sum()} with a result outside of {YT}")
