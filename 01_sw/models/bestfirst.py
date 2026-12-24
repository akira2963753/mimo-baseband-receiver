"""
Best-First detector (4x4 16-PSK), the pair search of the MIMO-detector project (bf_float in bf_fxp.py, v15j to
v17n) without its limit tables: a node stays open while its PED is below the best leaf + margin.

One step of the search is a lap. It goes from a node straight down to a leaf, below that node always along the nearest
symbols:
  layer 4  the next two symbols of y4, each with its nearest layer-3 symbol. The one with the smaller PED goes down, the
           other one waits for the next pair
  layer 3  the next symbol of layer 3 on the last path, up to N3 symbols
  layer 2  the next symbol of layer 2 on the last path, up to N2 symbols
Layer 2 goes first, then layer 3, then layer 4. The search ends when no node is open, or after max_laps. The symbols of a
node are taken from the nearest one on.

The LLRs need two distances per bit: the one of the best leaf, and the smallest one of a leaf where this bit has the other
value. The second one comes from the leaves of the other laps. The margin makes the search visit more leaves that are nearly
as close. It does not change the best leaf, unless the search stops at max_laps. Without LLRs it can be 0.

norm is the distance that a layer adds for its residual e: "l2" = Re(e)^2 + Im(e)^2, or "l1" = |Re(e)| + |Im(e)|, which
needs no multiplier but does not always lead to the ML decision.
"""
import numpy as np

from psk16 import BITS, SYM, nearest

N3, N2 = 8, 2
MAX_LAPS = 128
MARGIN = 2          # x sigma2, for the LLRs. 0 costs 1 dB in the FER of the whole receiver, 3 gains 0.1 dB for 4 more laps
CHUNK = 16384       # vectors searched side by side

ZZ = np.array([0] + [s * d for d in range(1, 8) for s in (1, -1)] + [8])       # zig-zag around the nearest symbol


def bestfirst_float(R, y_tilde, max_laps=MAX_LAPS, norm="l2", margin=0.0):
    """
    R (N, 4, 4), y_tilde (N, S, 4) -> best leaf: phase indices of x1..x4 (N, S, 4) and its PED (N, S) in the chosen norm,
    other_ped (N, S, 4, 4): layer, then bit (MSB first), the smallest PED of a visited leaf where this bit has the other
    value, inf if there was none, and the laps (N, S) of each search. The margin is a distance.
    """
    assert norm in DIST, f"Unknown norm: {norm}"
    N, S = y_tilde.shape[:2]
    R = np.repeat(R, S, axis=0)
    y = y_tilde.reshape(-1, 4)
    out = [_search(R[a:a + CHUNK], y[a:a + CHUNK], max_laps, norm, margin) for a in range(0, N * S, CHUNK)]
    k, ped, other, laps = (np.concatenate(v) for v in zip(*out))
    return k.reshape(N, S, 4), ped.reshape(N, S), other.reshape(N, S, 4, 4), laps.reshape(N, S)


DIST = {"l2": lambda e: e.real ** 2 + e.imag ** 2, "l1": lambda e: np.abs(e.real) + np.abs(e.imag)}


def _symbols(z, r, norm):
    """(n, 16) symbols from the nearest one to the farthest one. For L2 this is a zig-zag around the phase of z."""
    if norm == "l2":
        k, d = nearest(z)
        return (k[:, None] + d[:, None] * ZZ) % 16
    return np.argsort(DIST[norm](z[:, None] - r[:, None] * SYM), axis=1, kind="stable")


