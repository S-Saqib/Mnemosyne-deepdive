#!/usr/bin/env python3
# Average the "cache stats (<method>): ..." lines of exp_cache_size.sh over the
# runs and write one CSV:
#   python3 merge_cache_size.py <runs> <output_csv> <output_prefix>
# reads <output_prefix><run>/bpk<bpk>_Z<Z>_Y<Y>-output.txt and writes one row per
# bits-per-key, proportion of zero-result lookups, Y and method.
import glob
import os
import re
import sys
from collections import defaultdict

FILE_RE = re.compile(r'bpk([0-9.]+)_Z([0-9.]+)_Y([0-9.]+)-output\.txt$')
LINE_RE = re.compile(r'^cache stats \(([^)]+)\): (.*)$')
FIELDS = ['data_misses', 'index_misses', 'filter_misses',
          'data_cache_hits', 'index_cache_hits', 'filter_cache_hits',
          'sst_files', 'index_bytes', 'filter_bytes', 'metadata_bytes',
          'block_cache_bytes', 'data_cache_bytes', 'index_cache_bytes',
          'filter_cache_bytes', 'filter_required_bytes', 'filter_resident_bytes']


def main(runs, output_csv, output_prefix):
    # (bpk, Z, Y, method) -> field -> list of values, one per run
    values = defaultdict(lambda: defaultdict(list))
    for run in range(1, runs + 1):
        paths = glob.glob('%s%d/bpk*_Z*_Y*-output.txt' % (output_prefix, run))
        if not paths:
            sys.exit('no outputs in %s%d' % (output_prefix, run))
        for path in paths:
            m = FILE_RE.search(os.path.basename(path))
            bpk, z, y = float(m.group(1)), float(m.group(2)), float(m.group(3))
            with open(path) as f:
                for line in f:
                    lm = LINE_RE.match(line.strip())
                    if not lm:
                        continue
                    stats = dict(kv.split('=') for kv in lm.group(2).split())
                    for field in FIELDS:
                        values[(bpk, z, y, lm.group(1))][field].append(int(stats[field]))

    with open(output_csv, 'w') as f:
        f.write('bpk,zero_pct,y,method,runs,' + ','.join(FIELDS) + '\n')
        for (bpk, z, y, method), fields in sorted(values.items()):
            n = len(fields[FIELDS[0]])
            avgs = [sum(fields[k]) / n for k in FIELDS]
            f.write('%g,%d,%g,%s,%d,%s\n' % (bpk, round(z * 100), y, method, n,
                                             ','.join('%.1f' % a for a in avgs)))
    print('wrote %s (%d rows)' % (output_csv, len(values)))


if __name__ == '__main__':
    main(int(sys.argv[1]), sys.argv[2], sys.argv[3])
