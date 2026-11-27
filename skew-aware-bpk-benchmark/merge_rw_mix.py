#!/usr/bin/env python3
# Average the "cache stats (<method>): ..." lines of exp_rw_mix.sh over the runs
# and write one CSV for every bits-per-key:
#   python3 merge_rw_mix.py <runs> <output_csv> <output_prefix>
# reads <output_prefix><run>/bpk<bpk>_W<write_pct>-output.txt and writes one row
# per bits-per-key, proportion of writes and method.
import glob
import os
import re
import sys
from collections import defaultdict

FILE_RE = re.compile(r'bpk([0-9.]+)_W([0-9]+)-output\.txt$')
LINE_RE = re.compile(r'^cache stats \(([^)]+)\): (.*)$')
# fg_*_misses are the misses of the workload; data_misses, index_misses and
# filter_misses are from RocksDB's LOG, which also counts background compactions
FIELDS = ['fg_data_misses', 'fg_index_misses', 'fg_filter_misses',
          'fg_data_cache_hits', 'index_cache_hits', 'filter_cache_hits',
          'data_misses', 'index_misses', 'filter_misses', 'data_cache_hits',
          'sst_files', 'index_bytes', 'filter_bytes', 'metadata_bytes',
          'block_cache_bytes', 'num_entries']


def main(runs, output_csv, output_prefix):
    # (bpk, write_pct, method) -> field -> list of values, one per run
    values = defaultdict(lambda: defaultdict(list))
    for run in range(1, runs + 1):
        for path in glob.glob('%s%d/bpk*_W*-output.txt' % (output_prefix, run)):
            m = FILE_RE.search(os.path.basename(path))
            bpk, write_pct = float(m.group(1)), int(m.group(2))
            with open(path) as f:
                for line in f:
                    lm = LINE_RE.match(line.strip())
                    if not lm:
                        continue
                    stats = dict(kv.split('=') for kv in lm.group(2).split())
                    # outputs from before the LOG: index_misses was the foreground count
                    stats.setdefault('fg_index_misses', stats['index_misses'])
                    stats.setdefault('fg_filter_misses', stats['filter_misses'])
                    for field in FIELDS:
                        values[(bpk, write_pct, lm.group(1))][field].append(int(stats[field]))

    with open(output_csv, 'w') as f:
        f.write('bpk,read_pct,write_pct,method,runs,' + ','.join(FIELDS) + '\n')
        for (bpk, write_pct, method), fields in sorted(values.items()):
            n = len(fields[FIELDS[0]])
            avgs = [sum(fields[k]) / n for k in FIELDS]
            f.write('%g,%d,%d,%s,%d,%s\n' % (bpk, 100 - write_pct, write_pct, method, n,
                                             ','.join('%.1f' % a for a in avgs)))
    print('wrote %s (%d rows)' % (output_csv, len(values)))


if __name__ == '__main__':
    main(int(sys.argv[1]), sys.argv[2], sys.argv[3])
