"""
Fixed-point formats at the interfaces of the modules. Inside the modules nothing is fixed here: the floating-point models
of 01_sw are the golden models, and the RTL has to stay within an allowed error of them.
"""
import sys
from dataclasses import dataclass
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parent / "01_sw"), str(HERE.parent / "01_sw" / "run")]
import plot_style  # noqa: E402

plot_style.RESULTS = HERE / "results"

SNR = 16                    # dB, of all sweeps


@dataclass(frozen=True)
class Fmt:
    """
    Number with bits in total, frac of them behind the binary point. S3.4 = sign, 3 integer and 4 fraction bits, U1.6 = no
    sign, 1 integer and 6 fraction bits.
    """
    bits: int
    frac: int
    signed: bool = True

    @property
    def lsb(self):
        return 2.0 ** -self.frac

    @property
    def limit(self):
        """The range is [-limit, limit - lsb], or [0, limit - lsb] without a sign."""
        return 2.0 ** (self.bits - self.signed - self.frac)

    def __str__(self):
        if self.frac < 0:
            return f"step {self.lsb:g}"
        return f"{'S' if self.signed else 'U'}{self.bits - self.signed - self.frac}.{self.frac}"


def clip(x, f):
    """Real or complex values limited to the range of the format."""
    if np.iscomplexobj(x):
        return clip(x.real, f) + 1j * clip(x.imag, f)
    return np.clip(x, -f.limit if f.signed else 0, f.limit - f.lsb)


def quantize(x, f):
    """The same, rounded to the nearest value of the format."""
    if np.iscomplexobj(x):
        return quantize(x.real, f) + 1j * quantize(x.imag, f)
    return clip(np.floor(x / f.lsb + 0.5) * f.lsb, f)


@dataclass(frozen=True)
class Tol:
    """Allowed distance between the RTL output and the golden model, in LSB of the output."""
    max: float      # of every single real value
    mean: float     # of the absolute error over a whole test

    def worst(self, shape, f, rng):
        """Complex errors with the most power that is allowed: some values are off by max, all others are exact."""
        e = np.where(rng.random((2, *shape)) < self.mean / self.max, rng.choice([-1, 1], size=(2, *shape)) * self.max, 0)
        return (e[0] + 1j * e[1]) * f.lsb


Y = Fmt(9, 5)               # S3.5, FFT output: received pilots and data
H = Fmt(9, 6)               # S2.6, channel estimator output
H_TOL = Tol(1, 0.5)

R = Fmt(9, 6)               # S2.6, QRD output
R_TOL = Tol(1, 0.5)
QH = Fmt(9, 8)              # S0.8, QRD output: Q^H
QH_TOL = Tol(1, 0.25)       # in LSB of R, of the product Q^H H against R. Q^H itself is not compared: when H is almost
                            # singular, a tiny error inside the RTL turns a row of Q^H a lot, without any harm
YT = Fmt(10, 6)             # S3.6, QHY output: Q^H y
YT_TOL = Tol(1, 0.5)

PED = Fmt(7, 6, signed=False)   # U1.6, detector outputs: distance of the best answer and the 16 second distances, also the
                                # margin 2 sigma2. The largest value stands for a second distance that was not found
PED_TOL = Tol(4, 1)             # against the distance of the RTL's own answer, calculated in floating point
X_TOL = Tol(2, 1 / 16)          # detector output x, in LSB of PED: distance of the answer of the RTL, calculated in floating
                                # point, minus the distance of the golden answer, both limited to the range of PED. A nearer
                                # answer counts as 0
DET_OVER = 0.005                # this share of the vectors may exceed the two maxima: laps and candidates are limited, so a
                                # different rounding sometimes leads the search to another answer
OTHER_MAX, OTHER_OVER = 4, 0.06 # second distances: this share may be more than 4 LSB away from the golden ones, because a
                                # different rounding also changes which answers the search visits
INFO_TOL = 0.05                 # dB, all detector outputs together: loss of information of the LLRs made from them

INV_N0 = Fmt(5, 0, signed=False)    # U5.0, LLR input: 1 / sigma2. The margin 2 sigma2 of the detector has the format PED
LLR = Fmt(5, 1)                 # S3.1, LLR output, from -7.5 to 7.5
LLR_TOL = Tol(1, 0.5)
FER_TOL = 0.05                  # dB, LDPC decoder: loss of SNR from its FER, on the same LLRs as the golden decoder
