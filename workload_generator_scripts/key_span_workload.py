#!/usr/bin/env python3
"""Workloads of the key span experiment (../exp-scripts/fig_key_span.sh).

The LSM tree has fixed levels (entries of each level as a fraction of all the keys,
top to bottom) and each level has its own key span: its keys are drawn uniformly from
a window of the key space centred on the middle, as wide as the span of the level.
Writes to --out_dir:
  ingestion_workload.txt   the inserts, last level first and top level last (in that
                           order query_lat_exp --layout_entries puts them in the levels)
  layout_entries.txt       entries of each level, top to bottom, comma-separated (the
                           value of --layout_entries)
  layout.txt               level, entries, span and window of each level
  Z<Z>_query_workload.txt  Q point lookups for each proportion of zero-result lookups Z:
                           existing lookups uniform over the inserted keys, zero-result
                           lookups uniform over the key space, from a pool of
                           UZ x (number of zero-result lookups) unique keys, as in
                           ../K-V-Workload-Generator/load_gen
Keys are 64 characters of [0-9A-Za-z]; the first 10, read as base-62 digits in ASCII
order, place a key in the key space [0, 1), and the rest is random. Values are 960
random letters, as in load_gen (-E1024 -L0.0625).
"""
import argparse
import os

import numpy as np

KEY_ALPHABET = np.frombuffer(b'0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz', dtype=np.uint8)
VALUE_ALPHABET = np.frombuffer(b'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ', dtype=np.uint8)
PREFIX_DIGITS = 10
PREFIX_SPACE = 62 ** PREFIX_DIGITS  # < 2^63
CHUNK = 100000


def parse_list(text, cast):
    return [cast(x) for x in text.split(',') if x.strip()]


def prefixes_to_chars(prefixes):
    """base-62 digits of each prefix, most significant first, as key characters"""
    digits = np.empty((len(prefixes), PREFIX_DIGITS), dtype=np.int64)
    rest = prefixes.copy()
    for i in range(PREFIX_DIGITS - 1, -1, -1):
        digits[:, i] = rest % 62
        rest //= 62
    return KEY_ALPHABET[digits]


def make_keys(rng, prefixes, key_size):
    suffix = KEY_ALPHABET[rng.integers(0, 62, (len(prefixes), key_size - PREFIX_DIGITS))]
    return np.concatenate([prefixes_to_chars(prefixes), suffix], axis=1)


def draw_prefixes(rng, n, lo, hi, taken):
    """n unique prefixes uniform in [lo, hi) of the key space, none of them in taken"""
    a, b = int(lo * PREFIX_SPACE), int(hi * PREFIX_SPACE)
    out = np.unique(rng.integers(a, b, n, dtype=np.int64))
    out = out[~np.isin(out, taken)]
    while len(out) < n:
        more = rng.integers(a, b, n - len(out), dtype=np.int64)
        out = np.unique(np.concatenate([out, more]))
        out = out[~np.isin(out, taken)]
    return rng.permutation(out[:n])


def write_lines(f, op, keys, values=None):
    n, k = keys.shape
    width = 2 + k + 1 + (values.shape[1] + 1 if values is not None else 0)
    buf = np.empty((n, width), dtype=np.uint8)
    buf[:, 0] = ord(op)
    buf[:, 1] = ord(' ')
    buf[:, 2:2 + k] = keys
    if values is not None:
        buf[:, 2 + k] = ord(' ')
        buf[:, 3 + k:-1] = values
    buf[:, -1] = ord('\n')
    f.write(buf.tobytes())


