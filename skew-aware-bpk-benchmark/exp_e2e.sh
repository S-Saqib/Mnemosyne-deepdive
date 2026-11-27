#!/bin/bash
# End-to-end lookup latency on an SSD (E&A paper): the default experiment (2M keys, 1 MB
# files, 2X memory, uniform lookups) with the databases on an SSD and direct reads and
# writes, so that every block cache miss is a device read, at 6, 12 and 18 bits-per-key and
# 0, 60 and 100% zero-result lookups, all methods. Must run alone on the machine.
# Outputs: output-e2e-run1/
set -e
ulimit -n 65535
E=1024; B=4; M=1048576; F=1048576; T=10
OUTPUT_DIR="output-e2e-run1"
DB_HOME="${SSD_DB_HOME:-/home/cc/e2e_ssd/db}"
SST_DUMP="../skew-aware-rocksdb-8.9.1/sst_dump"
EBF_FLAGS="--ebf --ebf_seg_size 262144 --ebf_units 6 --ebf_lifetime 10000 --ebf_seg_meta_bytes 520"
SHAMBA_FLAGS="--shamba --shamba_modules 2 --shamba_skip P --shamba_th1 0.01 --shamba_th2 0.02"
COMMON="-T ${T} -E ${E} -B ${B} -M ${M} -F ${F} --BCHPR 0.9 --bcc_meta_ratio 2 --sst_dump_path ${SST_DUMP} --no_pin --no_compression --dd --dr --dw -p ${DB_HOME} -V 1 --monkey --monkey_load_only ${EBF_FLAGS} ${SHAMBA_FLAGS}"
W="../workload_generator_scripts/filter_fp_cache-miss"
mkdir -p "${OUTPUT_DIR}" "$(dirname "${DB_HOME}")"
for bpk in ${BPK_LIST:-6 12 18}; do
for Z in ${Z_LIST:-0.0 0.6 1.0}; do
	OUT="${OUTPUT_DIR}/bpk${bpk}_Z${Z}-output.txt"
	if [ -f "${OUT}" ] && grep -q "Average stats" "${OUT}"; then continue; fi
	echo "$(date) ${OUT}"
	./query_lat_exp ${COMMON} -b ${bpk} --iwp ${W}/ingestion_workload.txt --qwp ${W}/Z${Z}_query_workload.txt --run-stats-op "${OUT}"
done; done
rm -rf "$(dirname "${DB_HOME}")"
echo "e2e finished"
