#!/bin/bash

runs=$1

# TAG (set by ../exp-scripts/fig_block_size.sh) names the output directory
OUTPUT_DIR="output-${TAG}"
RUN_PREFIX="${OUTPUT_DIR}-run"
WORKLOAD_TAG="${WORKLOAD_TAG:-cache-miss}"

for i in `seq 1 ${runs}`
do
	# the workloads of the block cache miss experiments are kept, unless absent
	if [ ! -f "../workload_generator_scripts/filter_fp_${WORKLOAD_TAG}/ingestion_workload.txt" ]; then
		echo "[Block Size] ⏳ Preparing workloads for Run ${i}..."
		cd ../workload_generator_scripts/
		TAG=${WORKLOAD_TAG} ../workload_generator_scripts/filter_fp_workload.sh
		cd -
	fi
	./exp_block_size.sh || exit 1
	mkdir -p "${RUN_PREFIX}${i}"
	mv ${OUTPUT_DIR}/*.txt ${RUN_PREFIX}${i}/
done
mkdir -p "agg_output/"
python3 merge_block_size.py ${runs} agg_output/${BLOCK_SIZE_CSV:-block_size.csv} ${RUN_PREFIX}
