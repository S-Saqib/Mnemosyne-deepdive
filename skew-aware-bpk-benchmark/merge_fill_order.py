#!/usr/bin/env python3
# Average the "cache stats (<method>): ..." lines of exp_fill_order.sh over the runs and
# write one CSV for all the fill orders:
#   python3 merge_key_span.py <runs> <output_csv> <output_prefix>
# reads <output_prefix><order>-run<run>/bpk<bpk>_Z<Z>_O<order>-output.txt and writes
# one row per fill order, bits-per-key, proportion of zero-result lookups and method.
# Also writes <output_csv without .csv>_levels.csv: the levels of RocksDB after the
# lookups (the "final level span (rocksdb)" lines), one row per fill order, bits-per-key,
# proportion of zero-result lookups and level, with the entries, the lowest and highest
# key and the covered fraction of the key space.
# An output without misses from RocksDB's LOG, or a method without SST files, stops
# the merge.
import glob
import os
import re
import sys
from collections import defaultdict

from merge_sst_size import FIELDS, LINE_RE, LOG_MARKER

FILE_RE = re.compile(r'bpk([0-9.]+)_Z([0-9.]+)_O([A-Za-z0-9_-]+)-output\.txt$')
SPAN_RE = re.compile(r'^final level span \(rocksdb\):(.*)$')


def main(runs, output_csv, output_prefix):
    # (setting, bpk, Z, method) -> field -> list of values, one per run
    values = defaultdict(lambda: defaultdict(list))
    # (order, bpk, Z, level) -> (entries, lo, hi, covered) of the first run
    levels = {}
    for run in range(1, runs + 1):
        paths = glob.glob('%s*-run%d/bpk*_Z*_O*-output.txt' % (output_prefix, run))
        if not paths:
            sys.exit('no outputs in %s*-run%d' % (output_prefix, run))
        for path in paths:
            m = FILE_RE.search(os.path.basename(path))
            bpk, z, setting = float(m.group(1)), float(m.group(2)), m.group(3)
            with open(path) as f:
                text = f.read()
            if LOG_MARKER not in text:
                sys.exit('no misses from the LOG in %s' % path)
            methods = 0
            for line in text.splitlines():
                line = line.strip()
                sm = SPAN_RE.match(line)
                if sm:
                    for item in sm.group(1).split():
                        level, spec = item.split('=')
                        entries, lo, hi, covered = spec.split(':')
                        levels.setdefault((setting, bpk, z, int(level[1:])),
                                          (int(entries), float(lo), float(hi), float(covered)))
                    continue
                lm = LINE_RE.match(line)
                if not lm:
                    continue
                methods += 1
                stats = dict(kv.split('=') for kv in lm.group(2).split())
                if int(stats['sst_files']) == 0:
                    sys.exit('%s has no SST files in %s' % (lm.group(1), path))
                for field in FIELDS:
                    values[(setting, bpk, z, lm.group(1))][field].append(int(stats[field]))
            if methods == 0:
                sys.exit('no cache stats in %s' % path)

    with open(output_csv, 'w') as f:
        f.write('order,bpk,zero_pct,method,runs,' + ','.join(FIELDS) + '\n')
        for (setting, bpk, z, method), fields in sorted(values.items()):
            n = len(fields[FIELDS[0]])
            avgs = [sum(fields[k]) / n for k in FIELDS]
            f.write('%s,%g,%d,%s,%d,%s\n' % (setting, bpk, round(z * 100), method, n,
                                             ','.join('%.1f' % a for a in avgs)))
    levels_csv = re.sub(r'\.csv$', '', output_csv) + '_levels.csv'
    with open(levels_csv, 'w') as f:
        f.write('order,bpk,zero_pct,level,entries,lo,hi,covered\n')
        for (setting, bpk, z, level), (entries, lo, hi, covered) in sorted(levels.items()):
            f.write('%s,%g,%d,%d,%d,%.4f,%.4f,%.4f\n' % (setting, bpk, round(z * 100), level, entries, lo, hi, covered))
    print('wrote %s (%d rows) and %s' % (output_csv, len(values), levels_csv))


if __name__ == '__main__':
    main(int(sys.argv[1]), sys.argv[2], sys.argv[3])
