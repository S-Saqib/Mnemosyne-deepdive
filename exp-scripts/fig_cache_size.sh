#!/bin/bash
# Block cache misses of RocksDB, Monkey (bottom-up and top-down), Mnemosyne,
# Mnemosyne+, ElasticBF and SHaMBa, split into data, index and filter blocks, for a
# block cache of Y x X, with Y = 0.5, 2, 8, 32, 128 and 512, where X is the index and
# filter size of vanilla RocksDB at 12 bits-per-key, measured with sst_dump, and a
# method's block cache is less what it keeps outside it:
#   2M unique random keys (64 B keys, 960 B values, 2 GB), T=10, 1 MB memtable and
#   SST files, 4 KB blocks, no compression, databases on a RAM file system
#   (/dev/shm), then 1M point lookups with 60% zero-result lookups.
#
# Usage: ./fig_cache_size.sh [--dist uniform|normal1|normal5|all] [--dry-run]
#   --dist uniform   uniform lookups, the workload of ./fig_cache_miss.sh (default)
#   --dist normal1   normal lookups with a standard deviation of 1 (NDEV=1.0)
#   --dist normal5   normal lookups with a standard deviation of 5 (NDEV=5.0)
#   --dist all       the three, one after the other
#   --dry-run        print the workload, output, CSV and figure, and run nothing
# Results: ../skew-aware-bpk-benchmark/agg_output/cache_size.csv (uniform) or
# cache_size_normal-sigma<NDEV>.csv

# Exit immediately if any command fails.
set -e
ulimit -n 65535

DRY_RUN=0
DIST_OPTION=""
while [ $# -gt 0 ]; do
	case "$1" in
		--dist)
			DIST_OPTION="${2:-}"
			shift 2 || { echo "--dist needs a value: uniform, normal1, normal5 or all"; exit 1; }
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
case "${DIST_OPTION}" in
	"") ;;
	uniform) DIST=0 ;;
	normal1) DIST=1; NDEV=1.0 ;;
	normal5) DIST=1; NDEV=5.0 ;;
	all)
		for dist in uniform normal1 normal5; do
			echo "=== block cache size experiment: ${dist}"
			if [ "${DRY_RUN}" = "1" ]; then
				"$0" --dist "${dist}" --dry-run
			else
				"$0" --dist "${dist}"
			fi
		done
		exit 0
		;;
	*)
		echo "--dist must be uniform, normal1, normal5 or all, not: ${DIST_OPTION}"
		exit 1
		;;
esac

RUNS="${RUNS:-1}"
BPK="${BPK:-12}"
Z="${Z:-0.6}"
FIG_PREFIX="${FIG_PREFIX:-FigCacheSize}"
# DIST=1 uses the normal lookups of ./fig_filter_fp.sh with NDEV as the standard
# deviation (about NDEV/62 of the key range), with their own workloads, output
# directory, CSV and figure, so that the uniform results are kept.
DIST="${DIST:-0}"
NDEV="${NDEV:-1.0}"
DIST_TITLE=""
if [ "${DIST}" = "1" ]; then
	DIST_TAG="normal-sigma${NDEV}"
	WORKLOAD_TAG="${WORKLOAD_TAG:-${DIST_TAG}}"
	TAG="${TAG:-cache-size-${DIST_TAG}}"
	FIG_PREFIX="FigCacheSize-${DIST_TAG}"
	CACHE_SIZE_CSV="cache_size_${DIST_TAG}.csv"
	DIST_TITLE=", normal lookups (SDEV ${NDEV})"
elif [ "${DIST}" != "0" ]; then
	echo "DIST must be 0 (uniform) or 1 (normal)"
	exit 1
fi
CACHE_SIZE_CSV="${CACHE_SIZE_CSV:-cache_size.csv}"
# names the output (output-<TAG>) directory
TAG="${TAG:-cache-size}"
export TAG BPK Z DIST NDEV CACHE_SIZE_CSV
if [ -n "${WORKLOAD_TAG:-}" ]; then
	export WORKLOAD_TAG
fi

if [ "${DRY_RUN}" = "1" ]; then
	echo "workload: ../workload_generator_scripts/filter_fp_${WORKLOAD_TAG:-cache-miss}/"
	echo "outputs:  ../skew-aware-bpk-benchmark/output-${TAG}-run<run>/"
	echo "csv:      ../skew-aware-bpk-benchmark/agg_output/${CACHE_SIZE_CSV}"
	echo "figure:   ../exp-figures/${FIG_PREFIX}-bpk${BPK}.pdf"
	exit 0
fi

if [ "${PLOT_ONLY:-0}" != "1" ]; then
	echo "🚀 Starting script for the block cache size experiment..."

	# SKIP_BUILD=1 when everything has already been compiled
	if [ "${SKIP_BUILD:-0}" != "1" ]; then
		cd ../K-V-Workload-Generator
		make load_gen
		cd -
		cd ../skew-aware-rocksdb-8.9.1
		echo "[Cache Size] ⏳ Compiling the RocksDB library"
		make -j$(nproc) static_lib
		echo "[Cache Size] ⏳ Compiling sst_dump"
		make -j$(nproc) DEBUG_LEVEL=0 LIB_MODE=static sst_dump
		cd -
		cd ../skew-aware-bpk-benchmark
		echo "[Cache Size] ⏳ Compiling the executable query_lat_exp"
		make -j$(nproc) query_lat_exp
		cd -
	fi
	cd ../skew-aware-bpk-benchmark
	echo "[Cache Size] ⏳ Executing workloads and measuring block cache misses..."
	./main_cache_size.sh ${RUNS}
	echo "[Cache Size] ✅ Experiments complete"
	cd -
fi

cd ../plot_scripts/
echo "[Cache Size] ⏳ Plotting..."
ZERO_PCT=$(python3 -c "print(round(${Z} * 100))")
python3 cache-size-plot.py --path="${CSV:-../skew-aware-bpk-benchmark/agg_output/${CACHE_SIZE_CSV}}" --bpk=${BPK} --zero_pct=${ZERO_PCT} --name=../exp-figures/${FIG_PREFIX}-bpk${BPK}.pdf --title="${BPK} bits-per-key, ${ZERO_PCT}\\% zero-result lookups${DIST_TITLE}"
echo "[Cache Size] ✅ Plotting completes."
cd -

echo "🎉 All tasks for the block cache size experiment are finished!"
