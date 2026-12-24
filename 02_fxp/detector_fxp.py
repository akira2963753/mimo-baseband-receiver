"""
Bit-true Best-First detector: the search of 01_sw/models/bestfirst.py with the integer arithmetic of the RTL. It is a tool to
choose the word lengths inside MIMO_DET and to compare the RTL step by step. The golden model is still bestfirst.py.

Reduced from bf_fxp.py (v17n) of the MIMO-detector project: the same laps and the same arithmetic, but squares instead of
tables, a margin for the LLRs, one word length for all layers, a limit for the laps, and as outputs the full distance and for
every bit the second distance, of a leaf where the bit has the other value.

Words are cut, not rounded, and a word w stands for the middle w + 1/2. So -x is the word -w-1 (bitwise not), |x| is w or
-w-1, and cutting makes no bias.
    P = r s          products with the constants cos and sin (const bits), cut to sub bits
    z = y - sum(P)   sub fraction bits, modulo +-2^SUB_INT
    e = z - r_ii s   res fraction bits, modulo +-2^RES_INT. From |e| = 2^ABS_INT on the distance is saturated
    T = T + |e|^2    in the format PED of fixed.py, saturated. The largest value also means "no node". The cuts in the 4 layers
                     make the distance 2 LSB too small on average, so 2 LSB are added at the outputs
"""
import math
from dataclasses import dataclass

import numpy as np

from fixed import PED, R, YT, Fmt       # comes first, it makes the modules of 01_sw known
from models.bestfirst import MAX_LAPS, N2, N3, ZZ
from psk16 import GRAY

SUB_INT, RES_INT, ABS_INT = 3, 2, 0         # integer bits. One less costs 0.03 dB, one more makes no difference
MAX = (1 << PED.bits) - 1
HALF = (0, 0, 1, 2)                         # half LSBs of 0..3 products that z collects
PAIR, LAYER3, LAYER2 = 0, 1, 2              # kinds of a lap


@dataclass(frozen=True)
class DetCfg:
    """Fraction bits inside the detector."""
    sub: int = 8        # y, r s and z
    res: int = 7        # residual, before it is squared
    const: int = 7      # cos and sin of 22.5, 45 and 67.5 degrees

    def __post_init__(self):
        assert self.res <= self.sub, "The residual cannot be finer than z"

    def formats(self):
        """Complete formats with the integer bits."""
        return {"sub": Fmt(1 + SUB_INT + self.sub, self.sub), "res": Fmt(1 + RES_INT + self.res, self.res),
                "const": Fmt(self.const, self.const, signed=False)}


def wrap(x, bits):
    """Two's complement with this number of bits."""
    h = 1 << (bits - 1)
    return ((x + h) & ((1 << bits) - 1)) - h


def size(w):
    """|x| of the word w."""
    return w if w >= 0 else -w - 1


def move(w, k):
    """The word with k more fraction bits: k < 0 cuts, k > 0 appends 10..0."""
    return w if k == 0 else w >> -k if k < 0 else (w << k) + (1 << (k - 1))


class Channel:
    """Products of one R with the symbols 0..3, the other 12 follow by turns of 90 degrees."""

    def __init__(self, r, cfg):
        c = [round(math.cos(a * math.pi / 8) * (1 << cfg.const)) for a in range(4)]
        s = [round(math.sin(a * math.pi / 8) * (1 << cfg.const)) for a in range(4)]
        n = cfg.sub + 1
        re, im = ([[int(v) for v in row] for row in np.round(part * (1 << n))] for part in (r.real, r.imag))
        cut = cfg.const + 2
        self.off = {}
        for i in range(4):
            for j in range(i + 1, 4):
                a, b = 2 * re[i][j] + 1, 2 * im[i][j] + 1
                self.off[i, j] = [((a * c[t] - b * s[t]) >> cut, (a * s[t] + b * c[t]) >> cut) for t in range(1, 4)]
                self.off[i, j].insert(0, (re[i][j] >> 1, im[i][j] >> 1))
        # Diagonal: r_ii cos for the residual. The entry of 0 degrees has one more bit, half
        k = cfg.res - cfg.sub
        self.diag = [[move(re[i][i], k) >> 1]
                     + [move(((2 * re[i][i] + 1) * c[t] + (1 << (cut - 1))) >> cut, k) for t in range(1, 4)] for i in range(4)]
        self.half = [move(re[i][i], k) & 1 for i in range(4)]


