#!/bin/bash
# Scale (E&A paper): the default experiment with 10x the keys (20M, 20 GB) and 10x larger
# memtables and SST files (10 MB), so that the tree has about the same number of files and
# levels, and the same memory rule (2X the index and filter size of RocksDB); 1M uniform
# point lookups with 60% and 100% zero-result lookups, 12 bits-per-key, all methods.
# ElasticBF segments are scaled with the files (2.5 MB, four per file). Each method's
# database is destroyed after its run, so at most two (40 GB) are in /dev/shm at a time.
# Outputs: output-scale-run1/; workloads: ../workload_generator_scripts/scale_20M/
set -e
ulimit -n 65535
E=1024; B=4; M=10485760; F=10485760; T=10
I="${I:-20000000}"
OUTPUT_DIR="output-scale-run1"
DB_HOME="${RAMFS_DB_HOME:-/dev/shm/scale_db}"
SST_DUMP="../skew-aware-rocksdb-8.9.1/sst_dump"
EBF_FLAGS="--ebf --ebf_seg_size 2621440 --ebf_units 6 --ebf_lifetime 10000 --ebf_seg_meta_bytes 520"
SHAMBA_FLAGS="--shamba --shamba_modules 2 --shamba_skip P --shamba_th1 0.01 --shamba_th2 0.02"
COMMON="-T ${T} -E ${E} -B ${B} -M ${M} -F ${F} --BCHPR 0.9 --bcc_meta_ratio 2 --sst_dump_path ${SST_DUMP} --no_pin --no_compression --dd -p ${DB_HOME} -V 1 --monkey --monkey_load_only ${EBF_FLAGS} ${SHAMBA_FLAGS}"
WD="../workload_generator_scripts/scale_$((I / 1000000))M"
LG="$(pwd)/../K-V-Workload-Generator/load_gen"
mkdir -p "${OUTPUT_DIR}" "${WD}"
if [ ! -s "${WD}/Z1.0_query_workload.txt" ]; then
	(cd "${WD}" && { [ -s ingestion_workload.txt ] || { "${LG}" -I${I} -E${E} -L0.0625 > /dev/null || true; mv workload.txt ingestion_workload.txt; }; } \
		&& ln -sf ingestion_workload.txt workload.txt \
		&& for Z in 0.6 1.0; do "${LG}" -L0.0625 -E${E} -Q1000000 -Z ${Z} --ED 0 --ZD 0 --PL --OP Z${Z}_query_workload.txt > /dev/null || true; done \
		&& rm -f workload.txt)
fi
for Z in ${Z_LIST:-0.6 1.0}; do
	OUT="${OUTPUT_DIR}/bpk12_Z${Z}-output.txt"
	if [ -f "${OUT}" ] && grep -q "Average stats" "${OUT}"; then continue; fi
	echo "$(date) ${OUT}"
	./query_lat_exp ${COMMON} -b 12 --iwp ${WD}/ingestion_workload.txt --qwp ${WD}/Z${Z}_query_workload.txt --run-stats-op "${OUT}"
done
echo "scale finished"
