#!/bin/bash

runs=$1

# TAG (set by ../exp-scripts/fig_range_mix.sh) names the workload and output directories
OUTPUT_DIR="output-${TAG}"
RUN_PREFIX="${OUTPUT_DIR}-run"

for i in `seq 1 ${runs}`
do
	# RESUME=1 continues with the workloads of the run that was stopped
	if [ "${RESUME:-0}" != "1" ]; then
		echo "[Range Mix] ⏳ Preparing workloads for Run ${i}..."
		cd ../workload_generator_scripts/
		../workload_generator_scripts/range_mix_workload.sh
		cd -
	fi
	./exp_range_mix.sh || exit 1
	mkdir -p "${RUN_PREFIX}${i}"
	mv ${OUTPUT_DIR}/*.txt ${RUN_PREFIX}${i}/
done
mkdir -p "agg_output/"
python3 merge_range_mix.py ${runs} agg_output/range_mix.csv ${RUN_PREFIX}
