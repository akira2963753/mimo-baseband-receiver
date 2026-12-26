"""Checks of the floating-point system. Run: python tests/test_system.py (or pytest) in 01_sw."""
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import channel  # noqa: E402
import frame  # noqa: E402
import tx  # noqa: E402
from ldpc_code import BASE, N_INFO, Z, encode  # noqa: E402
from system import LdpcCfg, SystemCfg, run_batch, run_coded_batch  # noqa: E402
from ml_ref import maxlog_float, ml_float  # noqa: E402
from models.che import che_float, che_smooth_float  # noqa: E402
from models.bestfirst import MAX_LAPS, bestfirst_float  # noqa: E402
from models.ldpc import ldpc_float  # noqa: E402
from models.llr import LLR_MAX, llr_float  # noqa: E402
from models.qrd import qrd_float, restore_order, sorted_qrd_float  # noqa: E402
from psk16 import BITS, SYM, bits_to_idx  # noqa: E402

RNG = np.random.default_rng


def test_gray_mapping():
    assert (bits_to_idx(BITS) == np.arange(16)).all()
    assert (np.sum(BITS != np.roll(BITS, 1, axis=0), axis=1) == 1).all()    # neighbours differ in one bit
    assert np.allclose(np.abs(SYM), 1)


def test_channel_power():
    for mode in ("flat", "tdl"):
        H = channel.gen_channel(20_000, mode, RNG(1), n_sc=8)
        p = np.mean(np.abs(H) ** 2, axis=(0, 1))
        assert np.allclose(p, 1, atol=0.05), (mode, p)
    H = channel.gen_channel(4, "flat", RNG(1))
    assert H.shape == (4, 255, 4, 4) and (H == H[:, :1]).all()


def test_tdl_correlation():
    """E[H(k) H*(k+d)] must be the Fourier transform of the tap powers."""
    H = channel.gen_channel(20_000, "tdl", RNG(2))
    for d in (1, 8, 32):
        got = np.mean(H[:, 0] * np.conj(H[:, d]))
        want = np.sum(channel.tap_power() * np.exp(2j * np.pi * np.arange(channel.N_TAP) * d / channel.N_FFT))
        assert abs(got - want) < 0.02, (d, got, want)


def test_noise_power():
    x = np.zeros((2000, 1, 16, 4), dtype=complex)
    H = channel.gen_channel(2000, "flat", RNG(3), n_sc=16)
    s2 = channel.snr_to_sigma2(20)
    assert np.isclose(s2, 0.04)
    n = channel.apply_channel(x, H, s2, RNG(4))
    assert np.isclose(np.var(n.real), s2 / 2, rtol=0.03) and np.isclose(np.var(n.imag), s2 / 2, rtol=0.03)


def test_qrd():
    H = channel.gen_channel(500, "flat", RNG(5), n_sc=1)[:, 0]
    y = channel._cn((500, 3, 4), RNG(6))
    R, yt, _ = qrd_float(H, y)
    assert np.allclose(np.tril(R, -1), 0, atol=1e-12)
    d = np.diagonal(R, axis1=1, axis2=2)
    assert (d.imag == 0).all() and (d.real >= 0).all()
    assert np.allclose(np.conj(R.transpose(0, 2, 1)) @ R, np.conj(H.transpose(0, 2, 1)) @ H)    # R^H R = H^H H
    Hy = np.einsum("nrt,nsr->nst", np.conj(H), y)
    assert np.allclose(np.einsum("nrt,nsr->nst", np.conj(R), yt), Hy)                           # R^H Q^H y = H^H y


def test_bestfirst_leaf():
    """The leaf PED is the full distance of its symbols, never below ML and nearly always equal to it."""
    H = channel.gen_channel(2000, "flat", RNG(16), n_sc=1)
    y = channel.apply_channel(tx.psk16_map(tx.gen_bits(2000, 2, 1, RNG(17))), H, channel.snr_to_sigma2(22), RNG(18))
    R, yt, _ = qrd_float(H[:, 0], y[:, :, 0])
    k, ped, _, laps = bestfirst_float(R, yt)
    r = yt - np.einsum("nij,nsj->nsi", R, SYM[k])
    assert k.shape == (2000, 2, 4) and np.allclose(ped, np.sum(np.abs(r) ** 2, axis=-1))
    assert laps.min() == 1 and laps.max() <= MAX_LAPS
    k1, ped1, _, laps1 = bestfirst_float(R, yt, max_laps=1)            # a shorter search has a leaf, never a better one
    assert (laps1 == 1).all() and np.isfinite(ped1).all() and (ped1 >= ped).all()
    assert (k1[laps == 1] == k[laps == 1]).all()
    k_ml, ped_ml = ml_float(R, yt, k, ped)
    assert (ped_ml <= ped).all() and (k_ml == k).all(axis=-1).mean() > 0.995


