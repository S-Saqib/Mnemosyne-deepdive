#!/usr/bin/env python3
# Average the "cache stats (<method>): ..." lines of main_workload_miss.sh over the
# runs and write one CSV for all the lookup distributions:
#   python3 merge_workload_miss.py <runs> <output_csv> <output_prefix>
# reads <output_prefix><workload>-run<run>/bpk<bpk>_Z<Z>-output.txt and writes one
# row per workload, bits-per-key, proportion of zero-result lookups and method.
import glob
import os
import sys
from collections import defaultdict

from merge_cache_miss import FIELDS, FILE_RE, LINE_RE

WORKLOADS = ['uniform', 'normal-sigma1.0', 'normal-sigma5.0']


def main(runs, output_csv, output_prefix):
    # (workload, bpk, Z, method) -> field -> list of values, one per run
    values = defaultdict(lambda: defaultdict(list))
    for workload in WORKLOADS:
        for run in range(1, runs + 1):
            pattern = '%s%s-run%d/bpk*_Z*-output.txt' % (output_prefix, workload, run)
            for path in glob.glob(pattern):
                m = FILE_RE.search(os.path.basename(path))
                bpk, z = float(m.group(1)), float(m.group(2))
                with open(path) as f:
                    for line in f:
                        lm = LINE_RE.match(line.strip())
                        if not lm:
                            continue
                        stats = dict(kv.split('=') for kv in lm.group(2).split())
                        for field in FIELDS:
                            values[(workload, bpk, z, lm.group(1))][field].append(int(stats[field]))

    with open(output_csv, 'w') as f:
        f.write('workload,bpk,zero_pct,method,runs,' + ','.join(FIELDS) + '\n')
        for (workload, bpk, z, method), fields in sorted(values.items()):
            n = len(fields[FIELDS[0]])
            avgs = [sum(fields[k]) / n for k in FIELDS]
            f.write('%s,%g,%d,%s,%d,%s\n' % (workload, bpk, round(z * 100), method, n,
                                             ','.join('%.1f' % a for a in avgs)))
    print('wrote %s (%d rows)' % (output_csv, len(values)))


if __name__ == '__main__':
    main(int(sys.argv[1]), sys.argv[2], sys.argv[3])
