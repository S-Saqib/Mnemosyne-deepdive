#!/bin/bash
# Finer memory budget sweep between 0.5X and 2X (E&A paper): the setup of
# ./fig_cache_size.sh (uniform lookups, 60% zero-result, 2M keys, 1 MB files) with
# Y = 0.75, 1, 1.25 and 1.5 (Y_LIST) at 6, 12 and 18 bits-per-key (BPK_LIST).
# Results: ../skew-aware-bpk-benchmark/agg_output/cache_size_fine.csv
set -e
cd ../skew-aware-bpk-benchmark
export TAG=cache-size-fine WORKLOAD_TAG=cache-miss Z=0.6 Y_LIST="${Y_LIST:-0.75 1 1.25 1.5}"
export RAMFS_DB_HOME=/dev/shm/cache_size_fine_db
for bpk in ${BPK_LIST:-6 12 18}; do
	BPK=${bpk} ./exp_cache_size.sh
done
mkdir -p output-cache-size-fine-run1
mv output-cache-size-fine/*.txt output-cache-size-fine-run1/
mkdir -p agg_output
python3 merge_cache_size.py 1 agg_output/cache_size_fine.csv output-cache-size-fine-run
echo "🎉 fine cache size sweep finished"