def test_bestfirst_l1():
    """With the L1 norm the leaf PED is the L1 distance of its symbols, nearly always the smallest one."""
    H = channel.gen_channel(2000, "flat", RNG(16), n_sc=1)
    y = channel.apply_channel(tx.psk16_map(tx.gen_bits(2000, 1, 1, RNG(17))), H, channel.snr_to_sigma2(22), RNG(18))
    R, yt, _ = qrd_float(H[:, 0], y[:, :, 0])
    l1 = lambda k: (lambda e: np.sum(np.abs(e.real) + np.abs(e.imag), axis=-1))(yt[:, 0] - np.einsum("nij,nj->ni", R, SYM[k]))
    k, ped = bestfirst_float(R, yt, norm="l1")[:2]
    assert np.allclose(ped[:, 0], l1(k[:, 0]))
    k2 = bestfirst_float(R, yt)[0][:, 0]
    assert (ped[:, 0] <= l1(k2) + 1e-9).mean() > 0.995 and 0.9 < (k2 == k[:, 0]).all(axis=-1).mean() < 1


def _full_search(n, snr, seed):
    """n small cases: sigma2, R, yt, and for each one all 16^4 distances with the bits of the leaves."""
    s2, r = channel.snr_to_sigma2(snr), RNG(seed)
    H = channel.gen_channel(n, "flat", r, n_sc=1)
    y = channel.apply_channel(tx.psk16_map(tx.gen_bits(n, 1, 1, r)), H, s2, r)
    R, yt, _ = qrd_float(H[:, 0], y[:, :, 0])
    cand = np.stack(np.unravel_index(np.arange(16 ** 4), (16,) * 4), axis=1)
    return s2, R, yt, [np.sum(np.abs(yt[a, 0] - SYM[cand] @ R[a].T) ** 2, axis=1) for a in range(n)], BITS[cand]


def test_other_distance():
    """The second distance of a bit belongs to a real leaf with the other bit value. The margin only adds such leaves."""
    n = 40
    s2, R, yt, dist, bits = _full_search(n, 14, 19)
    k0, ped0, other0, laps0 = (v[:, 0] for v in bestfirst_float(R, yt, max_laps=10_000))        # no limit in practice
    k, ped, other, laps = (v[:, 0] for v in bestfirst_float(R, yt, max_laps=10_000, margin=2 * s2))
    assert laps.max() < 10_000 and (k == k0).all() and (ped == ped0).all() and laps.mean() > laps0.mean()
    assert np.isfinite(other).mean() > np.isfinite(other0).mean() + 0.05 and (other >= ped[:, None, None]).all()
    for a in range(n):
        for i, b in np.argwhere(np.isfinite(other[a])):
            d = dist[a][bits[:, i, b] != BITS[k[a, i], b]]
            assert np.abs(d - other[a, i, b]).min() < 1e-9


def test_llr_against_full_search():
    """
    maxlog_float equals a plain search over all leaves. If the best leaf is the ML one, the LLR of the receiver has the sign
    of the exact max-log LLR and is never smaller in magnitude, up to the limit.
    """
    n = 40
    s2, R, yt, dist, bits = _full_search(n, 14, 22)
    k, ped, other, _ = bestfirst_float(R, yt, margin=2 * s2)
    llr = llr_float(k, ped, other, s2)[:, 0]
    assert np.abs(llr).max() == LLR_MAX and np.isclose(np.abs(llr[np.isinf(other[:, 0])]), LLR_MAX).all()
    fast = maxlog_float(R, yt, s2)[:, 0]
    ml = np.array([np.isclose(d.min(), p) for d, p in zip(dist, ped[:, 0])])
    assert ml.mean() > 0.9
    for a in range(n):
        d = dist[a][:, None, None]
        exact = (np.where(bits == 1, d, np.inf).min(axis=0) - np.where(bits == 1, np.inf, d).min(axis=0)) / s2
        assert np.allclose(fast[a], exact, atol=1e-3)
        if ml[a]:
            assert (np.sign(llr[a]) == np.sign(exact)).all()
            assert (np.abs(llr[a]) >= np.minimum(np.abs(exact), LLR_MAX) - 1e-9).all()


def _pilots(H, sigma2, rng):
    x = frame.pilot_symbols()
    return channel.apply_channel(np.broadcast_to(x, (len(H), *x.shape)), H, sigma2, rng)


