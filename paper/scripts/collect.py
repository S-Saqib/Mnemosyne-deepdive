#!/usr/bin/env python3
"""Collect every per-cell output of the experiments into one long CSV (one row per output
file and method), the only input of make_figures.py.

    python3 scripts/collect.py

Reads
  ../skew-aware-bpk-benchmark/output-<experiment>-run<r>/<params>-output.txt   (source=new)
  ../results-before-fresh-cache/outputs/output-<experiment>-run<r>/...         (source=warm)
and writes data/runs.csv. <params> is a list of <letters><value> tokens separated by "_"
(bpk12_Z0.6_Y0.5 -> bpk=12, Z=0.6, Y=0.5). The "warm" outputs were made before every method
started its query phase with an empty block cache (see results-before-fresh-cache/README.md).
"""
import csv
import glob
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '..', '..'))
SOURCES = [('new', os.path.join(ROOT, 'skew-aware-bpk-benchmark')),
           ('warm', os.path.join(ROOT, 'results-before-fresh-cache', 'outputs'))]
PARAMS = ['bpk', 'Z', 'Y', 'F', 'B', 'S', 'O', 'P', 'W', 'D', 'E', 'R']
STATS = ['data_misses', 'index_misses', 'filter_misses', 'data_cache_hits', 'index_cache_hits',
         'filter_cache_hits', 'fg_index_misses', 'fg_filter_misses', 'fg_data_misses',
         'fg_data_cache_hits', 'sst_files', 'index_bytes', 'filter_bytes', 'metadata_bytes',
         'block_cache_bytes', 'data_cache_bytes', 'index_cache_bytes', 'filter_cache_bytes',
         'filter_required_bytes', 'filter_resident_bytes', 'num_entries']
FILTER = ['filter_positives', 'true_positives', 'false_positives', 'filter_negatives']
START = ['capacity', 'data_bytes', 'index_bytes', 'filter_bytes', 'live_index_bytes', 'live_filter_bytes']
EXTRA = ['latency_ms', 'level_bpk', 'level_span', 'rocksdb_metadata_bytes']
COLUMNS = (['source', 'experiment', 'run', 'file'] + PARAMS + ['method'] + STATS + FILTER +
           ['start_' + k for k in START] + EXTRA)

DIR_RE = re.compile(r'^output-(.+)-run(\d+)$')
TOKEN_RE = re.compile(r'^(bpk|[A-Z])(.+)$')
KV_LINE = re.compile(r'^(cache stats|filter stats|cache at query start|level bpk|final level span) \(([^)]+)\):(.*)$')
LAT_RE = re.compile(r'^point query latency(?: \(([^)]+)\))?: ([0-9.]+) \(ms/query\)')
META_RE = re.compile(r'^index and filter size of RocksDB by sst_dump \(bytes\): (\d+)')


def params_of(name):
    stem = name[:-len('-output.txt')]
    out = {}
    for tok in stem.split('_'):
        m = TOKEN_RE.match(tok)
        if m:
            out[m.group(1)] = m.group(2)
    return out


def parse(path):
    rows = {}
    meta = ''
    for line in open(path, errors='replace'):
        line = line.rstrip('\n')
        m = META_RE.match(line)
        if m and not meta:
            meta = m.group(1)
            continue
        m = KV_LINE.match(line)
        if m:
            kind, method, rest = m.group(1), m.group(2), m.group(3)
            if ' after ' in method:  # "level bpk (<name> after rebuild)"
                continue
            row = rows.setdefault(method, {})
            if kind == 'level bpk':
                row['level_bpk'] = rest.strip()
            elif kind == 'final level span':
                row['level_span'] = rest.strip()
            else:
                kv = dict(t.split('=', 1) for t in rest.split() if '=' in t)
                if kind == 'cache stats':
                    for k in STATS:
                        if k in kv:
                            row[k] = kv[k]
                elif kind == 'filter stats':
                    for k in FILTER:
                        if k in kv:
                            row[k] = kv[k]
                elif kind == 'cache at query start':
                    for k in START:
                        if k in kv:
                            row['start_' + k] = kv[k]
            continue
        m = LAT_RE.match(line)
        if m:
            rows.setdefault(m.group(1) or 'rocksdb', {})['latency_ms'] = m.group(2)
    for row in rows.values():
        row['rocksdb_metadata_bytes'] = meta
    return {k: v for k, v in rows.items() if 'data_misses' in v}


def main():
    out_rows = []
    for source, base in SOURCES:
        for d in sorted(glob.glob(os.path.join(base, 'output-*-run*'))):
            m = DIR_RE.match(os.path.basename(d))
            if not m or not os.path.isdir(d):
                continue
            experiment, run = m.group(1), m.group(2)
            for f in sorted(glob.glob(os.path.join(d, '*-output.txt'))):
                p = params_of(os.path.basename(f))
                for method, stats in parse(f).items():
                    row = {'source': source, 'experiment': experiment, 'run': run,
                           'file': os.path.relpath(f, ROOT), 'method': method}
                    row.update(p)
                    row.update(stats)
                    out_rows.append(row)
    os.makedirs(os.path.join(HERE, '..', 'data'), exist_ok=True)
    dst = os.path.join(HERE, '..', 'data', 'runs.csv')
    with open(dst, 'w', newline='') as f:
        w = csv.DictWriter(f, fieldnames=COLUMNS, extrasaction='ignore')
        w.writeheader()
        w.writerows(out_rows)
    exps = sorted({(r['source'], r['experiment']) for r in out_rows})
    print('wrote %s: %d rows, %d experiments' % (dst, len(out_rows), len(exps)))
    for s, e in exps:
        n = sum(1 for r in out_rows if r['source'] == s and r['experiment'] == e)
        print('  %-5s %-45s %d' % (s, e, n))


if __name__ == '__main__':
    main()
