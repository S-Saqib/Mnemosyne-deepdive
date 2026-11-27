#!/bin/bash
# Runs the block cache size experiment now, alongside the filter false-positive runs
# of run_all_experiments.sh. Those use ./query_lat_exp and disk; this uses its own
# binary (query_lat_exp_cache_size, with the cache size overflow fix) and /dev/shm.
# Start it in tmux, not from a session of Claude or of an editor. Its options go to
# ./exp-scripts/fig_cache_size.sh, e.g. ./run_cache_size_parallel.sh --dist normal5

cd "$(dirname "$0")" || exit 1
ulimit -n 65535

echo "$(date) starting the block cache size experiment"
cp skew-aware-bpk-benchmark/query_lat_exp skew-aware-bpk-benchmark/query_lat_exp_cache_size || exit 1
(cd exp-scripts && RESUME=1 SKIP_BUILD=1 QUERY_LAT_EXP=./query_lat_exp_cache_size ./fig_cache_size.sh "$@")
echo "$(date) block cache size experiment done, status=$?"
