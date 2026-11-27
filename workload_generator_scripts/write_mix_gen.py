#!/usr/bin/env python3
"""Write-heavy mixed workload (E&A paper): inserts of new keys (uniform over the key space)
interleaved with zero-result point lookups, after a load. Keys are 64 base-62 characters,
values 960 characters, in the format of load_gen ("I <key> <value>", "Q <key>").

    python3 write_mix_gen.py <out> <operations> <write fraction> <uniform|normal> [ndev 5] [seed 1]

normal: the lookups are drawn like load_gen's normal lookups: a normal distribution with
its mean at the smallest key and a standard deviation of ndev/62 of the key space,
truncated to the key space.
"""
import random
import sys

ALPHABET = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz'


def key_at(rng, p):
    # first 10 characters: p in base 62, then random characters
    digits = []
    for _ in range(10):
        p *= 62
        d = min(61, int(p))
        digits.append(ALPHABET[d])
        p -= d
    return ''.join(digits) + ''.join(rng.choice(ALPHABET) for _ in range(54))


def main(out, n, wfrac, dist, ndev=5.0, seed=1):
    rng = random.Random(seed)
    values = [''.join(rng.choice(ALPHABET) for _ in range(960)) for _ in range(256)]
    sigma = ndev / 62.0
    with open(out, 'w') as f:
        for _ in range(n):
            if rng.random() < wfrac:
                f.write('I %s %s\n' % (key_at(rng, rng.random()), values[rng.randrange(256)]))
            else:
                if dist == 'uniform':
                    p = rng.random()
                else:
                    p = abs(rng.gauss(0.0, sigma))
                    while p >= 1.0:
                        p = abs(rng.gauss(0.0, sigma))
                f.write('Q %s\n' % key_at(rng, p))


if __name__ == '__main__':
    a = sys.argv
    main(a[1], int(a[2]), float(a[3]), a[4], float(a[5]) if len(a) > 5 else 5.0, int(a[6]) if len(a) > 6 else 1)
