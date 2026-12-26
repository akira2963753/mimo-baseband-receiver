"""
Transmitter: bits -> x. Simulation environment only, not part of the hardware.

Uncoded: random bits on all subcarriers. Coded: random information bits -> LDPC encoder -> interleaver, 6 codewords per
OFDM symbol. The pilots are in frame.py.
"""
from frame import N_CW, map_codewords
from ldpc_code import N_INFO, encode
from psk16 import N_BIT, N_TX, SYM, bits_to_idx


def gen_bits(F, S, n_sc, rng):
    """Random bits (F, S, n_sc, 4 streams, 4 bits)."""
    return rng.integers(0, 2, size=(F, S, n_sc, N_TX, N_BIT), dtype="uint8")


def gen_coded_bits(F, S, rng):
    """Random information bits (F, S, 6, 324) and the coded bits on the subcarriers (F, S, 255, 4 streams, 4 bits)."""
    info = rng.integers(0, 2, size=(F, S, N_CW, N_INFO), dtype="uint8")
    return info, map_codewords(encode(info))


def psk16_map(bits):
    """(..., 4) bits -> (...) Gray-mapped 16-PSK symbols of unit energy."""
    return SYM[bits_to_idx(bits)]
