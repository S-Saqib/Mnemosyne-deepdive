#!/bin/bash
# Memory of the filters of RocksDB, Monkey (bottom-up and top-down), Mnemosyne,
# Mnemosyne+, ElasticBF and SHaMBa, for the point query types (0, 20, ..., 100%
# zero-result lookups, the workloads of ./fig_cache_miss.sh), the point:range mix
# (./fig_range_mix.sh) and the read:write mix (./fig_rw_mix.sh); one figure per
# experiment and bits-per-key (6, 12 and 18). Each figure shows the memory the
# filters require (all filters, or the unit budget of ElasticBF) and what is in
# memory at the end of the workload (filter blocks in the block cache, or the
# resident units of ElasticBF).
# The experiments run at the same time, on one thread and their background jobs
# each, with one log each: ../run_range_mix.out, ../run_rw_mix.out and
# ../run_filter_memory_point.out. They also produce the figures of ./fig_range_mix.sh
# and ./fig_rw_mix.sh; the results of ./fig_cache_miss.sh are kept.
# Results: ../skew-aware-bpk-benchmark/agg_output/filter_memory.csv

# Exit immediately if any command fails.
set -e
ulimit -n 65535

RUNS="${RUNS:-1}"
FIG_PREFIX="FigFilterMemory"
POINT_TAG="filter-memory-point"

# QUICK=1 runs a 1/100 scale version (20K keys, 10K operations) that only checks
# that the whole pipeline works; its numbers are not meaningful.
if [ "${QUICK:-0}" = "1" ]; then
	SCALE_ENV="I=20000 Q=10000"
else
	SCALE_ENV=""
fi

echo "🚀 Starting script for the filter memory experiment..."

# SKIP_BUILD=1 when ../run_all_experiments.sh has already compiled everything
if [ "${SKIP_BUILD:-0}" != "1" ]; then
	cd ../K-V-Workload-Generator
	make load_gen
	cd -
	cd ../skew-aware-rocksdb-8.9.1
	echo "[Filter Memory] ⏳ Compiling the RocksDB library"
	make -j$(nproc) static_lib
	echo "[Filter Memory] ⏳ Compiling sst_dump"
	make -j$(nproc) DEBUG_LEVEL=0 LIB_MODE=static sst_dump
	cd -
	cd ../skew-aware-bpk-benchmark
	echo "[Filter Memory] ⏳ Compiling the executable query_lat_exp"
	make -j$(nproc) query_lat_exp
	cd -
fi
export SKIP_BUILD=1

echo "[Filter Memory] ⏳ Running the three experiments..."
./fig_range_mix.sh > ../run_range_mix.out 2>&1 &
RANGE_PID=$!
./fig_rw_mix.sh > ../run_rw_mix.out 2>&1 &
RW_PID=$!
(
	cd ../skew-aware-bpk-benchmark
	env ${SCALE_ENV} TAG=${POINT_TAG} RAMFS_DB_HOME=/dev/shm/filter_memory_point_db ./main_filter_memory_point.sh ${RUNS}
) > ../run_filter_memory_point.out 2>&1 &
POINT_PID=$!

STATUS=0
wait ${RANGE_PID} || { echo "[Filter Memory] ❌ see ../run_range_mix.out"; STATUS=1; }
wait ${RW_PID} || { echo "[Filter Memory] ❌ see ../run_rw_mix.out"; STATUS=1; }
wait ${POINT_PID} || { echo "[Filter Memory] ❌ see ../run_filter_memory_point.out"; STATUS=1; }
if [ ${STATUS} -ne 0 ]; then
	exit ${STATUS}
fi
echo "[Filter Memory] ✅ Experiments complete"

cd ../skew-aware-bpk-benchmark
python3 merge_filter_memory.py ${RUNS} agg_output/filter_memory.csv output-${POINT_TAG}-run output-range-mix-run output-rw-mix-run

cd ../plot_scripts/
echo "[Filter Memory] ⏳ Plotting..."
for experiment in point range rw
do
	for bpk in 6 12 18
	do
		python3 filter-memory-plot.py --path=../skew-aware-bpk-benchmark/agg_output/filter_memory.csv --experiment=${experiment} --bpk=${bpk} --name=../exp-figures/${FIG_PREFIX}-${experiment}-bpk${bpk}.pdf --title="${bpk} bits-per-key"
	done
done
echo "[Filter Memory] ✅ Plotting completes."
cd -

echo "🎉 All tasks for the filter memory experiment are finished!"
