#!/usr/bin/env python3
# Average the filter memory of the "cache stats (<method>): ..." lines over the
# runs of the three experiments and write one CSV:
#   python3 merge_filter_memory.py <runs> <output_csv> <point_prefix> <range_prefix> <rw_prefix>
# reads <prefix><run>/bpk<bpk>_{Z<Z>,P<point_pct>,W<write_pct>}-output.txt and
# writes one row per experiment, workload, bits-per-key and method. filter_bpk is
# filter_required_bytes per entry, in bits.
import glob
import os
import re
import sys
from collections import defaultdict

# experiment, pattern of the workload in the file name, position on the x-axis
# (in the order of the experiment's own figures) and label of a workload
EXPERIMENTS = [
    ['point', r'Z([0-9.]+)', lambda z: round(float(z) * 100), lambda z: '%d' % round(float(z) * 100)],
    ['range', r'P([0-9]+)', int, lambda p: '%d:%d' % (int(p), 100 - int(p))],
    ['rw', r'W([0-9]+)', int, lambda w: '%d:%d' % (100 - int(w), int(w))]
]
LINE_RE = re.compile(r'^cache stats \(([^)]+)\): (.*)$')
FIELDS = ['filter_required_bytes', 'filter_resident_bytes', 'filter_bytes',
          'filter_cache_bytes', 'index_cache_bytes', 'data_cache_bytes',
          'block_cache_bytes', 'num_entries', 'sst_files']


def main(runs, output_csv, prefixes):
    # (experiment, x, label, bpk, method) -> field -> list of values, one per run
    values = defaultdict(lambda: defaultdict(list))
    for (experiment, pattern, position, label), prefix in zip(EXPERIMENTS, prefixes):
        file_re = re.compile(r'bpk([0-9.]+)_%s-output\.txt$' % pattern)
        for run in range(1, runs + 1):
            paths = glob.glob('%s%d/bpk*-output.txt' % (prefix, run))
            if not paths:
                sys.exit('no outputs of the %s experiment in %s%d' % (experiment, prefix, run))
            for path in paths:
                m = file_re.search(os.path.basename(path))
                bpk, workload = float(m.group(1)), m.group(2)
                with open(path) as f:
                    for line in f:
                        lm = LINE_RE.match(line.strip())
                        if not lm:
                            continue
                        stats = dict(kv.split('=') for kv in lm.group(2).split())
                        key = (experiment, position(workload), label(workload), bpk, lm.group(1))
                        for field in FIELDS:
                            values[key][field].append(int(stats[field]))

    with open(output_csv, 'w') as f:
        f.write('experiment,x,workload,bpk,method,runs,filter_bpk,' + ','.join(FIELDS) + '\n')
        for (experiment, x, workload, bpk, method), fields in sorted(values.items()):
            n = len(fields[FIELDS[0]])
            avgs = {k: sum(fields[k]) / n for k in FIELDS}
            filter_bpk = avgs['filter_required_bytes'] * 8 / max(avgs['num_entries'], 1)
            f.write('%s,%d,%s,%g,%s,%d,%.3f,%s\n' % (experiment, x, workload, bpk, method, n, filter_bpk,
                                                     ','.join('%.1f' % avgs[k] for k in FIELDS)))
    print('wrote %s (%d rows)' % (output_csv, len(values)))


if __name__ == '__main__':
    main(int(sys.argv[1]), sys.argv[2], sys.argv[3:6])
