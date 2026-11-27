#!/usr/bin/env python3
# One workload of the read and write mix experiment: operations in random order,
# a proportion write_pct of them inserts and the rest split evenly into scans,
# existing lookups and zero-result lookups.
#   python3 rw_mix_gen.py <ingestion_workload> <output> <operations> <write_pct> <range_entries> <ndev> [seed]
# load_gen does not fit: its inserts pick from a pool that also holds the
# preloaded keys (so most of them would overwrite), it delays lookups until 40% of
# the inserts are done, and its scans are always uniform.
#
# Reads are normal around the middle of the keys of the load phase, with a standard
# deviation of ndev/62 of them as in load_gen. Scans and existing lookups only pick
# keys of the load phase, so that they stay in the same region of the key space
# while the database grows; a scan runs up to the key that was range_entries away
# in the load phase, so it also returns the keys inserted in between.
import sys

import numpy as np

KEY_SIZE = 64
VALUE_SIZE = 960
ALPHABET = np.frombuffer(b'0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz', dtype=np.uint8)
CHUNK = 100000


def random_strings(rng, count, size):
    chars = ALPHABET[rng.integers(0, len(ALPHABET), (count, size))]
    return [row.tobytes().decode() for row in chars]


def normal_indexes(rng, count, size, ndev):
    # resample what falls outside of the keys, as Generator::getNext does
    indexes = np.empty(count, dtype=np.int64)
    missing = np.arange(count)
    while len(missing) > 0:
        drawn = np.rint(rng.normal(size / 2.0, size * ndev / 62.0, len(missing))).astype(np.int64)
        indexes[missing] = drawn
        missing = missing[(drawn < 0) | (drawn >= size)]
    return indexes


def unique_new_keys(rng, count, taken):
    keys = []
    while len(keys) < count:
        for key in random_strings(rng, min(count - len(keys), CHUNK), KEY_SIZE):
            if key not in taken:
                taken.add(key)
                keys.append(key)
    return keys


def main(ingestion_path, output_path, operations, write_pct, range_entries, ndev, seed):
    with open(ingestion_path) as f:
        loaded = sorted(line.split(' ', 2)[1] for line in f)
    taken = set(loaded)
    rng = np.random.default_rng(seed + write_pct)

    writes = operations * write_pct // 100
    reads = operations - writes
    scans, lookups, zero_lookups = reads // 3, (reads + 1) // 3, (reads + 2) // 3

    inserts = iter(unique_new_keys(rng, writes, taken))
    # as many unique zero-result keys as load_gen (--UZ 0.5)
    zero_pool = sorted(unique_new_keys(rng, (zero_lookups + 1) // 2, taken))
    max_start = len(loaded) - range_entries
    scan_starts = iter(np.minimum(normal_indexes(rng, scans, len(loaded), ndev), max_start).tolist())
    lookup_keys = iter(normal_indexes(rng, lookups, len(loaded), ndev).tolist())
    zero_keys = iter(normal_indexes(rng, zero_lookups, max(len(zero_pool), 1), ndev).tolist())

    kinds = np.repeat(np.array(list('ISQZ')), [writes, scans, lookups, zero_lookups])
    rng.shuffle(kinds)
    with open(output_path, 'w') as f:
        for begin in range(0, operations, CHUNK):
            lines = []
            for kind in kinds[begin:begin + CHUNK]:
                if kind == 'I':
                    lines.append('I %s %s\n' % (next(inserts), random_strings(rng, 1, VALUE_SIZE)[0]))
                elif kind == 'S':
                    start = next(scan_starts)
                    lines.append('S %s %s\n' % (loaded[start], loaded[start + range_entries - 1]))
                elif kind == 'Q':
                    lines.append('Q %s\n' % loaded[next(lookup_keys)])
                else:
                    lines.append('Q %s\n' % zero_pool[next(zero_keys)])
            f.writelines(lines)
    print('%s: %d inserts, %d scans, %d existing and %d zero-result lookups'
          % (output_path, writes, scans, lookups, zero_lookups))


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4]), int(sys.argv[5]),
         float(sys.argv[6]), int(sys.argv[7]) if len(sys.argv) > 7 else 42)
