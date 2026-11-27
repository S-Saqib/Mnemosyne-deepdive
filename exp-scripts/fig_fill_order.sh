#!/bin/bash
# Fill order: block cache misses of RocksDB, Monkey (bottom-up and top-down), Mnemosyne,
# Mnemosyne+, ElasticBF and SHaMBa, split into data, index and filter blocks, after
# filling the database as db_bench's fill benchmarks do (analogs made with load_gen, see
# ../workload_generator_scripts/fill_order_workload.sh), all with 2M unique keys:
#     fillseq           inserts in key order
#     filluniquerandom  every key inserted once, in random order (the workload of
#                       ./fig_cache_miss.sh)
#     fillrandom        random writes: the inserts and 1.16M overwrites, interleaved
#   Then read-only point lookups with the defaults of ./fig_cache_miss.sh: 64 B keys, 960
#   B values, T=10, 1 MB memtable and SST files, 4 KB blocks, no compression, databases
#   on a RAM file system (/dev/shm), 1M uniform point lookups with 0, 20, ..., 100%
#   zero-result lookups, and the same memory for all the methods at a given bits-per-key:
#   BCC_META_RATIO x X (2X by default), where X is the index and filter size of RocksDB
#   at that bits-per-key and fill order, measured with sst_dump (see
#   ../skew-aware-bpk-benchmark/exp_fill_order.sh).
# One figure per bits-per-key (12 and 18), at ZERO_PCT zero-result lookups (60 by
# default); another proportion only needs a new plot
# (PLOT_ONLY=1 ZERO_PCT=<pct> ./fig_fill_order.sh).
# The orders run at the same time, with one log each: ../run_fill_order_<order>.out.
# Results: ../skew-aware-bpk-benchmark/agg_output/fill_order.csv, and the levels of
# RocksDB after the lookups in fill_order_levels.csv

# Exit immediately if any command fails.
set -e
ulimit -n 65535

RUNS="${RUNS:-1}"
ZERO_PCT="${ZERO_PCT:-60}"
BPK_LIST="${BPK_LIST:-12 18}"
# block cache = BCC_META_RATIO x index and filter size of RocksDB. Another ratio than
# the default 2 gets its own outputs, CSV, logs, databases and figures (suffix
# -bcc<ratio>), and reuses the workloads of the default run when they exist.
BCC_META_RATIO="${BCC_META_RATIO:-2}"
if [ "${BCC_META_RATIO}" = "2" ]; then
	BCC_SUFFIX=""
	BCC_TITLE=""
else
	BCC_SUFFIX="-bcc${BCC_META_RATIO}"
	BCC_TITLE=", block cache ${BCC_META_RATIO}X"
	export KEEP_WORKLOADS=1
fi
FIG_PREFIX="FigFillOrder${BCC_SUFFIX}"
FIG_DIR="${FIG_DIR:-../exp-figures}"
FILL_ORDER_CSV="agg_output/fill_order${BCC_SUFFIX}.csv"
export OUTPUT_PREFIX="output-fill-order${BCC_SUFFIX}-" LOG_PREFIX="../run_fill_order${BCC_SUFFIX}_" DB_PREFIX="/dev/shm/fill_order${BCC_SUFFIX}_"

# QUICK=1 runs a 1/100 scale version (20K keys, 10K lookups) that only checks that the
# whole pipeline works; its numbers are not meaningful, so its outputs, CSV and
# figures go to separate places (figures to ../quick-figures, never ../exp-figures).
if [ "${QUICK:-0}" = "1" ]; then
	SCALE_ENV="I=20000 Q=10000 OUTPUT_PREFIX=output-fill-order${BCC_SUFFIX}-quick- WORKLOAD_PREFIX=../workload_generator_scripts/fill_order_quick_ LOG_PREFIX=../run_fill_order${BCC_SUFFIX}_quick_"
	FILL_ORDER_CSV="agg_output/fill_order${BCC_SUFFIX}_quick.csv"
	unset KEEP_WORKLOADS
	FIG_DIR="../quick-figures"
	mkdir -p "${FIG_DIR}"
else
	SCALE_ENV=""
fi
export BPK_LIST FILL_ORDER_CSV BCC_META_RATIO

if [ "${PLOT_ONLY:-0}" != "1" ]; then
	echo "🚀 Starting script for the fill order experiment..."

	# SKIP_BUILD=1 when everything has already been compiled
	if [ "${SKIP_BUILD:-0}" != "1" ]; then
		cd ../skew-aware-rocksdb-8.9.1
		echo "[Fill Order] ⏳ Compiling the RocksDB library"
		make -j$(nproc) static_lib
		echo "[Fill Order] ⏳ Compiling sst_dump"
		make -j$(nproc) DEBUG_LEVEL=0 LIB_MODE=static sst_dump
		cd -
		cd ../skew-aware-bpk-benchmark
		echo "[Fill Order] ⏳ Compiling the executable query_lat_exp"
		make -j$(nproc) query_lat_exp
		cd -
	fi
	cd ../skew-aware-bpk-benchmark
	echo "[Fill Order] ⏳ Executing workloads and measuring block cache misses..."
	env ${SCALE_ENV} ./main_fill_order.sh ${RUNS}
	echo "[Fill Order] ✅ Experiments complete"
	cd -
fi

cd ../plot_scripts/
echo "[Fill Order] ⏳ Plotting..."
for bpk in ${BPK_LIST}
do
	python3 fill-order-plot.py --path="../skew-aware-bpk-benchmark/${FILL_ORDER_CSV}" --bpk=${bpk} --zero_pct=${ZERO_PCT} --name=${FIG_DIR}/${FIG_PREFIX}-bpk${bpk}.pdf --title="${bpk} bits-per-key, ${ZERO_PCT}\\% zero-result lookups${BCC_TITLE}"
done
echo "[Fill Order] ✅ Plotting completes."
cd -

echo "🎉 All tasks for the fill order experiment are finished!"