def test_channel_estimator():
    """Exact without noise on a flat channel, small interpolation error on 16 taps, and the expected noise in H."""
    x = frame.pilot_symbols()
    assert np.isclose(np.sum(np.abs(x) ** 2) / 4, 4 * 255, rtol=0.01)       # a pilot symbol has the energy of a data symbol
    H = channel.gen_channel(50, "flat", RNG(30))
    for che in (che_float, che_smooth_float):
        assert np.allclose(che(_pilots(H, 0, RNG(31))), H)
    H = channel.gen_channel(500, "tdl", RNG(32))
    h = che_float(_pilots(H, 0, RNG(33)))
    assert np.allclose(h[:, ::2], H[:, ::2]) and np.mean(np.abs(h - H) ** 2) < 1e-3
    H = np.zeros((2000, 255, 4, 4))
    y = _pilots(H, 0.1, RNG(34))
    for che, even, odd in ((che_float, 1, 1 / 2), (che_smooth_float, 6 / 16, 5 / 16)):
        e = np.mean(np.abs(che(y)) ** 2, axis=(0, 2, 3)) / (0.1 / 8)        # noise in H, 1 = one pilot of energy 8
        assert np.allclose(e[4:-4:2], even, rtol=0.05) and np.allclose(e[3:-3:2], odd, rtol=0.05)


def test_time_domain():
    """OFDM with IFFT, cyclic prefix and convolution over a continuous frame gives y = H x on every subcarrier."""
    F, r = 5, RNG(35)
    N, cp, n_tap = channel.N_FFT, channel.N_CP, channel.N_TAP
    X = np.zeros((F, 5, N, 4), dtype=complex)                           # 4 pilot symbols and 1 data symbol
    X[:, :4, :255] = frame.pilot_symbols()
    X[:, 4, :255] = tx.psk16_map(tx.gen_bits(F, 1, 255, r))[:, 0]
    x = np.fft.ifft(X, axis=2)
    x = np.concatenate([x[:, :, -cp:], x], axis=2).reshape(F, -1, 4)
    h = r.standard_normal((F, n_tap, 4, 4)) + 1j * r.standard_normal((F, n_tap, 4, 4))
    y = np.zeros_like(x)
    for d in range(n_tap):
        y[:, d:] += x[:, :x.shape[1] - d] @ h[:, d].swapaxes(1, 2)
    Y = np.fft.fft(y.reshape(F, 5, N + cp, 4)[:, :, cp:], axis=2)[:, :, :255]
    H = np.fft.fft(h, N, axis=1)[:, :255]                               # as in gen_channel
    assert np.allclose(Y, channel.apply_channel(X[:, :, :255], H, 0, r))


def test_encoder():
    """H c = 0 with H written out from the definition, the information bits come first, and all codewords differ."""
    H = np.zeros((12 * Z, 24 * Z), dtype=int)
    for i, c in np.argwhere(BASE >= 0):
        H[i * Z:(i + 1) * Z, c * Z:(c + 1) * Z] = np.roll(np.eye(Z, dtype=int), BASE[i, c], axis=1)
    u = RNG(25).integers(0, 2, size=(50, N_INFO))
    c = encode(u)
    assert c.shape == (50, 648) and (c[:, :N_INFO] == u).all()
    assert (c @ H.T % 2 == 0).all()
    assert np.isclose(c[:, N_INFO:].mean(), 0.5, atol=0.03)


def test_frame():
    """Interleaver and deinterleaver undo each other, and neighbouring code bits are far apart."""
    c = RNG(26).integers(0, 2, size=(3, 2, 6, 648))
    b = frame.map_codewords(c)
    assert b.shape == (3, 2, 255, 4, 4) and b.sum() == c.sum()
    assert (frame.demap_llr(b.astype(float)) == c).all()
    assert (np.sort(frame.POS) == np.arange(1944)).all() and not b[:, :, 244:].any()
    sc = frame.POS.reshape(3, 648) // 16                                # in a lane
    assert (np.abs(np.diff(sc, axis=1)) > 40).all()                     # subcarriers between neighbouring code bits
    assert all(len(np.unique(s)) == 122 for s in sc)                    # every codeword uses all subcarriers of its lane
    c[:, :, :3] = 0
    assert not frame.map_codewords(c)[:, :, ::2].any()                  # codewords 3 to 5 only use the odd ones


def test_ldpc():
    """Random codewords over a BPSK channel at 3 dB Eb/N0 are all corrected, a wrong word is reported as wrong."""
    c = encode(RNG(27).integers(0, 2, size=(200, N_INFO)))
    s2 = 1 / (2 * 0.5 * 10 ** 0.3)
    llr = 2 / s2 * (1.0 - 2.0 * c + s2 ** 0.5 * RNG(28).standard_normal(c.shape))
    assert ((llr < 0) != c).sum() > 2000
    for layered in (True, False):
        bits, it, ok = ldpc_float(llr, 20, layered=layered)
        assert (bits == c).all() and ok.all() and 1 < it.mean() < 20
    bits, it, ok = ldpc_float(RNG(29).standard_normal((5, 648)))
    assert not ok.any() and (it == 8).all()


