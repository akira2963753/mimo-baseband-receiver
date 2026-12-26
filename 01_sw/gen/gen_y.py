"""
Input of the CHE testbench: received pilot symbols at 16 dB SNR, rounded to S3.5. The file goes to
03_hw/CHE/00_TESTBED/src/y.hex.

One line is one subcarrier, 72 bits = {in_y_re, in_y_im}, antenna 0 in the lowest 9 bits of each. The lines are
in the order in which they are sent: frame, in_tx = 0..3, in_k = 0..255, so in_k = line[7:0] and in_tx = line[9:8].

    python gen/gen_y.py
"""
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "02_fxp"))
from fixed import SNR, Y, quantize  # noqa: E402  (first: finds 01_sw)
from channel import N_FFT, N_RX, N_SC, N_TX, apply_channel, gen_channel, snr_to_sigma2  # noqa: E402
from frame import pilot_symbols  # noqa: E402

FRAMES = 40                 # 40800 subcarriers of H, the SPEC asks for at least 30000
SEED = 1


def received_pilots(rng):
    """Rounded y as integers in LSB, real and imaginary part (2, frames, in_tx, in_k, antenna)."""
    x = np.broadcast_to(pilot_symbols(), (FRAMES, N_TX, N_SC, N_TX))
    y = quantize(apply_channel(x, gen_channel(FRAMES, "tdl", rng), snr_to_sigma2(SNR), rng), Y)
    # The model has no subcarrier 255. The hardware receives one and must ignore it, so any value will do
    half = 2 ** (Y.bits - 1)
    out = rng.integers(-half, half, (2, FRAMES, N_TX, N_FFT, N_RX))
    out[..., :N_SC, :] = np.rint(np.stack([y.real, y.imag]) / Y.lsb)
    return out


def bus(v):
    """Integers (..., antenna) -> one unsigned integer per subcarrier, antenna i in bits 9i+8 to 9i."""
    return ((v & (2 ** Y.bits - 1)) << (Y.bits * np.arange(N_RX))).sum(-1)


if __name__ == "__main__":
    re, im = bus(received_pilots(np.random.default_rng(SEED))).reshape(2, -1)
    path = ROOT / "03_hw" / "CHE" / "00_TESTBED" / "src" / "y.hex"
    path.parent.mkdir(exist_ok=True)
    path.write_bytes("".join(f"{a:09x}{b:09x}\n" for a, b in zip(re, im)).encode())
    print(f"{path.name}: {len(re)} lines")
