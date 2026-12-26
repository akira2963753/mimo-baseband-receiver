"""
Input of the DEINTER testbench. The file goes to 03_hw/DEINTER/00_TESTBED/src/llr.hex.

One line is one subcarrier, 96 bits = {gap, in_llr}. LLR n of the subcarrier is in bits 5n and up. gap is the number of 1.6 GHz
cycles since the subcarrier before. The lines are in the order in which they are sent: frame of a lane, data symbol, in_k = 0..121.

The gaps are those of the real system at 16 dB SNR: the laps come from the golden search, and arrival() turns them into the
output times of MIMO_DET. The LLRs are random, because most real ones are +-7.5 and would hide a wrong order.

    python gen/gen_deinter.py
"""
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "02_fxp"))
from fixed import SNR, YT, quantize  # noqa: E402  (first: finds 01_sw)
from channel import snr_to_sigma2  # noqa: E402
from frame import N_LANE, N_USED  # noqa: E402
from inputs import detector_inputs, lane_order, mul  # noqa: E402
from models.bestfirst import MARGIN, bestfirst_float  # noqa: E402
from psk16 import SYM  # noqa: E402

FRAMES = 6                  # of a lane
PILOTS, DATA = 4, 16        # symbols of a frame
SYMBOL = 6400               # 1.6 GHz cycles of an OFDM symbol
R_READ = 16                 # cycles to read R from its memory: the shortest time between two inputs of MIMO_DET
SEED = 51


def laps(rng):
    """Laps of the search (frame, symbol, k). The channel stays the same during a frame."""
    sigma2 = snr_to_sigma2(SNR)
    _, r, _ = detector_inputs(FRAMES // N_LANE, SNR, rng)
    r = lane_order(r)
    x = SYM[rng.integers(0, 16, (len(r), DATA, 4))]
    noise = rng.normal(size=(*x.shape, 2)) @ [1, 1j] * np.sqrt(sigma2 / 2)
    y = quantize(mul(r[:, None], x) + noise, YT)
    return bestfirst_float(r, y, margin=MARGIN * sigma2)[3].reshape(FRAMES, N_USED, DATA).swapaxes(1, 2)


def arrival(laps):
    """
    Output cycle of every vector of one frame. MIMO_DET has four slots, slot n mod 4 takes vector n in a cycle that is n
    modulo 4. A vector needs four cycles per lap, and the outputs keep the order of the inputs.
    """
    laps, start = laps.reshape(-1), -1
    sent = (np.arange(DATA)[:, None] * SYMBOL + np.ceil(np.arange(N_USED) * SYMBOL / N_USED)).astype(int).reshape(-1)
    accept, out = np.zeros(len(laps), int), np.zeros(len(laps), int)
    for n, count in enumerate(laps):
        accept[n] = max(sent[n], start + 1, accept[n - 1] + R_READ if n else 0)
        start = max(accept[n] + 1, out[n - 4] + 1 if n >= 4 else 0)
        start += (n - start) % 4
        end = start + 4 * count + 3
        out[n] = max(end, out[n - 1] + 1 if n else 0)
        out[n] += (end - out[n]) % 4
    return out


if __name__ == "__main__":
    rng = np.random.default_rng(SEED)
    count = laps(rng)
    times = np.concatenate([(f * (PILOTS + DATA) + PILOTS) * SYMBOL + arrival(count[f]) for f in range(FRAMES)])
    gaps = np.diff(times, prepend=times[0] - 1)
    assert gaps.min() >= 1 and gaps.max() < 2 ** 16
    llr = rng.integers(-15, 16, (len(gaps), 16)) & 31
    path = ROOT / "03_hw" / "DEINTER" / "00_TESTBED" / "src" / "llr.hex"
    path.parent.mkdir(exist_ok=True)
    path.write_bytes("".join(f"{int(g) << 80 | sum(int(v) << (5 * n) for n, v in enumerate(line)):024x}\n" for g, line in zip(gaps, llr)).encode())
    print(f"{path.name}: {len(gaps)} lines, laps mean {count.mean():.1f}, {np.mean(gaps == 1):.1%} right after the line before")
