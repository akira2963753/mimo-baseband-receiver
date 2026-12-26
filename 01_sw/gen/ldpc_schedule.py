"""
Schedule of one iteration of LDPC_DEC, and the three tables of 03_hw/LDPC_DEC/01_RTL/LDPC_DEC.v that follow from it.

One column of the sums (27 bits of the codeword) is read per cycle and one is written. A column that is read in cycle t leaves
the seven stages like this:
    t: select, t+1: rotate, t+2: subtract, t+3: min search
and after the last column of the layer: x 0.875, then for one column after the other: add, limit and write.

A layer can start before the layer before is written back, if every column that both of them use is written first and read
last. The start times are the earliest ones at which no column is read too early and no two columns are written at a time.

    python gen/ldpc_schedule.py        prints the tables
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ldpc_code import BASE, Z  # noqa: E402

COLUMNS = [[c for c, s in enumerate(row) if s >= 0] for row in BASE]
N_LAYER = len(COLUMNS)
SUBTRACT = 2                # cycles from the read of a column to its subtraction, the buffer has it one cycle later
ADD = 4                     # cycles from the read of the last column of a layer + 1 to the first addition


def schedule():
    """Start cycle, read order and write order of every layer, cycles of an iteration."""
    read, write = [], []
    for n, now in enumerate(COLUMNS):
        before, after = COLUMNS[n - 1], COLUMNS[(n + 1) % N_LAYER]
        read.append(sorted(now, key=lambda c: c in before))
        write.append(sorted(now, key=lambda c: c not in after))
    start, written = [], {}                             # written: cycle -> column, the sum can be read one cycle later
    for n in range(N_LAYER):
        t = start[-1] + len(COLUMNS[n - 1]) if n else 0
        size, last = len(COLUMNS[n]), {c: u for u, c in sorted(written.items())}
        while any(t + i <= last.get(c, -1) for i, c in enumerate(read[n])) or any(t + size + ADD + 1 + i in written for i in range(size)):
            t += 1
        start.append(t)
        written.update({t + size + ADD + 1 + i: c for i, c in enumerate(write[n])})
    return start, read, write, max(written) + 1


def slots(start, read, write):
    """Place in the buffer for every column of every layer. A place can be written in the cycle in which it is read."""
    busy, place = {}, {}
    todo = [(start[n] + i + SUBTRACT, start[n] + len(read[n]) + ADD + write[n].index(c), n, c) for n in range(N_LAYER) for i, c in enumerate(read[n])]
    for first, last, n, c in sorted(todo):
        place[n, c] = min(s for s in range(8) if busy.get(s, -1) <= first)
        busy[place[n, c]] = last
    return place


def tables():
    start, read, write, cycles = schedule()
    place, shift = slots(start, read, write), {}
    final = {c: BASE[n][c] for n in range(N_LAYER) for c in COLUMNS[n]}         # how the columns are rotated after an iteration
    rot, seen = dict(final), set()
    reads, adds, fetches = [], [], []
    for n in range(N_LAYER):
        for i, c in enumerate(read[n]):
            shift = (BASE[n][c] - rot[c]) % Z
            first = shift if c in seen else BASE[n][c]                          # the input is not rotated
            reads.append((start[n] + i, n, int(i == len(read[n]) - 1), i, c, place[n, c], shift, first))
            rot[c] = BASE[n][c]
            seen.add(c)
        for i, c in enumerate(write[n]):
            adds.append((start[n] + len(read[n]) + ADD + i, n, int(i == 0), read[n].index(c), c, place[n, c]))
        fetches.append(((start[n] - 1) % cycles, n))                            # the SRAM needs one cycle, its register another one
    assert not {t for t, *_ in fetches} & {a[0] for a in adds if a[2]}, "the message memory has only one port"
    return cycles, reads, adds, fetches


def verilog():
    cycles, reads, adds, fetches = tables()
    out = []
    for t, n, last, i, c, s, sh, f in reads:
        out.append(f"            8'd{t}: entry = {{1'b1, 1'b{last}, 3'd{i}, 5'd{c}, 3'd{s}, 5'd{sh}, 5'd{f}}};" + (f" // layer {n}" if i == 0 else ""))
    text = ["\n".join(out)]
    out = []
    for t, n, first, i, c, s in adds:
        out.append(f"            8'd{t}: entry = {{1'b1, 1'b{first}, 4'd{n}, 3'd{i}, 5'd{c}, 3'd{s}}};" + (f" // layer {n}" if first else ""))
    text.append("\n".join(out))
    text.append("\n".join(f"            8'd{t}: entry = {{1'b1, 4'd{n}}};" for t, n in sorted(fetches)))
    return cycles, text


if __name__ == "__main__":
    n_cycles, parts = verilog()
    for name, part in zip(("Read table", "Add table", "Fetch table"), parts):
        print(f"{name}, {n_cycles} cycles per iteration\n{part}\n")
