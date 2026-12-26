"""
Input of the LDPC_DEC testbench: LLRs of the receiver with rounded interfaces at 15 dB SNR. The file goes to
03_hw/LDPC_DEC/00_TESTBED/src/llr.hex. It has 27 MB and is not in the repository, because the error rate needs many codewords.

One line is one codeword, 3564 bits = {info, llr}. LLR n (S3.1) is in bits 5n and up, information bit n in bit 3240 + n. The
codewords are in the order in which they are sent: symbol of a lane, in_cw = 0..2.

    python gen/gen_ldpc.py             30000 codewords, the SPEC asks for at least that many
"""
import os
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "02_fxp"), str(ROOT / "02_fxp" / "run")]
from fixed import LLR  # noqa: E402  (first: finds 01_sw)
from sweep_ldpc import FRONT  # noqa: E402
from system import coded_llrs  # noqa: E402

SNR = 15.0                  # dB, at 16 dB there are too few wrong codewords to compare
BATCHES = 50
FRAMES = 100                # per batch, 6 codewords each
SEED = 61


def batch(b):
    """Lines of one batch."""
    llr, info = coded_llrs(FRONT, SNR, FRAMES, [SEED, b])
    value = np.rint(llr / LLR.lsb).astype(np.int64)
    assert abs(value).max() <= 15
    bits = np.concatenate([(value[..., None] >> np.arange(5) & 1).reshape(len(llr), -1), info], axis=1).astype(np.uint8)
    return "".join(f"{int.from_bytes(line.tobytes(), 'little'):0891x}\n" for line in np.packbits(bits, axis=1, bitorder="little"))


if __name__ == "__main__":
    with ProcessPoolExecutor(max(1, os.cpu_count() - 2)) as pool:
        text = "".join(pool.map(batch, range(BATCHES)))
    path = ROOT / "03_hw" / "LDPC_DEC" / "00_TESTBED" / "src" / "llr.hex"
    path.parent.mkdir(exist_ok=True)
    path.write_bytes(text.encode())
    print(f"{path.name}: {text.count(chr(10))} codewords")
