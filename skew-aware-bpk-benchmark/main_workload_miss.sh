#!/bin/bash
# Block cache misses for each lookup distribution of exp_filter_fp.sh: the runs of
# the block cache miss experiment (exp_cache_miss.sh), once per distribution and
# under its own TAG, so that the results of the other experiments are kept. The
# distributions run at the same time, with one database directory and one log each
# (../run_workload_miss_<workload>.out).

runs=$1

# workload name, DIST and NDEV of ../workload_generator_scripts/filter_fp_workload.sh
# name and load_gen distribution flags of the lookups (ED: existing, ZD: zero-result;
# 0 uniform, 1 normal, 3 Zipfian with alpha 1)
declare -A WORKLOAD_FLAGS=(
	[uniform]="--ED 0 --ZD 0"
	[normal-sigma1.0]="--ED 1 --ZD 1 --ED_NDEV 1.0 --ZD_NDEV 1.0"
	[normal-sigma5.0]="--ED 1 --ZD 1 --ED_NDEV 5.0 --ZD_NDEV 5.0"
	[zipf]="--ED 3 --ZD 3"
	[uniform-existing-normal1-zero]="--ED 0 --ZD 1 --ZD_NDEV 1.0"
)
# WORKLOAD_NAMES: the workloads to run (default: the first three)
read -r -a WORKLOADS <<< "${WORKLOAD_NAMES:-uniform normal-sigma1.0 normal-sigma5.0}"

run_workload() {
	local workload=$1
	export LOOKUP_DIST_FLAGS="${WORKLOAD_FLAGS[${workload}]}"
	# TAG names the workload and output directories
	export TAG="workload-miss-${workload}"
	export RAMFS_DB_HOME="/dev/shm/workload_miss_${workload}_db"
	local OUTPUT_DIR="output-${TAG}"
	local RUN_PREFIX="${OUTPUT_DIR}-run"
	for i in `seq 1 ${runs}`
	do
		# RESUME=1 continues with the workloads of the run that was stopped
		# KEEP_WORKLOADS=1 reuses the workload when it exists (load_gen is deterministic, so it
		# is the one it would write), so that other experiments can read it meanwhile
		if [ "${RESUME:-0}" != "1" ] && { [ "${KEEP_WORKLOADS:-0}" != "1" ] || [ ! -f "../workload_generator_scripts/filter_fp_${TAG}/Z1.0_query_workload.txt" ]; }; then
			echo "[Workload Miss] ⏳ Preparing ${workload} workloads for Run ${i}..."
			cd ../workload_generator_scripts/
			../workload_generator_scripts/filter_fp_workload.sh
			cd -
		fi
		./exp_cache_miss.sh || exit 1
		mkdir -p "${RUN_PREFIX}${i}"
		mv ${OUTPUT_DIR}/*.txt ${RUN_PREFIX}${i}/
	done
}

PIDS=()
NAMES=()
for workload in "${WORKLOADS[@]}"
do
	[ -n "${WORKLOAD_FLAGS[${workload}]}" ] || { echo "[Workload Miss] unknown workload ${workload}"; exit 1; }
	( run_workload "${workload}" ) > "../run_workload_miss_${workload}.out" 2>&1 &
	PIDS+=($!)
	NAMES+=("${workload}")
done

STATUS=0
for idx in "${!PIDS[@]}"
do
	wait "${PIDS[$idx]}" || { echo "[Workload Miss] ❌ see ../run_workload_miss_${NAMES[$idx]}.out"; STATUS=1; }
done
if [ ${STATUS} -ne 0 ]; then
	exit ${STATUS}
fi

mkdir -p "agg_output/"
python3 merge_workload_miss.py ${runs} agg_output/workload_miss.csv output-workload-miss-
