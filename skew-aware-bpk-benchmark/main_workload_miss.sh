#!/bin/bash
# Block cache misses for each lookup distribution of exp_filter_fp.sh: the runs of
# the block cache miss experiment (exp_cache_miss.sh), once per distribution and
# under its own TAG, so that the results of the other experiments are kept. The
# distributions run at the same time, with one database directory and one log each
# (../run_workload_miss_<workload>.out).

runs=$1

# workload name, DIST and NDEV of ../workload_generator_scripts/filter_fp_workload.sh
WORKLOADS=("uniform 0 1.0" "normal-sigma1.0 1 1.0" "normal-sigma5.0 1 5.0")

run_workload() {
	local workload=$1
	export DIST=$2 NDEV=$3
	# TAG names the workload and output directories
	export TAG="workload-miss-${workload}"
	export RAMFS_DB_HOME="/dev/shm/workload_miss_${workload}_db"
	local OUTPUT_DIR="output-${TAG}"
	local RUN_PREFIX="${OUTPUT_DIR}-run"
	for i in `seq 1 ${runs}`
	do
		# RESUME=1 continues with the workloads of the run that was stopped
		if [ "${RESUME:-0}" != "1" ]; then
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
for spec in "${WORKLOADS[@]}"
do
	read -r workload dist ndev <<< "${spec}"
	( run_workload "${workload}" "${dist}" "${ndev}" ) > "../run_workload_miss_${workload}.out" 2>&1 &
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
