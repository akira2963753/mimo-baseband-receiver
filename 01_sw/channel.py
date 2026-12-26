"""
Channel: x -> y = H x + n. Simulation environment only, not part of the hardware.

Everything is in the frequency domain: the longest delay (N_TAP - 1) is below the cyclic prefix, so every subcarrier
sees one flat 4x4 matrix and the FFT / CP can be left out.
"""
import numpy as np

N_RX = 4
N_TX = 4
N_FFT = 256         # 80 MHz: one tap is 12.5 ns
N_CP = 64
N_SC = 255          # subcarriers k = 0..254, as in the channel estimator
N_TAP = 16          # short enough for the linear interpolation of the channel estimator
TAP_DECAY = 6.0     # power of tap l ~ exp(-l / TAP_DECAY), 75 ns


def snr_to_sigma2(snr_db):
    """Noise variance per receive antenna; SNR = transmit vector energy (4) / sigma2."""
    return N_TX / 10 ** (snr_db / 10)


def tap_power():
    """Power of the taps, sum = 1."""
    p = np.exp(-np.arange(N_TAP) / TAP_DECAY)
    return p / p.sum()


def _cn(shape, rng):
    """Circular complex Gaussian, unit variance."""
    return (rng.standard_normal(shape) + 1j * rng.standard_normal(shape)) / np.sqrt(2)


def gen_channel(F, mode, rng, n_sc=N_SC):
    """
    Channel of F frames, constant within a frame, independent between frames and antenna pairs.
      "flat" : one Rayleigh matrix for all subcarriers
      "tdl"  : N_TAP Rayleigh taps with exponentially decaying power
    Returns H (F, n_sc, 4, 4) with E|H|^2 = 1 per entry.
    """
    if mode == "flat":
        h = _cn((F, 1, N_RX, N_TX), rng)
        return np.broadcast_to(h, (F, n_sc, N_RX, N_TX))
    if mode == "tdl":
        h = _cn((F, N_TAP, N_RX, N_TX), rng) * np.sqrt(tap_power())[None, :, None, None]
        return np.fft.fft(h, N_FFT, axis=1)[:, :n_sc]
    raise ValueError(f"Unknown channel mode {mode!r}")


def apply_channel(x, H, sigma2, rng):
    """x (F, S, n_sc, 4), H (F, n_sc, 4, 4) -> y (F, S, n_sc, 4)."""
    y = (H[:, None] @ x[..., None])[..., 0]
    return y + np.sqrt(sigma2) * _cn(y.shape, rng)
