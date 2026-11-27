#!/usr/bin/env python3
# Average the "cache stats (<method>): ..." lines of exp_block_size.sh over the runs
# and write one CSV:
#   python3 merge_block_size.py <runs> <output_csv> <output_prefix>
# reads <output_prefix><run>/bpk<bpk>_Z<Z>_B<block size in KB>-output.txt and writes one row
# per bits-per-key, proportion of zero-result lookups, block size (bytes) and method. The
# misses come from RocksDB's LOG; an output without them, or a method without SST
# files, stops the merge.
import glob
import os
import re
import sys
from collections import defaultdict

FILE_RE = re.compile(r'bpk([0-9.]+)_Z([0-9.]+)_B([0-9]+)-output\.txt$')
LINE_RE = re.compile(r'^cache stats \(([^)]+)\): (.*)$')
LOG_MARKER = 'rocksdb log stats ('
FIELDS = ['data_misses', 'index_misses', 'filter_misses',
          'data_cache_hits', 'index_cache_hits', 'filter_cache_hits',
          'sst_files', 'index_bytes', 'filter_bytes', 'metadata_bytes',
          'block_cache_bytes', 'data_cache_bytes', 'index_cache_bytes',
          'filter_cache_bytes', 'filter_required_bytes', 'filter_resident_bytes']


def main(runs, output_csv, output_prefix):
    # (bpk, Z, block size, method) -> field -> list of values, one per run
    values = defaultdict(lambda: defaultdict(list))
    for run in range(1, runs + 1):
        paths = glob.glob('%s%d/bpk*_Z*_B*-output.txt' % (output_prefix, run))
        if not paths:
            sys.exit('no outputs in %s%d' % (output_prefix, run))
        for path in paths:
            m = FILE_RE.search(os.path.basename(path))
            bpk, z, block_size = float(m.group(1)), float(m.group(2)), int(m.group(3)) * 1024
            methods = 0
            with open(path) as f:
                text = f.read()
            if LOG_MARKER not in text:
                sys.exit('no misses from the LOG in %s' % path)
            for line in text.splitlines():
                lm = LINE_RE.match(line.strip())
                if not lm:
                    continue
                methods += 1
                stats = dict(kv.split('=') for kv in lm.group(2).split())
                if int(stats['sst_files']) == 0:
                    sys.exit('%s has no SST files in %s' % (lm.group(1), path))
                for field in FIELDS:
                    values[(bpk, z, block_size, lm.group(1))][field].append(int(stats[field]))
            if methods == 0:
                sys.exit('no cache stats in %s' % path)

    with open(output_csv, 'w') as f:
        f.write('bpk,zero_pct,block_size,method,runs,' + ','.join(FIELDS) + '\n')
        for (bpk, z, block_size, method), fields in sorted(values.items()):
            n = len(fields[FIELDS[0]])
            avgs = [sum(fields[k]) / n for k in FIELDS]
            f.write('%g,%d,%d,%s,%d,%s\n' % (bpk, round(z * 100), block_size, method, n,
                                             ','.join('%.1f' % a for a in avgs)))
    print('wrote %s (%d rows)' % (output_csv, len(values)))


if __name__ == '__main__':
    main(int(sys.argv[1]), sys.argv[2], sys.argv[3])
