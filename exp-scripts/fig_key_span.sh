#!/bin/bash
# Key span of the levels: block cache misses of RocksDB, Monkey, Mnemosyne, Mnemosyne+,
# ElasticBF and SHaMBa, split into data, index and filter blocks, when the levels do
# not all span the whole key range.
#   2M unique keys (64 B keys, 960 B values, 2 GB), T=10, 1 MB memtable and SST
#   files, 4 KB blocks, no compression, databases on a RAM file system (/dev/shm).
#   The tree has 4 levels (L3 to L6) holding 0.1%, 0.9%, 9% and 90% of the keys, as
#   a 2M-key load does, and is loaded level by level (query_lat_exp
#   --layout_entries) with auto compactions disabled. The keys of a level are uniform
#   in a window of the key space centred on the middle; its width (span), top to
#   bottom, in % of the key space:
#     grow       25/50/75/100     (keys inserted from both ends towards the middle)
#     shrink     100/75/50/25
#     equal      100/100/100/100  (random insertion order)
#     peak       50/100/100/50
#     hourglass  100/50/50/100
#   Then 1M point lookups with 0, 20, ..., 100% zero-result lookups: existing ones
#   uniform over the keys, zero-result ones uniform over the key space.
#   Same memory for all the methods at a given bits-per-key: BCC_META_RATIO x X (2X
#   by default; e.g. BCC_META_RATIO=1.25 ./fig_key_span.sh), where X is the
#   index and filter size of RocksDB at that bits-per-key and setting, measured with
#   sst_dump (see ../skew-aware-bpk-benchmark/exp_key_span.sh).
# One figure per bits-per-key (12 and 18), at ZERO_PCT zero-result lookups (60 by
# default); another proportion only needs a new plot
# (PLOT_ONLY=1 ZERO_PCT=<pct> ./fig_key_span.sh).
# The settings run at the same time, with one log each: ../run_key_span_<setting>.out.
# Results: ../skew-aware-bpk-benchmark/agg_output/key_span.csv and key_span_levels.csv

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
	export KEEP_WORKLOADS="${KEEP_WORKLOADS:-1}"
fi
FIG_PREFIX="FigKeySpan${BCC_SUFFIX}"
FIG_DIR="${FIG_DIR:-../exp-figures}"
KEY_SPAN_CSV="agg_output/key_span${BCC_SUFFIX}.csv"
export OUTPUT_PREFIX="output-key-span${BCC_SUFFIX}-" LOG_PREFIX="../run_key_span${BCC_SUFFIX}_" DB_PREFIX="/dev/shm/key_span${BCC_SUFFIX}_"

# QUICK=1 runs a 1/100 scale version (20K keys, 10K lookups) that only checks that the
# whole pipeline works; its numbers are not meaningful, so its outputs, CSV and
# figures go to separate places (figures to ../quick-figures, never ../exp-figures).
if [ "${QUICK:-0}" = "1" ]; then
	SCALE_ENV="I=20000 Q=10000 OUTPUT_PREFIX=output-key-span${BCC_SUFFIX}-quick- WORKLOAD_PREFIX=../workload_generator_scripts/key_span_quick_ LOG_PREFIX=../run_key_span${BCC_SUFFIX}_quick_"
	KEY_SPAN_CSV="agg_output/key_span${BCC_SUFFIX}_quick.csv"
	unset KEEP_WORKLOADS
	FIG_DIR="../quick-figures"
	mkdir -p "${FIG_DIR}"
else
	SCALE_ENV=""
fi
export BPK_LIST KEY_SPAN_CSV BCC_META_RATIO

if [ "${PLOT_ONLY:-0}" != "1" ]; then
	echo "🚀 Starting script for the key span experiment..."

	# SKIP_BUILD=1 when everything has already been compiled
	if [ "${SKIP_BUILD:-0}" != "1" ]; then
		cd ../skew-aware-rocksdb-8.9.1
		echo "[Key Span] ⏳ Compiling the RocksDB library"
		make -j$(nproc) static_lib
		echo "[Key Span] ⏳ Compiling sst_dump"
		make -j$(nproc) DEBUG_LEVEL=0 LIB_MODE=static sst_dump
		cd -
		cd ../skew-aware-bpk-benchmark
		echo "[Key Span] ⏳ Compiling the executable query_lat_exp"
		make -j$(nproc) query_lat_exp
		cd -
	fi
	cd ../skew-aware-bpk-benchmark
	echo "[Key Span] ⏳ Executing workloads and measuring block cache misses..."
	env ${SCALE_ENV} ./main_key_span.sh ${RUNS}
	echo "[Key Span] ✅ Experiments complete"
	cd -
fi

cd ../plot_scripts/
echo "[Key Span] ⏳ Plotting..."
LEVELS_CSV="../skew-aware-bpk-benchmark/${KEY_SPAN_CSV%.csv}_levels.csv"
for bpk in ${BPK_LIST}
do
	python3 key-span-plot.py --path="../skew-aware-bpk-benchmark/${KEY_SPAN_CSV}" --levels="${LEVELS_CSV}" --bpk=${bpk} --zero_pct=${ZERO_PCT} --name=${FIG_DIR}/${FIG_PREFIX}-bpk${bpk}.pdf --title="${bpk} bits-per-key, ${ZERO_PCT}\\% zero-result lookups${BCC_TITLE}"
done
echo "[Key Span] ✅ Plotting completes."
cd -

echo "🎉 All tasks for the key span experiment are finished!"
