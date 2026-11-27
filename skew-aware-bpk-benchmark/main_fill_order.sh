#!/bin/bash
# Fill order experiment: makes the workloads
# (../workload_generator_scripts/fill_order_workload.sh) and runs exp_fill_order.sh for
# every fill order. The orders run at the same time, with one database directory and one
# log each (../run_fill_order_<order>.out); a set of databases takes about 16 GB of
# /dev/shm.
#   ./main_fill_order.sh <runs>
# Environment: I, Q and Z_LIST (for the workloads), ORDERS (a subset of fillseq,
# filluniquerandom and fillrandom), OUTPUT_PREFIX, WORKLOAD_PREFIX, LOG_PREFIX, DB_PREFIX,
# FILL_ORDER_CSV, BCC_META_RATIO, KEEP_WORKLOADS=1 (reuses the workloads), RESUME=1 (keeps
# what has finished, see exp_resume_lib.sh).

runs=$1

read -r -a orders <<< "${ORDERS:-fillseq filluniquerandom fillmostlyseq fillrandom}"
OUTPUT_PREFIX="${OUTPUT_PREFIX:-output-fill-order-}"
WORKLOAD_PREFIX="${WORKLOAD_PREFIX:-../workload_generator_scripts/fill_order_}"
LOG_PREFIX="${LOG_PREFIX:-../run_fill_order_}"
DB_PREFIX="${DB_PREFIX:-/dev/shm/fill_order_}"

# the workloads of all the orders are made once, before the runs (the generator always
# writes the same keys, so a run number does not change them)
if [ "${KEEP_WORKLOADS:-0}" != "1" ] || [ ! -f "${WORKLOAD_PREFIX}fillrandom/ingestion_workload.txt" ]; then
	echo "[Fill Order] ⏳ Preparing the workloads..."
	PREFIX="$(basename "${WORKLOAD_PREFIX}")" ../workload_generator_scripts/fill_order_workload.sh || exit 1
fi
if [ ! -f "${WORKLOAD_PREFIX}fillmostlyseq/ingestion_workload.txt" ]; then
	echo "[Fill Order] ⏳ Preparing the fillmostlyseq workload..."
	MOSTLY_SEQ_ONLY=1 PREFIX="$(basename "${WORKLOAD_PREFIX}")" ../workload_generator_scripts/fill_order_workload.sh || exit 1
fi

run_order() {
	local order=$1
	export ORDER="${order}"
	export WORKLOAD_HOME="${WORKLOAD_PREFIX}${order}"
	export RAMFS_DB_HOME="${DB_PREFIX}${order}_db"
	export OUTPUT_DIR="${OUTPUT_PREFIX}${order}"
	for i in `seq 1 ${runs}`
	do
		./exp_fill_order.sh || exit 1
		mkdir -p "${OUTPUT_DIR}-run${i}"
		mv ${OUTPUT_DIR}/*.txt "${OUTPUT_DIR}-run${i}/"
	done
}

PIDS=()
for order in "${orders[@]}"
do
	( run_order "${order}" ) > "${LOG_PREFIX}${order}.out" 2>&1 &
	PIDS+=($!)
done

STATUS=0
for idx in "${!PIDS[@]}"
do
	wait "${PIDS[$idx]}" || { echo "[Fill Order] ❌ see ${LOG_PREFIX}${orders[$idx]}.out"; STATUS=1; }
done
if [ ${STATUS} -ne 0 ]; then
	exit ${STATUS}
fi

mkdir -p "agg_output/"
python3 merge_fill_order.py ${runs} "${FILL_ORDER_CSV:-agg_output/fill_order.csv}" "${OUTPUT_PREFIX}"
