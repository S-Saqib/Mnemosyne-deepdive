#!/bin/bash
# Write-heavy mix (E&A paper): after loading the keys of the block cache miss experiment,
# 2M operations that interleave inserts of new keys with zero-result lookups (uniform, or
# normal with sigma 5), with 50% or 80% writes; compactions rebuild filters during the
# lookups, the design point of Mnemosyne+. Monkey is sized for the final number of keys
# (not the load phase only). 2X memory (of RocksDB after the load), all methods.
# Outputs: output-write-mix-run1/; workloads: ../workload_generator_scripts/write_mix/
set -e
ulimit -n 65535
E=1024; B=4; M=1048576; F=1048576; T=10
OUTPUT_DIR="output-write-mix-run1"
DB_HOME="${RAMFS_DB_HOME:-/dev/shm/write_mix_db}"
SST_DUMP="../skew-aware-rocksdb-8.9.1/sst_dump"
EBF_FLAGS="--ebf --ebf_seg_size 262144 --ebf_units 6 --ebf_lifetime 10000 --ebf_seg_meta_bytes 520"
SHAMBA_FLAGS="--shamba --shamba_modules 2 --shamba_skip P --shamba_th1 0.01 --shamba_th2 0.02"
COMMON="-T ${T} -E ${E} -B ${B} -M ${M} -F ${F} --BCHPR 0.9 --bcc_meta_ratio 2 --sst_dump_path ${SST_DUMP} --no_pin --no_compression --dd -p ${DB_HOME} -V 1 --monkey ${EBF_FLAGS} ${SHAMBA_FLAGS}"
INGEST="../workload_generator_scripts/filter_fp_cache-miss/ingestion_workload.txt"
WD="../workload_generator_scripts/write_mix"
mkdir -p "${OUTPUT_DIR}" "${WD}"
for W in ${WRITE_LIST:-50 80}; do
for D in ${DIST_LIST:-uniform normal}; do
	[ -s "${WD}/W${W}_${D}.txt" ] || python3 ../workload_generator_scripts/write_mix_gen.py "${WD}/W${W}_${D}.txt" 2000000 "0.${W}" "${D}"
done; done
for bpk in ${BPK_LIST:-6 12}; do
for W in ${WRITE_LIST:-50 80}; do
for D in ${DIST_LIST:-uniform normal}; do
	OUT="${OUTPUT_DIR}/bpk${bpk}_W${W}_D${D}-output.txt"
	if [ -f "${OUT}" ] && grep -q "Average stats" "${OUT}"; then continue; fi
	echo "$(date) ${OUT}"
	./query_lat_exp ${COMMON} -b ${bpk} --iwp ${INGEST} --qwp ${WD}/W${W}_${D}.txt --run-stats-op "${OUT}"
done; done; done
echo "write mix finished"
