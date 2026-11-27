#!/bin/bash
# Sensitivity of ElasticBF (segment size, lifeTime) and SHaMBa (skip policy, thresholds)
# (E&A paper). RocksDB, ElasticBF and SHaMBa only (no Monkey, no Mnemosyne), 2X memory,
# 60% zero-result lookups, at 6 and 12 bits-per-key, uniform and normal (sigma 5) lookups.
# Each run pairs one ElasticBF configuration with one SHaMBa configuration (SHaMBa is not
# run when its list is exhausted). Outputs: output-sensitivity-run1/
set -e
ulimit -n 65535
E=1024; B=4; M=1048576; F=1048576; T=10
OUTPUT_DIR="output-sensitivity-run1"
DB_HOME="${RAMFS_DB_HOME:-/dev/shm/sensitivity_db}"
SST_DUMP="../skew-aware-rocksdb-8.9.1/sst_dump"
COMMON="-T ${T} -E ${E} -B ${B} -M ${M} -F ${F} --BCHPR 0.9 --bcc_meta_ratio 2 --sst_dump_path ${SST_DUMP} --no_pin --no_compression --dd -p ${DB_HOME} -V 1 --skip_mnemosyne"
# ElasticBF: segment size (bytes) and lifeTime (#Gets)
EBF_CFGS=("65536 1000" "65536 10000" "65536 100000" "262144 1000" "262144 10000" "262144 100000" "1048576 1000" "1048576 10000" "1048576 100000")
# SHaMBa: skip policy, th1, th2
SHAMBA_CFGS=("none 0.01 0.02" "P 0.01 0.002" "P 0.01 0.02" "P 0.01 0.2" "F 0.01 0.02" "F 0.1 0.2")
declare -A WORKLOAD=([uniform]=cache-miss [normal5]=normal-sigma5.0)
mkdir -p "${OUTPUT_DIR}"
for bpk in ${BPK_LIST:-6 12}; do
for dist in uniform normal5; do
	W="../workload_generator_scripts/filter_fp_${WORKLOAD[${dist}]}"
	for k in "${!EBF_CFGS[@]}"; do
		read -r seg life <<< "${EBF_CFGS[$k]}"
		FLAGS="--ebf --ebf_seg_size ${seg} --ebf_units 6 --ebf_lifetime ${life} --ebf_seg_meta_bytes 520"
		SH="none-"
		if [ "$k" -lt "${#SHAMBA_CFGS[@]}" ]; then
			read -r skip th1 th2 <<< "${SHAMBA_CFGS[$k]}"
			FLAGS="${FLAGS} --shamba --shamba_modules 2 --shamba_skip ${skip} --shamba_th1 ${th1} --shamba_th2 ${th2}"
			SH="${skip}-${th1}-${th2}"
		fi
		OUT="${OUTPUT_DIR}/bpk${bpk}_D${dist}_E${seg}-${life}_S${SH}-output.txt"
		if [ -f "${OUT}" ] && grep -q "Average stats" "${OUT}"; then continue; fi
		echo "$(date) ${OUT}"
		./query_lat_exp ${COMMON} ${FLAGS} -b ${bpk} --iwp ${W}/ingestion_workload.txt --qwp ${W}/Z0.6_query_workload.txt --run-stats-op "${OUT}"
	done
done
done
echo "sensitivity finished"
