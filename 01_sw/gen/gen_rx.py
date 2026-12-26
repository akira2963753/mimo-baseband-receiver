"""
Input and answer of the MIMO_RX testbench: complete frames at 16.5 dB SNR. The files go to 03_hw/MIMO_RX/00_TESTBED/src/.

y.hex: one line is one subcarrier, 72 bits = {in_y_re, in_y_im}, antenna 0 in the lowest 9 bits of each. The lines are in the
order in which they are sent: frame, symbol 0..19 (4 pilots, 16 data), in_k = 0..255.
info.hex: one line is one codeword, information bit n in bit n of the 324. The order is frame, data symbol, codeword 0..5,
where codewords 0 to 2 come from lane 0.

    python gen/gen_rx.py
"""
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "02_fxp"))
from fixed import Y, quantize  # noqa: E402  (first: finds 01_sw)
from channel import N_FFT, N_RX, N_SC, N_TX, apply_channel, gen_channel, snr_to_sigma2  # noqa: E402
from frame import pilot_symbols  # noqa: E402
from tx import gen_coded_bits, psk16_map  # noqa: E402

SNR = 16.5                  # dB, the target of the SPEC
FRAMES = 10                 # 960 codewords
DATA = 16                   # data symbols of a frame
SEED = 71


def make(frames, snr, seed):
    """Text of y.hex and of info.hex, the received y (frames, 20, 255, 4) and H (frames, 255, 4, 4)."""
    rng = np.random.default_rng(seed)
    info, bits = gen_coded_bits(frames, DATA, rng)
    pilots = np.broadcast_to(pilot_symbols(), (frames, N_TX, N_SC, N_TX))
    h = gen_channel(frames, "tdl", rng)
    y = apply_channel(np.concatenate([pilots, psk16_map(bits)], axis=1), h, snr_to_sigma2(snr), rng)

    # The model has no subcarrier 255. The hardware receives one and must ignore it, so any value will do
    half = 2 ** (Y.bits - 1)
    v = rng.integers(-half, half, (2, *y.shape[:2], N_FFT, N_RX))
    rounded = quantize(y, Y)
    v[..., :N_SC, :] = np.rint(np.stack([rounded.real, rounded.imag]) / Y.lsb)
    re, im = ((v & (2 ** Y.bits - 1)) << (Y.bits * np.arange(N_RX))).sum(-1).reshape(2, -1)

    packed = np.packbits(info.reshape(-1, info.shape[-1]), axis=1, bitorder="little")
    return ("".join(f"{a:09x}{b:09x}\n" for a, b in zip(re, im)),
            "".join(f"{int.from_bytes(line.tobytes(), 'little'):081x}\n" for line in packed), y, h)


if __name__ == "__main__":
    path = ROOT / "03_hw" / "MIMO_RX" / "00_TESTBED" / "src"
    path.mkdir(exist_ok=True)
    for name, text in zip(("y.hex", "info.hex"), make(FRAMES, SNR, SEED)):
        (path / name).write_bytes(text.encode())
        print(f"{name}: {text.count(chr(10))} lines")
