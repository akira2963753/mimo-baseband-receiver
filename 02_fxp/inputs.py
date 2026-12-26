"""Test data for the sweeps: random frames through the channel and the modules before the one that is measured."""
import numpy as np

from fixed import H, QH, R, Y, YT, quantize         # comes first, it makes the modules of 01_sw known
from channel import N_SC, N_TX, apply_channel, gen_channel, snr_to_sigma2
from frame import N_USED, pilot_symbols, split_lanes
from models.che import che_smooth_float
from models.qrd import qrd_float
from psk16 import SYM


def mul(a, x):
    """Matrix a (N, 4, 4) times vector x (N, 4)."""
    return (a @ x[..., None])[..., 0]


def decompose(frames, snr, rng):
    """
    One data symbol per frame, N = 255 x frames vectors: sent symbols k (N, 4) as phase indices, received y (N, 4), and the
    golden R and Q^H (N, 4, 4) of the rounded channel estimate.
    """
    ch, sigma2 = gen_channel(frames, "tdl", rng), snr_to_sigma2(snr)
    pilots = apply_channel(np.broadcast_to(pilot_symbols(), (frames, N_TX, N_SC, N_TX)), ch, sigma2, rng)
    h = quantize(che_smooth_float(quantize(pilots, Y)), H).reshape(-1, 4, 4)
    k = rng.integers(0, 16, (frames, 1, N_SC, N_TX))
    y = apply_channel(SYM[k], ch, sigma2, rng)
    # The decomposition of the unit vectors gives the columns of Q^H
    r, qh, _ = qrd_float(h, np.broadcast_to(np.eye(4), h.shape))
    return k.reshape(-1, 4), y.reshape(-1, 4), r, qh.swapaxes(1, 2)


def detector_inputs(frames, snr, rng):
    """Sent symbols k (N, 4) and the rounded inputs of the detector, R (N, 4, 4) and Q^H y (N, 4), N = 255 x frames."""
    k, y, r, qh = decompose(frames, snr, rng)
    return k, quantize(r, R), quantize(mul(quantize(qh, QH), quantize(y, Y)), YT)


def lane_order(a):
    """
    Vectors (N, ...) of frames with one data symbol -> (n, ...) in the order of the lanes: symbol, k = 0..121. A frame gives
    two symbols, one for each lane.
    """
    a = split_lanes(a.reshape(-1, N_SC, *a.shape[1:]), 1)
    return a.reshape(-1, *a.shape[3:])
