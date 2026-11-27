#!/bin/bash
# Block cache misses of RocksDB, Monkey (bottom-up and top-down), Mnemosyne,
# Mnemosyne+, ElasticBF and SHaMBa, split into data, index and filter blocks, for
# each lookup distribution of ./fig_filter_fp.sh (uniform, and normal with NDEV=1
# and NDEV=5):
#   2M unique random keys (64 B keys, 960 B values, 2 GB), T=10, 1 MB memtable
#   and SST files, 4 KB blocks, no compression, databases on a RAM file system
#   (/dev/shm), then 1M point lookups with 0, 20, ..., 100% zero-result lookups
#   interleaved.
#   Same memory for all the methods at a given bits-per-key: 2X, where X is the
#   index and filter size of RocksDB at that bits-per-key, measured with sst_dump.
#   The block cache is 2X less what a method keeps outside it (see
#   ../skew-aware-bpk-benchmark/exp_cache_miss.sh), with 90% reserved for the
#   index and filter blocks (high priority, not pinned).
# One figure per bits-per-key (6, 12 and 18), at ZERO_PCT zero-result lookups (60
# by default). All the proportions are measured, so another one only needs a new
# plot (PLOT_ONLY=1 ZERO_PCT=<pct> ./fig_workload_miss.sh).
# The distributions run at the same time, with one log each:
# ../run_workload_miss_<workload>.out.
# Results: ../skew-aware-bpk-benchmark/agg_output/workload_miss.csv

# Exit immediately if any command fails.
set -e
ulimit -n 65535

RUNS="${RUNS:-1}"
ZERO_PCT="${ZERO_PCT:-60}"
FIG_PREFIX="FigWorkloadMiss"

# QUICK=1 runs a 1/100 scale version (20K keys, 10K lookups) that only checks
# that the whole pipeline works; its numbers are not meaningful.
if [ "${QUICK:-0}" = "1" ]; then
	SCALE_ENV="I=20000 Q=10000"
else
	SCALE_ENV=""
fi

if [ "${PLOT_ONLY:-0}" != "1" ]; then
	echo "🚀 Starting script for the workload block cache miss experiment..."

	# SKIP_BUILD=1 when ../run_all_experiments.sh has already compiled everything
	if [ "${SKIP_BUILD:-0}" != "1" ]; then
		cd ../K-V-Workload-Generator
		make load_gen
		cd -
		cd ../skew-aware-rocksdb-8.9.1
		echo "[Workload Miss] ⏳ Compiling the RocksDB library"
		make -j$(nproc) static_lib
		echo "[Workload Miss] ⏳ Compiling sst_dump"
		make -j$(nproc) DEBUG_LEVEL=0 LIB_MODE=static sst_dump
		cd -
		cd ../skew-aware-bpk-benchmark
		echo "[Workload Miss] ⏳ Compiling the executable query_lat_exp"
		make -j$(nproc) query_lat_exp
		cd -
	fi
	cd ../skew-aware-bpk-benchmark
	echo "[Workload Miss] ⏳ Executing workloads and measuring block cache misses..."
	env ${SCALE_ENV} ./main_workload_miss.sh ${RUNS}
	echo "[Workload Miss] ✅ Experiments complete"
	cd -
fi

cd ../plot_scripts/
echo "[Workload Miss] ⏳ Plotting..."
for bpk in 6 12 18
do
	python3 workload-miss-plot.py --path=../skew-aware-bpk-benchmark/agg_output/workload_miss.csv --bpk=${bpk} --zero_pct=${ZERO_PCT} --name=../exp-figures/${FIG_PREFIX}-bpk${bpk}.pdf --title="${bpk} bits-per-key, ${ZERO_PCT}\\% zero-result lookups"
done
echo "[Workload Miss] ✅ Plotting completes."
cd -

echo "🎉 All tasks for the workload block cache miss experiment are finished!"
