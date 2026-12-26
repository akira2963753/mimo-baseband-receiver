"""
Input of the QRD testbench: channel estimates of the floating-point CHE at 16 dB SNR, rounded to S2.6. The file goes to
03_hw/QRD/00_TESTBED/src/h.hex.

One line is one column of H, 72 bits = {in_h_re, in_h_im}, row 0 in the lowest 9 bits of each. The lines are in the order
in which they are sent: frame, in_k = 0..254, column 0..3.

    python gen/gen_h.py
"""
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "02_fxp"))
from fixed import H, SNR, Y, quantize  # noqa: E402  (first: finds 01_sw)
from channel import N_RX, N_SC, N_TX, apply_channel, gen_channel, snr_to_sigma2  # noqa: E402
from frame import pilot_symbols  # noqa: E402
from models.che import che_smooth_float  # noqa: E402

FRAMES = 120                # 30600 matrices, the SPEC asks for at least 30000
SEED = 23                   # has 28 matrices with a value of R outside S2.6, so the limiter is tested too


def channel_estimates(rng):
    """Rounded H as complex integers in LSB (frames, in_k, column, row)."""
    x = np.broadcast_to(pilot_symbols(), (FRAMES, N_TX, N_SC, N_TX))
    y = quantize(apply_channel(x, gen_channel(FRAMES, "tdl", rng), snr_to_sigma2(SNR), rng), Y)
    return np.rint(quantize(che_smooth_float(y), H) / H.lsb).reshape(FRAMES, N_SC, N_RX, N_TX).swapaxes(2, 3)


def bus(v):
    """Integers (..., row) -> one unsigned integer per column, row i in bits 9i+8 to 9i."""
    return ((v.astype(np.int64) & (2 ** H.bits - 1)) << (H.bits * np.arange(N_RX))).sum(-1).ravel()


if __name__ == "__main__":
    h = channel_estimates(np.random.default_rng(SEED))
    path = ROOT / "03_hw" / "QRD" / "00_TESTBED" / "src" / "h.hex"
    path.parent.mkdir(exist_ok=True)
    path.write_bytes("".join(f"{a:09x}{b:09x}\n" for a, b in zip(bus(h.real), bus(h.imag))).encode())
    print(f"{path.name}: {h.size // N_RX} lines")