def test_coded_system():
    """No errors at high SNR with both schedules, and a seed repeats exactly."""
    dec = {"layered": LdpcCfg(), "flooding": LdpcCfg(layered=False)}
    for v in run_coded_batch(SystemCfg(S=2), 35, 5, 1, dec).values():
        assert v[0].shape == (5,) and v[0].sum() == 0 and v[1].sum() == 0
    a, b = (run_coded_batch(SystemCfg(), 10, 20, 3, dec) for _ in range(2))
    assert all((x == y).all() for n in dec for x, y in zip(a[n], b[n]))
    assert 0 < a["layered"][0].sum() <= a["flooding"][0].sum()


def test_noiseless_and_seed():
    """Without noise there are no errors (also checks the data order for S > 1), and a seed repeats exactly."""
    for mode in ("flat", "tdl"):
        for qrd in ("float", "sorted_float"):
            e = run_batch(SystemCfg(channel=mode, S=3, llr=True, mode={"che": "perfect", "qrd": qrd}), 200, 5, 1)
            assert e["det"].sum() == 0 and e["llr"].sum() == 0
    cfg = SystemCfg(S=2)
    assert (run_batch(cfg, 15, 5, 3)["det"] == run_batch(cfg, 15, 5, 3)["det"]).all()


def test_ml_is_exhaustive():
    """ML against the full search over all 65536 vectors, from a start that is often wrong."""
    n = 60
    H = channel.gen_channel(n, "flat", RNG(10), n_sc=1)
    x = tx.psk16_map(tx.gen_bits(n, 2, 1, RNG(11)))
    y = channel.apply_channel(x, H, channel.snr_to_sigma2(8), RNG(12))
    R, yt, _ = qrd_float(H[:, 0], y[:, :, 0])
    start, ped = bestfirst_float(R, yt, max_laps=1)[:2]
    k_ml, ped_ml = ml_float(R, yt, start, ped)
    cand = np.stack(np.unravel_index(np.arange(16 ** 4), (16,) * 4), axis=1)
    for a in range(n):
        for s in range(2):
            d = np.sum(np.abs(yt[a, s] - SYM[cand] @ R[a].T) ** 2, axis=1)
            assert (cand[d.argmin()] == k_ml[a, s]).all() and np.isclose(d.min(), ped_ml[a, s])
    assert (k_ml != start).any()


def test_sorted_qrd():
    """Valid QRD of the permuted channel, smallest remaining norm first, and the same ML result as without sorting."""
    n = 300
    H = channel.gen_channel(n, "flat", RNG(13), n_sc=1)
    y = channel.apply_channel(tx.psk16_map(tx.gen_bits(n, 2, 1, RNG(14))), H, channel.snr_to_sigma2(12), RNG(15))
    H, y = H[:, 0], y[:, :, 0]
    R, yt, perm = sorted_qrd_float(H, y)
    assert (np.sort(perm, axis=1) == np.arange(4)).all() and (perm != np.arange(4)).any()
    Hp = np.stack([H[a][:, perm[a]] for a in range(n)])
    assert np.allclose(np.conj(R.transpose(0, 2, 1)) @ R, np.conj(Hp.transpose(0, 2, 1)) @ Hp)
    for i in range(3):
        left = np.sum(np.abs(R[:, i:, i:]) ** 2, axis=1)        # norms of the columns left at step i
        assert (left[:, :1] <= left * (1 + 1e-12)).all()
    k_ml = []
    for r, t, p in ((R, yt, perm), qrd_float(H, y)):
        k, ped = bestfirst_float(r, t)[:2]
        k_ml.append(restore_order(ml_float(r, t, k, ped)[0], p))
    assert (k_ml[0] == k_ml[1]).all()


def test_flat_equals_tdl():
    """Averaged over many channels, one subcarrier of the 16-tap channel behaves like flat Rayleigh."""
    e = {c.channel: run_batch(c, 18, F, 5)["det"] / (16 * c.n_sc)
         for c, F in ((SystemCfg(channel="flat", n_sc=1, mode={"che": "perfect"}), 60_000),
                      (SystemCfg(mode={"che": "perfect"}), 1000))}
    se = sum(v.var() / len(v) for v in e.values()) ** 0.5
    assert abs(e["flat"].mean() - e["tdl"].mean()) < 4 * se


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_"):
            fn()
            print("PASS", name)