def turn(p, q):
    """The word pair p = (re, im) times j^q."""
    re, im = p
    return ((re, im), (-im - 1, re), (-re - 1, -im - 1), (im, -re - 1))[q]


class Search:
    """Search of one vector."""

    def __init__(self, ch, y, cfg, margin):
        self.ch, self.y, self.cfg, self.margin = ch, y, cfg, margin

    def subtract(self, i, k):
        """z of layer i + 1; k = symbols of all layers, those above i are used."""
        re, im = (v + HALF[3 - i] for v in self.y[i])
        for j in range(i + 1, 4):
            a, b = turn(self.ch.off[i, j][k[j] % 4], (k[j] // 4 + 2) % 4)       # + 2: minus
            re, im = re + a, im + b
        w = 1 + SUB_INT + self.cfg.sub
        return wrap(re, w), wrap(im, w)

    def distance(self, re, im):
        """|e|^2 in LSB of PED, MAX if e is too large."""
        res = self.cfg.res
        a, b = (size(wrap(v, 1 + RES_INT + res)) for v in (re, im))
        if max(a, b) >= 1 << (ABS_INT + res):
            return MAX
        return (a * (a + 1) + b * (b + 1)) >> (2 * res - PED.frac)

    def branch(self, z, i, k):
        """Distance between z and r_ii times symbol k."""
        d, half = self.ch.diag[i], self.ch.half[i]
        e = []
        for v, a in zip(z, (k % 16, (k - 4) % 16)):         # r_ii cos(22.5 a degrees)
            a = min(a, 16 - a)
            v = move(v, self.cfg.res - self.cfg.sub)
            e.append(v - d[a] - (half if a == 0 else 0) if a < 4 else v + d[8 - a] + (half if a == 8 else 0) if a > 4 else v)
        return self.distance(*e)

    def nearest(self, z, i):
        """Nearest symbol, side of the second nearest one, and the distances of both."""
        a, b = size(z[0]), size(z[1])
        u, v = max(a, b), min(a, b)
        axis = (5 * v + 2) >> 2 < u >> 2 if i == 0 else v < u >> 2              # below 11.25 degrees (1/5 or 1/4)
        slot = 3 if (3 * v) >> 1 >= u else 0 if axis else 1 if v < u >> 1 else 2
        m = 7 - slot if b > a else slot                                         # steps of 11.25 degrees, first quadrant
        re, im = z[0] >= 0, z[1] >= 0
        m = m if re and im else 15 - m if im else 16 + m if not re else 31 - m
        k, side = (m + 1) // 2 % 16, 1 - 2 * (m % 2)
        return k, side, self.branch(z, i, k), self.branch(z, i, (k + side) % 16)

    def run(self):
        """Best leaf (k1..k4), its distance word, the second distance words of its 16 bits and the laps."""
        first4, side4, _, _ = self.nearest(self.y[3], 3)
        list4 = [(first4 + side4 * d) % 16 for d in ZZ]
        add = lambda t, step: min(MAX, t + step)

        def child(p):
            """Layer-4 symbol at list position p with its nearest layer-3 symbol."""
            if p > 15:
                return MAX, None
            t4 = self.branch(self.y[3], 3, list4[p])
            z = self.subtract(2, (0, 0, 0, list4[p]))
            k3, side, e, e2 = self.nearest(z, 2)
            return add(t4, e), (list4[p], t4, z, k3, side, add(t4, e2))

        p, b_done, wait, after = 0, False, MAX, MAX
        leaf, best, label, second_d = MAX, None, 0, [MAX] * 16
        limit = MAX                                 # nodes below it are worth a lap
        lap, laps = PAIR, 0
        while True:
            first = laps == 0
            laps += 1
            down = True
            if lap == PAIR:
                (ta, a), (tb, b) = child(p), (MAX, None) if b_done else child(p + 1)
                after = self.branch(self.y[3], 3, list4[p + 2]) if p < 14 else MAX
                second = tb < ta
                t3, other = (tb, ta) if second else (ta, tb)
                k4, t4, z3, first3, side3, t3_next = b if second else a
                n3 = 0
                down = first or t3 < limit
                wait = other if other < limit else MAX
                p, b_done = (p + 2, False) if wait == MAX else (p, True) if second else (p + 1, False)
            else:
                if lap == LAYER3:
                    n3, t3 = n3 + 1, t3_next
                t3_next = MAX
                if n3 + 1 < N3:
                    t3_next = add(t4, self.branch(z3, 2, (first3 + side3 * ZZ[n3 + 1]) % 16))

            more2 = more3 = False
            if down:
                k3 = (first3 + side3 * ZZ[n3]) % 16
                if lap == LAYER2:
                    n2, t2, t2_next = n2 + 1, t2_next, MAX
                    if n2 + 1 < N2:
                        t2_next = add(t3, self.branch(z2, 1, (first2 + side2 * ZZ[n2 + 1]) % 16))
                else:
                    n2 = 0
                    z2 = self.subtract(1, (0, 0, k3, k4))
                    first2, side2, e, e2 = self.nearest(z2, 1)
                    t2, t2_next = add(t3, e), add(t3, e2)
                k2 = (first2 + side2 * ZZ[n2]) % 16
                k1, _, e, _ = self.nearest(self.subtract(0, (0, k2, k3, k4)), 0)
                t1 = add(t2, e)
                counts = first or t2 < limit
                new = sum(int(GRAY[k]) << 4 * i for i, k in enumerate((k1, k2, k3, k4)))
                if not first:                       # bits that differ from the best leaf: the farther one of the two
                    differ, far = new ^ label, max(t1, leaf)
                    second_d = [min(d, far) if differ >> b & 1 else d for b, d in enumerate(second_d)]
                if first or t1 < leaf:
                    leaf, best, label = t1, (k1, k2, k3, k4), new
                    limit = min(MAX, leaf + self.margin)
                more2, more3 = counts and t2_next < limit, t3_next < limit
            if laps == MAX_LAPS or not (more2 or more3 or wait < limit or after < limit):
                return best, min(MAX, leaf + 2), [min(MAX, d + 2) for d in second_d], laps
            lap = LAYER2 if more2 else LAYER3 if more3 else PAIR


def bestfirst_fxp(r, yt, cfg=DetCfg(), margin=0.0):
    """
    r (N, 4, 4) and yt (N, 4) in the formats R and YT, margin as a distance -> phase indices k (N, 4), distance (N,), second
    distances (N, 4, 4) as in bestfirst.py, the largest value if none was found, and laps (N,).
    """
    k, ped, laps = np.empty((len(yt), 4), dtype=int), np.empty(len(yt)), np.empty(len(yt), dtype=int)
    second, margin = np.empty((len(yt), 16)), int(round(margin / PED.lsb))
    w = 1 + SUB_INT + cfg.sub
    for n in range(len(yt)):
        y = [tuple(wrap(move_exact(int(round(v / YT.lsb)), cfg.sub - YT.frac), w) for v in (x.real, x.imag)) for x in yt[n]]
        k[n], ped[n], second[n], laps[n] = Search(Channel(r[n], cfg), y, cfg, margin).run()
    return k, ped * PED.lsb, second.reshape(-1, 4, 4)[..., ::-1] * PED.lsb, laps        # bits: MSB first


def move_exact(w, k):
    return w >> -k if k < 0 else w << k
