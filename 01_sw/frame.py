"""
Frame, shared by the transmitter and the receiver: 4 pilot symbols, then the data symbols.

Pilot symbol t is sent by transmit antenna t alone, on the even subcarriers with the pilot values of the HW5 channel
estimator. It has the energy of a data symbol: 4 per subcarrier on average, so 8 on the even ones.

Data symbol: the receiver has two lanes, lane 0 for the even and lane 1 for the odd subcarriers. Every lane carries 3
codewords (1944 bits), interleaved together, on its first 122 subcarriers; the last 8 of these 122 x 16 bits are zeros, and
the subcarriers 244 to 254 are not used. Codeword bit i goes to position STEP * i mod 1944 of its lane, so neighbouring bits
land on subcarriers far apart and the address needs only an adder.
"""
import numpy as np

from channel import N_SC, N_TX
from ldpc_code import N_CODE

N_LANE = 2
N_USED = 122                    # subcarriers of a lane that carry data
N_CW = 3 * N_LANE               # codewords per OFDM symbol, the first 3 in lane 0
N_CODED = N_CW // N_LANE * N_CODE
STEP = 1201                     # no common factor with 1944, close to 1944 x golden ratio
POS = STEP * np.arange(N_CODED) % N_CODED

PILOT = np.where(np.arange(0, N_SC, 2) % 4 == 0, 1 - 3j, 3 - 1j) * np.sqrt(8 / 10)       # subcarriers 0, 2, ..., 254


def pilot_symbols():
    """Transmitted pilots (4 symbols, 255 subcarriers, 4 antennas)."""
    x = np.zeros((N_TX, N_SC, N_TX), dtype=complex)
    for t in range(N_TX):
        x[t, ::2, t] = PILOT
    return x


def map_codewords(c):
    """Codewords (F, S, 6, 648) -> bits (F, S, n_sc, 4 streams, 4 bits)."""
    F, S = c.shape[:2]
    lanes = np.zeros((F, S, N_LANE, N_USED * 16), dtype=np.uint8)
    lanes[..., POS] = c.reshape(F, S, N_LANE, -1)
    out = np.zeros((F, S, N_SC, 4, 4), dtype=np.uint8)
    out[:, :, :N_LANE * N_USED] = lanes.reshape(F, S, N_LANE, N_USED, 4, 4).swapaxes(2, 3).reshape(F, S, -1, 4, 4)
    return out


def split_lanes(a, axis=0):
    """Splits the axis of the subcarriers k into (lane, k // 2) and drops the subcarriers without data."""
    a = np.moveaxis(a, axis, 0)[:N_LANE * N_USED]
    a = a.reshape(N_USED, N_LANE, *a.shape[1:]).swapaxes(0, 1)
    return np.moveaxis(a, (0, 1), (axis, axis + 1))


def demap_llr(llr):
    """LLRs (F, S, n_sc, 4 streams, 4 bits) -> (F, S, 6, 648) in codeword order (deinterleaver)."""
    F, S = llr.shape[:2]
    return split_lanes(llr, 2).reshape(F, S, N_LANE, -1)[..., POS].reshape(F, S, N_CW, N_CODE)
