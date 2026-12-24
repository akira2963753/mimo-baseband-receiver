"""
Whole system: tx -> channel -> receiver models -> bit errors.

run_batch counts the errors without coding, run_coded_batch goes through the LDPC code.
"""
from dataclasses import dataclass, field, replace

import numpy as np

from channel import N_SC, apply_channel, gen_channel, snr_to_sigma2
from frame import demap_llr, pilot_symbols
from ldpc_code import N_CODE, N_INFO
from ml_ref import ml_float
from models.bestfirst import MARGIN, bestfirst_float
from models.che import che_smooth_float
from models.ldpc import ldpc_float
from models.llr import llr_float
from models.qrd import qrd_float, restore_order, sorted_qrd_float
from psk16 import idx_to_bits
from tx import gen_bits, gen_coded_bits, psk16_map

# Versions of every receiver module; the bit-true ones are added here as "fxp".
MODELS = {
    "che": {"smooth_float": che_smooth_float},                          # or "perfect": the true channel
    "qrd": {"float": qrd_float, "sorted_float": sorted_qrd_float},
    "det": {
        "bestfirst_float": lambda R, y_tilde, margin: bestfirst_float(R, y_tilde, margin=margin)[:3],
        "bestfirst_l1_float": lambda R, y_tilde, _: bestfirst_float(R, y_tilde, norm="l1")[:3],       # hard bits only
    },
    "llr": {"float": llr_float},
    "ldpc": {"float": ldpc_float},
}

DEFAULT = {"che": "smooth_float", "qrd": "float", "det": "bestfirst_float", "llr": "float", "ldpc": "float"}


@dataclass(frozen=True)
class SystemCfg:
    channel: str = "tdl8"           # "flat" or "tdl8"
    n_sc: int = N_SC                # subcarriers; flat with n_sc = S = 1 gives a new channel for every vector
    S: int = 1                      # OFDM data symbols per frame
    ml: bool = False                # also run the ML reference on the same data
    llr: bool = False               # also compute the LLRs
    mode: dict = field(default_factory=dict)        # versions that differ from DEFAULT, e.g. {"che": "perfect"}

    def __post_init__(self):
        assert self.mode.keys() <= DEFAULT.keys(), f"Unknown module in {self.mode}"
        object.__setattr__(self, "mode", {**DEFAULT, **self.mode})
        assert self.n_sc == N_SC or self.mode["che"] == "perfect", "The channel estimator needs all subcarriers"
        assert not (self.llr and self.mode["det"] == "bestfirst_l1_float"), "The LLRs need L2 distances"


@dataclass(frozen=True)
class LdpcCfg:
    n_iter: int = 8
    beta: float = 0.875             # 1 = plain min-sum
    layered: bool = True


def receive(cfg: SystemCfg, H, y, sigma2):
    """
    H (N, 4, 4), y (N, S, 4) -> symbols {"det": (N, S, 4), "ml": the same if cfg.ml} and LLRs (N, S, 4 streams, 4 bits),
    None without cfg.llr. Everything is back in the original stream order.
    """
    R, y_tilde, perm = MODELS["qrd"][cfg.mode["qrd"]](H, y)
    margin = MARGIN * sigma2 if cfg.llr else 0.0            # the laps of the margin only serve the LLRs
    leaf_k, leaf_ped, other_ped = MODELS["det"][cfg.mode["det"]](R, y_tilde, margin)
    k_hat = {"det": leaf_k}
    if cfg.ml:
        k_hat["ml"], _ = ml_float(R, y_tilde, leaf_k, leaf_ped)
    k_hat = {name: restore_order(k, perm) for name, k in k_hat.items()}

    llr = None
    if cfg.llr:
        llr = MODELS["llr"][cfg.mode["llr"]](leaf_k, leaf_ped, other_ped, sigma2)
        llr = restore_order(llr.swapaxes(-1, -2), perm).swapaxes(-1, -2)
    return k_hat, llr


def _link(cfg, bits, snr_db, r_ch, r_noise, r_pilot):
    """Sends bits (F, S, n_sc, 4, 4) and returns the output of receive in the same order of frames and subcarriers."""
    F = len(bits)
    H = gen_channel(F, cfg.channel, r_ch, cfg.n_sc)
    sigma2 = snr_to_sigma2(snr_db)
    y = apply_channel(psk16_map(bits), H, sigma2, r_noise)
    if cfg.mode["che"] != "perfect":            # from here on the receiver only knows its estimate of H
        x_pilot = pilot_symbols()
        y_pilot = apply_channel(np.broadcast_to(x_pilot, (F, *x_pilot.shape)), H, sigma2, r_pilot)
        H = MODELS["che"][cfg.mode["che"]](y_pilot)

    # One subcarrier at a time: (F, S, n_sc, ...) -> (N, S, ...) with N = F * n_sc, and back
    k_hat, llr = receive(cfg, H.reshape(-1, 4, 4), y.swapaxes(1, 2).reshape(-1, cfg.S, 4), sigma2)
    back = lambda a: a.reshape(F, cfg.n_sc, *a.shape[1:]).swapaxes(1, 2)
    return {name: back(k) for name, k in k_hat.items()}, None if llr is None else back(llr)


def _streams(seed):
    """
    Separate random streams for bits, channel, noise and pilot noise. They depend only on the seed, so every receiver
    setting sees exactly the same data.
    """
    return (np.random.default_rng(s) for s in np.random.SeedSequence(seed).spawn(4))


def run_batch(cfg: SystemCfg, snr_db: float, F: int, seed):
    """
    Uncoded bit errors of F frames, one count per frame: {"det": detector, "ml": if cfg.ml, "llr": signs of the LLRs if
    cfg.llr}.
    """
    r_bit, *r = _streams(seed)
    bits = gen_bits(F, cfg.S, cfg.n_sc, r_bit)
    k_hat, llr = _link(cfg, bits, snr_db, *r)
    rx_bits = {name: idx_to_bits(k) for name, k in k_hat.items()}
    if llr is not None:
        rx_bits["llr"] = llr < 0
    return {name: (b != bits).reshape(F, -1).sum(axis=1) for name, b in rx_bits.items()}


def coded_llrs(cfg: SystemCfg, snr_db: float, F: int, seed):
    """F frames through the LDPC encoder and the receiver up to the deinterleaver: LLRs (M, 648), information bits (M, 324)."""
    r_bit, *r = _streams(seed)
    info, bits = gen_coded_bits(F, cfg.S, r_bit)
    _, llr = _link(replace(cfg, llr=True), bits, snr_db, *r)
    return demap_llr(llr).reshape(-1, N_CODE), info.reshape(-1, N_INFO)


def run_coded_batch(cfg: SystemCfg, snr_db: float, F: int, seed, decoders=None):
    """
    F frames through the LDPC code, for several decoders {name: LdpcCfg} on the same received data (default: one with
    the standard settings). Returns {name: (wrong codewords, wrong information bits, iterations)}, summed per frame.
    """
    llr, info = coded_llrs(cfg, snr_db, F, seed)
    out = {}
    for name, d in (decoders or {"ldpc": LdpcCfg()}).items():
        rx, it, _ = MODELS["ldpc"][cfg.mode["ldpc"]](llr, d.n_iter, d.beta, d.layered)
        e = (rx[:, :N_INFO] != info).sum(axis=1)
        out[name] = tuple(v.reshape(F, -1).sum(axis=1) for v in (e > 0, e, it))
    return out