def _search(R, y, max_laps, norm, margin):
    dist = DIST[norm]
    n = len(y)
    r = np.diagonal(R, axis1=1, axis2=2).real
    leaf, k_hat = np.full(n, np.inf), np.zeros((n, 4), dtype=np.uint8)
    other_ped = np.full((n, 4, 4), np.inf)
    laps = np.zeros(n, dtype=np.int64)
    layer = np.full(n, 3)                       # where the next lap starts: column 3, 2 or 1 for layers 4, 3 and 2
    # Lists of layers 2..4 on the last path (columns 1..3): z, its symbols from the nearest one on, parent PED, position,
    # and the symbol and PED at this position
    z, lst = np.zeros((n, 4), dtype=complex), np.zeros((n, 4, 16), dtype=np.int64)
    pos, sym = np.zeros((n, 4), dtype=np.int64), np.zeros((n, 4), dtype=np.int64)
    base, T = np.zeros((n, 4)), np.zeros((n, 4))
    # Pairs of layer 4: list position of the next pair, its second node went down before, PED of the node that waits and
    # layer-4 PED of the node after the pair
    p, b_done = np.zeros(n, dtype=np.int64), np.zeros(n, dtype=bool)
    wait, after = np.full(n, np.inf), np.full(n, np.inf)

    def at(a, i, q, limit):
        """Symbol and PED at list position q of layer i + 1, inf behind the last one."""
        s = lst[a, i, np.minimum(q, 15)]
        return s, np.where(q < limit, base[a, i] + dist(z[a, i] - r[a, i] * SYM[s]), np.inf)

    def child3(a, q):
        """Layer-4 symbol at list position q with its nearest layer-3 symbol: k4, T4, z3, list of layer 3, T3."""
        k4, T4 = at(a, 3, q, 16)
        z3 = y[a, 2] - R[a, 2, 3] * SYM[k4]
        l3 = _symbols(z3, r[a, 2], norm)
        return k4, T4, z3, l3, T4 + dist(z3 - r[a, 2] * SYM[l3[:, 0]])

    z[:, 3] = y[:, 3]
    lst[:, 3] = _symbols(y[:, 3], r[:, 3], norm)
    act = np.arange(n)
    while len(act):
        first = laps[act] == 0
        laps[act] += 1
        down = np.ones(len(act), dtype=bool)

        m = layer[act] == 3
        a = act[m]                              # layer 4: the next pair
        A, B = child3(a, p[a]), child3(a, p[a] + 1)
        Ta, Tb = A[4], np.where(b_done[a], np.inf, B[4])
        b_first = Tb < Ta
        sym[a, 3], base[a, 2], z[a, 2] = (np.where(b_first, v, u) for u, v in zip(A[:3], B[:3]))
        lst[a, 2] = np.where(b_first[:, None], B[3], A[3])
        pos[a, 2], sym[a, 2], T[a, 2] = 0, lst[a, 2, 0], np.minimum(Ta, Tb)
        after[a] = at(a, 3, p[a] + 2, 16)[1]
        other = np.maximum(Ta, Tb)
        keep = other < leaf[a] + margin
        wait[a] = np.where(keep, other, np.inf)
        p[a] += np.where(~keep, 2, np.where(b_first, 0, 1))
        b_done[a] = keep & b_first              # a waits, b is done
        down[m] = first[m] | (T[a, 2] < leaf[a] + margin)

        a = act[layer[act] == 2]                # layer 3: its next symbol
        pos[a, 2] += 1
        sym[a, 2], T[a, 2] = at(a, 2, pos[a, 2], N3)

        a = act[layer[act] == 1]                # layer 2: its next symbol, the others start a new list
        pos[a, 1] += 1
        a = act[down & (layer[act] != 1)]
        z[a, 1] = y[a, 1] - R[a, 1, 2] * SYM[sym[a, 2]] - R[a, 1, 3] * SYM[sym[a, 3]]
        lst[a, 1] = _symbols(z[a, 1], r[a, 1], norm)
        base[a, 1], pos[a, 1] = T[a, 2], 0

        a = act[down]                           # down to the leaf
        sym[a, 1], T[a, 1] = at(a, 1, pos[a, 1], N2)
        z1 = y[a, 0] - np.sum(R[a, 0, 1:] * SYM[sym[a, 1:]], axis=1)
        sym[a, 0] = nearest(z1)[0] if norm == "l2" else _symbols(z1, r[a, 0], norm)[:, 0]
        T1 = T[a, 1] + dist(z1 - r[a, 0] * SYM[sym[a, 0]])
        # Bits that differ between this leaf and the best one: the farther of the two leaves has their other value
        differ, far = BITS[sym[a]] != BITS[k_hat[a]], np.maximum(T1, leaf[a])[:, None, None]
        other_ped[a] = np.where(differ, np.minimum(other_ped[a], far), other_ped[a])
        w = T1 < leaf[a]
        leaf[a[w]], k_hat[a[w]] = T1[w], sym[a[w]]

        more2, more3 = np.zeros((2, len(act)), dtype=bool)
        more2[down] = at(a, 1, pos[a, 1] + 1, N2)[1] < leaf[a] + margin
        more3[down] = at(a, 2, pos[a, 2] + 1, N3)[1] < leaf[a] + margin
        more4 = np.minimum(wait[act], after[act]) < leaf[act] + margin
        layer[act] = np.where(more2, 1, np.where(more3, 2, 3))
        act = act[(more2 | more3 | more4) & (laps[act] < max_laps)]
    return k_hat, leaf, other_ped, laps
