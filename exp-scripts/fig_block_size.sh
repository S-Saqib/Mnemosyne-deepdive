#!/bin/bash
# Block cache misses of RocksDB, Monkey (bottom-up and top-down), Mnemosyne,
# Mnemosyne+, ElasticBF and SHaMBa, split into data, index and filter blocks, for data
# blocks of 4, 8, 16 and 32 KB in the SST files; the configuration of ./fig_sst_size.sh
# with the SST file size fixed:
#   2M unique random keys (64 B keys, 960 B values, 2 GB), T=10, 1 MB memtable and
#   SST files, no compression, 12 bits-per-key, databases on a RAM file system
#   (/dev/shm), block cache of 1.25 x X, where X is the index and filter size of
#   vanilla RocksDB at that block size, measured with sst_dump, less what a method
#   keeps outside the block cache, then 1M point lookups with 60% zero-result lookups.
#
# Usage: ./fig_block_size.sh [--dist uniform|normal5|all] [--dry-run]
#   --dist uniform   uniform lookups, the workload of ./fig_cache_miss.sh (default)
#   --dist normal5   normal lookups with a standard deviation of 5 (NDEV=5.0), for
#                    existing and zero-result lookups
#   --dist all       the two, one after the other
#   --dry-run        print the workload, output, CSV and figure, and run nothing
# Results: ../skew-aware-bpk-benchmark/agg_output/block_size.csv (uniform) or
# block_size_normal-sigma5.0.csv

# Exit immediately if any command fails.
set -e

DRY_RUN=0
DIST_OPTION="uniform"
while [ $# -gt 0 ]; do
	case "$1" in
		--dist)
			DIST_OPTION="${2:-}"
			shift 2 || { echo "--dist needs a value: uniform, normal5 or all"; exit 1; }
			;;
		--dry-run)
			DRY_RUN=1
			shift
			;;
		-h|--help)
			sed -n '/^# Usage:/,/^#   --dry-run/p' "$0" | sed 's/^# \{0,1\}//'
			exit 0
			;;
		*)
			echo "unknown option: $1 (see --help)"
			exit 1
			;;
	esac
done
DIST_TITLE=", uniform lookups"
case "${DIST_OPTION}" in
	uniform)
		WORKLOAD_TAG="cache-miss"
		TAG="block-size"
		FIG_PREFIX="FigBlockSize"
		BLOCK_SIZE_CSV="block_size.csv"
		;;
	normal5)
		NDEV=5.0
		WORKLOAD_TAG="normal-sigma${NDEV}"
		TAG="block-size-normal-sigma${NDEV}"
		FIG_PREFIX="FigBlockSize-normal-sigma${NDEV}"
		BLOCK_SIZE_CSV="block_size_normal-sigma${NDEV}.csv"
		DIST_TITLE=", normal lookups (SDEV ${NDEV})"
		# for ../workload_generator_scripts/filter_fp_workload.sh, if the workload is absent
		export DIST=1 NDEV
		;;
	all)
		for dist in uniform normal5; do
			echo "=== block size experiment: ${dist}"
			if [ "${DRY_RUN}" = "1" ]; then
				"$0" --dist "${dist}" --dry-run
			else
				"$0" --dist "${dist}"
			fi
		done
		exit 0
		;;
	*)
		echo "--dist must be uniform, normal5 or all, not: ${DIST_OPTION}"
		exit 1
		;;
esac

RUNS="${RUNS:-1}"
BPK="${BPK:-12}"
Z="${Z:-0.6}"
BCC_META_RATIO="${BCC_META_RATIO:-1.25}"
export TAG WORKLOAD_TAG BPK Z BCC_META_RATIO BLOCK_SIZE_CSV

if [ "${DRY_RUN}" = "1" ]; then
	echo "workload: ../workload_generator_scripts/filter_fp_${WORKLOAD_TAG}/"
	echo "outputs:  ../skew-aware-bpk-benchmark/output-${TAG}-run<run>/"
	echo "csv:      ../skew-aware-bpk-benchmark/agg_output/${BLOCK_SIZE_CSV}"
	echo "figure:   ../exp-figures/${FIG_PREFIX}-bpk${BPK}.pdf"
	exit 0
fi

if [ "${PLOT_ONLY:-0}" != "1" ]; then
	echo "🚀 Starting script for the block size experiment..."

	# SKIP_BUILD=1 when everything has already been compiled
	if [ "${SKIP_BUILD:-0}" != "1" ]; then
		cd ../K-V-Workload-Generator
		make load_gen
		cd -
		cd ../skew-aware-rocksdb-8.9.1
		echo "[Block Size] ⏳ Compiling the RocksDB library"
		make -j$(nproc) static_lib
		echo "[Block Size] ⏳ Compiling sst_dump"
		make -j$(nproc) DEBUG_LEVEL=0 LIB_MODE=static sst_dump
		cd -
		cd ../skew-aware-bpk-benchmark
		echo "[Block Size] ⏳ Compiling the executable query_lat_exp"
		make -j$(nproc) query_lat_exp
		cd -
	fi
	cd ../skew-aware-bpk-benchmark
	echo "[Block Size] ⏳ Executing workloads and measuring block cache misses..."
	./main_block_size.sh ${RUNS}
	echo "[Block Size] ✅ Experiments complete"
	cd -
fi

cd ../plot_scripts/
echo "[Block Size] ⏳ Plotting..."
ZERO_PCT=$(python3 -c "print(round(${Z} * 100))")
python3 block-size-plot.py --path="../skew-aware-bpk-benchmark/agg_output/${BLOCK_SIZE_CSV}" --bpk=${BPK} --zero_pct=${ZERO_PCT} --name=../exp-figures/${FIG_PREFIX}-bpk${BPK}.pdf --title="${BPK} bits-per-key, ${ZERO_PCT}\\% zero-result lookups, block cache ${BCC_META_RATIO}X${DIST_TITLE}"
echo "[Block Size] ✅ Plotting completes."
cd -

echo "🎉 All tasks for the block size experiment are finished!"
