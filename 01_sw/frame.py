"""
Frame, shared by the transmitter and the receiver: 4 pilot symbols, then the data symbols.

Pilot symbol t is sent by transmit antenna t alone, on the even subcarriers with the pilot values of the HW5 channel
estimator. It has the energy of a data symbol: 4 per subcarrier on average, so 8 on the even ones.

Data symbol: 3 codewords (1944 bits) are interleaved together; the last 88 of the 127 x 16 bits are zeros. Codeword bit i
goes to position STEP * i mod 1944, so neighbouring bits land on subcarriers far apart and the address needs only an adder.
"""
import numpy as np

from channel import N_SC, N_TX
from ldpc_code import N_CODE

N_CW = 3                        # codewords per OFDM symbol
N_CODED = N_CW * N_CODE
STEP = 1201                     # no common factor with 1944, close to 1944 x golden ratio
POS = STEP * np.arange(N_CODED) % N_CODED

PILOT = np.where(np.arange(0, N_SC, 2) % 4 == 0, 1 - 3j, 3 - 1j) * np.sqrt(8 / 10)       # subcarriers 0, 2, ..., 126


def pilot_symbols():
    """Transmitted pilots (4 symbols, 127 subcarriers, 4 antennas)."""
    x = np.zeros((N_TX, N_SC, N_TX), dtype=complex)
    for t in range(N_TX):
        x[t, ::2, t] = PILOT
    return x


def map_codewords(c):
    """Codewords (F, S, 3, 648) -> bits (F, S, n_sc, 4 streams, 4 bits)."""
    F, S = c.shape[:2]
    out = np.zeros((F, S, N_SC * 16), dtype=np.uint8)
    out[..., POS] = c.reshape(F, S, -1)
    return out.reshape(F, S, N_SC, 4, 4)


def demap_llr(llr):
    """LLRs (F, S, n_sc, 4 streams, 4 bits) -> (F, S, 3, 648) in codeword order (deinterleaver)."""
    F, S = llr.shape[:2]
    return llr.reshape(F, S, -1)[..., POS].reshape(F, S, N_CW, N_CODE)
