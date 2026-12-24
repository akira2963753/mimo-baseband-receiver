"""
QR decomposition: H = Q R, y_tilde = Q^H y.

Both versions return (R, y_tilde, perm). Column j of R belongs to stream perm[j]; restore_order undoes this after the
detector. The diagonal of R is real and not negative, as the detector requires.
"""
import numpy as np


def qrd_float(H, y):
    """H (N, 4, 4), y (N, S, 4) -> R (N, 4, 4), y_tilde (N, S, 4), perm (N, 4) = 0..3, no sorting."""
    Q, R = np.linalg.qr(H)
    d = np.diagonal(R, axis1=-2, axis2=-1)
    mag = np.abs(d)
    ph = np.where(mag > 0, d / np.where(mag > 0, mag, 1), 1)
    R = np.conj(ph)[..., :, None] * R
    Q = Q * ph[..., None, :]
    i = np.arange(4)
    R[..., i, i] = mag                              # remove the rounding residue of the imaginary part
    y_tilde = y @ np.conj(Q)                        # row vectors: (Q^H y)^T = y^T Q*
    return R, y_tilde, np.broadcast_to(i, (len(H), 4))


def sorted_qrd_float(H, y):
    """
    Sorted QRD (Wuebben et al.), same shapes as qrd_float. Every step takes the remaining column with the smallest
    norm, so the weak streams end up in the upper rows and the detector, which begins at row 4, begins with a strong one.
    """
    perm = _sort_order(H)
    R, y_tilde, _ = qrd_float(np.take_along_axis(H, perm[:, None, :], axis=2), y)
    return R, y_tilde, perm


def _sort_order(H):
    """Column order of the sorted QRD, found with Gram-Schmidt steps."""
    N = len(H)
    n = np.arange(N)
    A = H.copy()
    perm = np.tile(np.arange(4), (N, 1))
    for i in range(3):
        k = i + np.argmin(np.sum(np.abs(A[:, :, i:]) ** 2, axis=1), axis=1)
        A[n, :, i], A[n, :, k] = A[n, :, k], A[n, :, i].copy()
        perm[n, i], perm[n, k] = perm[n, k], perm[n, i].copy()
        q = A[:, :, i] / np.linalg.norm(A[:, :, i], axis=1)[:, None]
        r = np.conj(q)[:, None, :] @ A[:, :, i + 1:]            # (N, 1, columns left)
        A[:, :, i + 1:] -= q[:, :, None] * r
    return perm


def restore_order(k, perm):
    """Values in detector order (N, ..., 4) -> original stream order."""
    out = np.empty_like(k)
    np.put_along_axis(out, np.broadcast_to(perm.reshape(len(perm), *(1,) * (k.ndim - 2), 4), k.shape), k, axis=-1)
    return out
