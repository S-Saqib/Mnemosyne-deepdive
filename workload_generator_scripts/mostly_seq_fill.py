#!/usr/bin/env python3
"""A mostly-sequential fill from the inserts of another fill (fill order experiment):
a fraction of the inserts arrive in key order (bytewise, as RocksDB compares keys), the
others at uniformly random positions among them, as with time-ordered keys and a few
late or random writes.

    python3 mostly_seq_fill.py <inserts in> <inserts out> [random fraction, def 0.1] [seed, def 1]
"""
import random
import sys


def main(src, dst, frac=0.1, seed=1):
    with open(src, 'rb') as f:
        lines = f.read().splitlines(keepends=True)
    rng = random.Random(seed)
    idx = list(range(len(lines)))
    rng.shuffle(idx)
    n_rand = int(round(frac * len(lines)))
    rand_set = set(idx[:n_rand])
    seq = sorted((lines[i] for i in range(len(lines)) if i not in rand_set), key=lambda l: l.split(b' ')[1])
    late = [lines[i] for i in idx[:n_rand]]
    # random positions in the sequential stream, in increasing order
    pos = sorted(rng.randrange(len(seq) + 1) for _ in late)
    out, j = [], 0
    for k, line in enumerate(seq):
        while j < len(late) and pos[j] == k:
            out.append(late[j])
            j += 1
        out.append(line)
    out.extend(late[j:])
    with open(dst, 'wb') as f:
        f.writelines(out)
    print('%s: %d inserts, %d in key order, %d at random positions' % (dst, len(out), len(seq), len(late)))


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2], float(sys.argv[3]) if len(sys.argv) > 3 else 0.1,
         int(sys.argv[4]) if len(sys.argv) > 4 else 1)
