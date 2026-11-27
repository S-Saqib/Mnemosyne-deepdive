#!/bin/bash
# Filter rebuild experiment (E&A paper): the design point of workload-aware allocation.
# Every method loads the keys of the block cache miss experiment, runs 1M warm-up lookups
# (not measured), rewrites every level in place so that every filter is rebuilt with what
# the method learned (--rebuild_filters), empties its block cache, and runs 1M measured
# lookups. R0 runs are the control without the rebuild. 2X memory, all methods.
#   BPK_LIST (6 12), Z_LIST (0.6 1.0), WORKLOADS (uniform normal5 zerohot shifted),
#   REBUILD_LIST (1, or "0 1")
# Workloads: ../workload_generator_scripts/rebuild_workload.sh. Outputs: output-rebuild-run1/
set -e
ulimit -n 65535
E=1024; B=4; M=1048576; F=1048576; T=10
OUTPUT_DIR="output-rebuild-run1"
DB_HOME="${RAMFS_DB_HOME:-/dev/shm/rebuild_db}"
SST_DUMP="../skew-aware-rocksdb-8.9.1/sst_dump"
EBF_FLAGS="--ebf --ebf_seg_size 262144 --ebf_units 6 --ebf_lifetime 10000 --ebf_seg_meta_bytes 520"
SHAMBA_FLAGS="--shamba --shamba_modules 2 --shamba_skip P --shamba_th1 0.01 --shamba_th2 0.02"
COMMON="-T ${T} -E ${E} -B ${B} -M ${M} -F ${F} --BCHPR 0.9 --bcc_meta_ratio 2 --sst_dump_path ${SST_DUMP} --no_pin --no_compression --dd -p ${DB_HOME} -V 1 --monkey --monkey_load_only ${EBF_FLAGS} ${SHAMBA_FLAGS}"
INGEST="../workload_generator_scripts/filter_fp_cache-miss/ingestion_workload.txt"
mkdir -p "${OUTPUT_DIR}"
for bpk in ${BPK_LIST:-6 12}; do
for W in ${WORKLOADS:-uniform normal5 zerohot shifted}; do
for Z in ${Z_LIST:-0.6 1.0}; do
for R in ${REBUILD_LIST:-1}; do
	D="../workload_generator_scripts/rebuild_${W}"
	OUT="${OUTPUT_DIR}/bpk${bpk}_Z${Z}_W${W}_R${R}-output.txt"
	if [ -f "${OUT}" ] && grep -q "Average stats" "${OUT}"; then continue; fi
	RB=""; [ "${R}" = "1" ] && RB="--rebuild_filters"
	echo "$(date) ${OUT}"
	./query_lat_exp ${COMMON} -b ${bpk} --iwp ${INGEST} --warmup_qwp ${D}/warmup_Z${Z}.txt --qwp ${D}/query_Z${Z}.txt ${RB} --run-stats-op "${OUT}"
done; done; done; done
echo "rebuild finished"
