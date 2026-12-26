"""
Channel estimator, the method of the HW5 design: divide by the pilot on the even subcarriers and average both neighbours
on the odd ones. One pilot symbol per transmit antenna gives one column of H.
"""
import numpy as np

from frame import PILOT


def che_float(y_pilot):
    """y_pilot (F, 4 pilot symbols, 255, 4 receive antennas) -> H (F, 255, 4, 4)."""
    return _interpolate(_divide(y_pilot))


def che_smooth_float(y_pilot):
    """The same with the filter [1 2 1] / 4 over neighbouring pilots before the interpolation, the end pilots stay."""
    g = _divide(y_pilot)
    s = g.copy()
    s[:, 1:-1] = (g[:, :-2] + 2 * g[:, 1:-1] + g[:, 2:]) / 4
    return _interpolate(s)


def _divide(y_pilot):
    """Estimates on the 128 pilot subcarriers (F, 128, rx, tx)."""
    g = y_pilot[:, :, ::2] * (np.conj(PILOT) / np.abs(PILOT) ** 2)[:, None]
    return np.moveaxis(g, 1, -1)


def _interpolate(g):
    h = np.empty((len(g), 2 * g.shape[1] - 1, *g.shape[2:]), dtype=complex)
    h[:, ::2] = g
    h[:, 1::2] = (g[:, 1:] + g[:, :-1]) / 2
    return h
