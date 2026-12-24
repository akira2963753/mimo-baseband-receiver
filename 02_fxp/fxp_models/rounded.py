"""
Golden models with the interfaces of the hardware: the inputs and outputs of every module are rounded to the formats of
fixed.py, inside it is the floating-point model of 01_sw. The functions take and return the same as those models, so system.py
can use them as version "rounded". Only the LDPC decoder has the integer arithmetic of the hardware also inside.
"""
import numpy as np

from fixed import H, INV_N0, LLR, PED, QH, R, Y, YT, quantize       # comes first, it makes the modules of 01_sw known
from fxp_models.ldpc_fxp import ldpc_fxp
from models import bestfirst
from models.che import che_smooth_float
from models.llr import llr_float
from models.qrd import qrd_float
from system import MODELS

L2 = bestfirst.DIST["l2"]


def che(y_pilot):
    return quantize(che_smooth_float(quantize(y_pilot, Y)), H)


def qrd(h, y):
    """QRD and QHY."""
    r, qh, perm = qrd_float(h, np.broadcast_to(np.eye(4), h.shape))         # unit vectors give the columns of Q^H
    return quantize(r, R), quantize(quantize(y, Y) @ quantize(qh, QH), YT), perm


def search(r, yt, margin=0.0, f=PED):
    """
    Best-First, r (N, 4, 4), yt (N, S, 4) -> k (N, S, 4), distance (N, S), second distances (N, S, 4, 4). Every layer adds a
    distance rounded to the format f. Everything beyond the range of f becomes its largest value, also second distances that
    were not found. If no answer is within the range, the one of the first lap stays.
    """
    bestfirst.DIST["l2"] = lambda e: np.floor(L2(e) / f.lsb + 0.5) * f.lsb
    k, d, other, _ = bestfirst.bestfirst_float(r, yt, margin=quantize(margin, f))
    bestfirst.DIST["l2"] = L2
    top = f.limit - f.lsb
    n, s = np.nonzero(d > top)
    if len(n):
        k[n, s] = bestfirst.bestfirst_float(r[n], yt[n, s][:, None], max_laps=1)[0][:, 0]
    return k, np.minimum(d, top), np.minimum(other, top)


def llr(k, ped, other, sigma2, f=LLR, inv=INV_N0):
    """The size is rounded and limited to the largest value of f, then it gets its sign."""
    v = llr_float(k, ped, other, 1 / quantize(1 / sigma2, inv), llr_max=np.inf)
    return np.copysign(quantize(np.abs(v), f), v)


def ldpc(v, n_iter, *_):
    """The other settings of the decoder are fixed."""
    return ldpc_fxp(v, n_iter=n_iter)


for module, model in (("che", che), ("qrd", qrd), ("det", search), ("llr", llr), ("ldpc", ldpc)):
    MODELS[module]["rounded"] = model
