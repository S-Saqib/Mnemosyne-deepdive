#!/bin/bash

runs=$1

# TAG (set by ../exp-scripts/fig_cache_miss.sh) names the workload and output directories
OUTPUT_DIR="output-${TAG}"
RUN_PREFIX="${OUTPUT_DIR}-run"

for i in `seq 1 ${runs}`
do
	# RESUME=1 continues with the workloads of the run that was stopped
	# KEEP_WORKLOADS=1 reuses the workload when it exists (load_gen is deterministic, so it
	# is the one it would write), so that other experiments can read it meanwhile
	if [ "${RESUME:-0}" != "1" ] && { [ "${KEEP_WORKLOADS:-0}" != "1" ] || [ ! -f "../workload_generator_scripts/filter_fp_${TAG}/Z1.0_query_workload.txt" ]; }; then
		echo "[Cache Miss] ⏳ Preparing workloads for Run ${i}..."
		cd ../workload_generator_scripts/
		../workload_generator_scripts/filter_fp_workload.sh
		cd -
	fi
	./exp_cache_miss.sh || exit 1
	mkdir -p "${RUN_PREFIX}${i}"
	mv ${OUTPUT_DIR}/*.txt ${RUN_PREFIX}${i}/
done
mkdir -p "agg_output/"
python3 merge_cache_miss.py ${runs} agg_output/cache_miss.csv ${RUN_PREFIX}
