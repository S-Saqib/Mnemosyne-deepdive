#!/bin/bash
# The point query types of the filter memory experiment: the workloads and the runs
# of the block cache miss experiment (exp_cache_miss.sh), under their own TAG so
# that its results are kept. merge_filter_memory.py reads the outputs.

runs=$1

# TAG (set by ../exp-scripts/fig_filter_memory.sh) names the workload and output directories
OUTPUT_DIR="output-${TAG}"
RUN_PREFIX="${OUTPUT_DIR}-run"

for i in `seq 1 ${runs}`
do
	# RESUME=1 continues with the workloads of the run that was stopped
	if [ "${RESUME:-0}" != "1" ]; then
		echo "[Filter Memory] ⏳ Preparing point query workloads for Run ${i}..."
		cd ../workload_generator_scripts/
		../workload_generator_scripts/filter_fp_workload.sh
		cd -
	fi
	./exp_cache_miss.sh || exit 1
	mkdir -p "${RUN_PREFIX}${i}"
	mv ${OUTPUT_DIR}/*.txt ${RUN_PREFIX}${i}/
done
