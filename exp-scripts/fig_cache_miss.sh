#!/bin/bash
# Block cache misses of RocksDB, Monkey (bottom-up and top-down), Mnemosyne,
# Mnemosyne+, ElasticBF and SHaMBa, split into data, index and filter blocks,
# with the number of SST files and the index and filter size of every method:
#   2M unique random keys (64 B keys, 960 B values, 2 GB), T=10, 1 MB memtable
#   and SST files, 4 KB blocks, no compression, databases on a RAM file system
#   (/dev/shm), block cache of 2x the index and filter size of vanilla RocksDB at
#   the same bits-per-key (measured with sst_dump), less what a method keeps
#   outside it (see ../skew-aware-bpk-benchmark/exp_cache_miss.sh), with 90%
#   reserved for the index and filter blocks (high priority, not pinned), then 1M uniform point lookups
#   with 0, 20, ..., 100% zero-result lookups interleaved; one figure per
#   bits-per-key (6, 12 and 18).
# Results: ../skew-aware-bpk-benchmark/agg_output/cache_miss.csv

# Exit immediately if any command fails.
set -e
ulimit -n 65535

RUNS="${RUNS:-1}"
# names the workload (filter_fp_<TAG>) and output (output-<TAG>) directories
TAG="cache-miss"
FIG_PREFIX="FigCacheMiss"
export TAG

# QUICK=1 runs a 1/100 scale version (20K keys, 10K lookups) that only checks
# that the whole pipeline works; its numbers are not meaningful.
if [ "${QUICK:-0}" = "1" ]; then
	SCALE_ENV="I=20000 Q=10000"
else
	SCALE_ENV=""
fi

echo "🚀 Starting script for the block cache miss experiment..."

# SKIP_BUILD=1 when ../run_all_experiments.sh has already compiled everything
if [ "${SKIP_BUILD:-0}" != "1" ]; then
	cd ../K-V-Workload-Generator
	make load_gen
	cd -
	cd ../skew-aware-rocksdb-8.9.1
	echo "[Cache Miss] ⏳ Compiling the RocksDB library"
	make -j$(nproc) static_lib
	echo "[Cache Miss] ⏳ Compiling sst_dump"
	make -j$(nproc) DEBUG_LEVEL=0 LIB_MODE=static sst_dump
	cd -
	cd ../skew-aware-bpk-benchmark
	echo "[Cache Miss] ⏳ Compiling the executable query_lat_exp"
	make -j$(nproc) query_lat_exp
	cd -
fi
cd ../skew-aware-bpk-benchmark
echo "[Cache Miss] ⏳ Executing workloads and measuring block cache misses..."
env ${SCALE_ENV} ./main_cache_miss.sh ${RUNS}
echo "[Cache Miss] ✅ Experiments complete"

cd ../plot_scripts/
echo "[Cache Miss] ⏳ Plotting..."
for bpk in 6 12 18
do
	python3 cache-miss-plot.py --path=../skew-aware-bpk-benchmark/agg_output/cache_miss.csv --bpk=${bpk} --name=../exp-figures/${FIG_PREFIX}-bpk${bpk}.pdf --title="${bpk} bits-per-key"
done
echo "[Cache Miss] ✅ Plotting completes."
cd -

echo "🎉 All tasks for the block cache miss experiment are finished!"