def main(args):
    rng = np.random.default_rng(args.seed)
    spans = parse_list(args.spans, float)
    fractions = parse_list(args.fractions, float)
    if len(spans) != len(fractions):
        raise SystemExit('--spans and --fractions need one value per level')
    if any(not 0 < s <= 100 for s in spans):
        raise SystemExit('spans must be in (0, 100]')
    # entries of each level, top to bottom; the last level takes the rest
    entries = [int(round(args.I * f)) for f in fractions[:-1]]
    entries.append(args.I - sum(entries))
    os.makedirs(args.out_dir, exist_ok=True)

    windows = [(0.5 - s / 200.0, 0.5 + s / 200.0) for s in spans]
    level_prefixes = [None] * len(spans)
    taken = np.empty(0, dtype=np.int64)
    for j in range(len(spans) - 1, -1, -1):
        level_prefixes[j] = draw_prefixes(rng, entries[j], windows[j][0], windows[j][1], taken)
        taken = np.union1d(taken, level_prefixes[j])

    with open(os.path.join(args.out_dir, 'layout_entries.txt'), 'w') as f:
        f.write(','.join(str(n) for n in entries) + '\n')
    with open(os.path.join(args.out_dir, 'layout.txt'), 'w') as f:
        f.write('level(top=1) entries span_pct window_lo window_hi\n')
        for j, (n, s, (lo, hi)) in enumerate(zip(entries, spans, windows)):
            f.write('%d %d %g %.6f %.6f\n' % (j + 1, n, s, lo, hi))

    # inserts: last level first; keep the keys for the existing lookups
    all_keys = []
    with open(os.path.join(args.out_dir, 'ingestion_workload.txt'), 'wb') as f:
        for j in range(len(spans) - 1, -1, -1):
            for start in range(0, entries[j], CHUNK):
                prefixes = level_prefixes[j][start:start + CHUNK]
                keys = make_keys(rng, prefixes, args.key_size)
                values = VALUE_ALPHABET[rng.integers(0, 52, (len(prefixes), args.value_size))]
                write_lines(f, 'I', keys, values)
                all_keys.append(keys)
    all_keys = np.concatenate(all_keys)

    for z in parse_list(args.Z_list, float):
        num_zero = int(np.floor(args.Q * z))
        num_existing = args.Q - num_zero
        existing = all_keys[rng.integers(0, len(all_keys), num_existing)]
        pool_size = max(1, int(args.uz * num_zero)) if num_zero > 0 else 0
        if pool_size > 0:
            pool = make_keys(rng, draw_prefixes(rng, pool_size, 0.0, 1.0, taken), args.key_size)
            zero = pool[rng.integers(0, pool_size, num_zero)]
            queries = np.concatenate([existing, zero])
        else:
            queries = existing
        queries = queries[rng.permutation(len(queries))]
        with open(os.path.join(args.out_dir, 'Z%s_query_workload.txt' % ('%.1f' % z)), 'wb') as f:
            for start in range(0, len(queries), CHUNK):
                write_lines(f, 'Q', queries[start:start + CHUNK])
    print('wrote %s: entries %s, spans %s' % (args.out_dir, entries, spans))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--out_dir', required=True)
    parser.add_argument('--spans', required=True, help='span of each level in %% of the key space, top to bottom')
    parser.add_argument('--fractions', default='0.001,0.009,0.09,0.9',
                        help='share of the keys in each level, top to bottom [def: the 4 levels of a '
                             '2M-key load with T=10: 0.001,0.009,0.09,0.9]')
    parser.add_argument('-I', type=int, default=2000000, help='number of keys [def: 2000000]')
    parser.add_argument('-Q', type=int, default=1000000, help='point lookups per workload [def: 1000000]')
    parser.add_argument('--Z_list', default='0.0,0.2,0.4,0.6,0.8,1.0', help='proportions of zero-result lookups')
    parser.add_argument('--uz', type=float, default=0.5,
                        help='unique zero-result keys / zero-result lookups, as load_gen --UZ [def: 0.5]')
    parser.add_argument('--key_size', type=int, default=64)
    parser.add_argument('--value_size', type=int, default=960)
    parser.add_argument('--seed', type=int, default=1)
    main(parser.parse_args())
