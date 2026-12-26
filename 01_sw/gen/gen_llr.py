"""
Input of the LLR testbench: answers and distances of the golden search at 16 dB SNR, rounded as in the SPEC. The file goes to
03_hw/LLR/00_TESTBED/src/det.hex.

One line is one subcarrier, 140 bits = {in_inv_n0, in_x, in_ped, in_other}. Layer i of in_x is in bits 4i and up, bit b of layer
i of in_other is in bits 7(4i + b) and up. The lines are in the order in which they are sent: symbol of a lane, in_k = 0..121.

The last RANDOM symbols are random numbers instead, with in_inv_n0 from 0 to 31, to reach all differences and all 1 / sigma2.

    python gen/gen_llr.py
"""
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "02_fxp"))
from fixed import INV_N0, PED, SNR, quantize  # noqa: E402  (first: finds 01_sw)
from channel import snr_to_sigma2  # noqa: E402
from frame import N_LANE, N_USED  # noqa: E402
from fxp_models.rounded import search  # noqa: E402
from inputs import detector_inputs, lane_order  # noqa: E402
from models.bestfirst import MARGIN  # noqa: E402

SYMBOLS = 250               # 30500 vectors, the SPEC asks for at least 30000
RANDOM = 32
SEED = 41


def detector(symbols, rng):
    """Outputs of the detector in LSB: x (n, 4), distance (n,), second distances (n, 16), 1 / sigma2 (n,)."""
    sigma2 = snr_to_sigma2(SNR)
    _, r, y = detector_inputs(symbols // N_LANE, SNR, rng)
    x, ped, other = search(lane_order(r), lane_order(y)[:, None], MARGIN * sigma2)
    to_int = lambda v, f: np.rint(np.asarray(v) / f.lsb).astype(np.int64)
    return x[:, 0], to_int(ped[:, 0], PED), to_int(other[:, 0], PED).reshape(-1, 16), np.full(len(x), to_int(quantize(1 / sigma2, INV_N0), INV_N0))


def random(symbols, rng):
    """The same, random: the difference is spread evenly from 0 to 127."""
    n = symbols * N_USED
    ped = rng.integers(0, 128, n) * (rng.random(n) < 0.5)
    other = ped[:, None] + (rng.random((n, 16)) * (128 - ped[:, None])).astype(np.int64)
    return rng.integers(0, 16, (n, 4)), ped, other, np.repeat(np.arange(symbols) % 32, N_USED)


if __name__ == "__main__":
    rng = np.random.default_rng(SEED)
    lines = []
    for x, ped, other, inv in (detector(SYMBOLS - RANDOM, rng), random(RANDOM, rng)):
        assert (other >= ped[:, None]).all()
        for n in range(len(x)):
            word = int(inv[n]) << 16 | sum(int(v) << (4 * i) for i, v in enumerate(x[n]))
            word = word << 7 | int(ped[n])
            word = word << 112 | sum(int(v) << (7 * i) for i, v in enumerate(other[n]))
            lines.append(f"{word:035x}\n")
    path = ROOT / "03_hw" / "LLR" / "00_TESTBED" / "src" / "det.hex"
    path.parent.mkdir(exist_ok=True)
    path.write_bytes("".join(lines).encode())
    print(f"{path.name}: {len(lines)} lines")
