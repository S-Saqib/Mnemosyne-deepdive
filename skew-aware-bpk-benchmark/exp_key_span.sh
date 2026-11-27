#!/bin/bash
# Block cache misses (data, index and filter blocks) of RocksDB, Monkey, Mnemosyne,
# Mnemosyne+, ElasticBF and SHaMBa for one key span setting (see
# ../exp-scripts/fig_key_span.sh), for each bits-per-key and proportion of zero-result
# lookups. The levels are loaded directly (query_lat_exp --layout_entries), so every
# method has the same levels with the same keys, and auto compactions are disabled; the
# workload is read-only. Monkey sizes its levels from those levels, so that bottom-up
# and top-down are the same Monkey, which runs once ("monkey").
# Same memory as exp_cache_miss.sh: X is the index and filter size of vanilla RocksDB
# at that bits-per-key after the load, measured with sst_dump, and a method's block
# cache is BCC_META_RATIO x X, less what it keeps in memory outside the block cache.
#
# Environment: SETTING (names the output files), WORKLOAD_HOME (written by
# ../workload_generator_scripts/key_span_workload.py), OUTPUT_DIR, RAMFS_DB_HOME,
# BPK_LIST, Z_LIST.

set -e

E=1024
# 4 KB data blocks
B=4
# 1 MB memtable and SST files
M=1048576
F=1048576
T=10
read -r -a bpk_list <<< "${BPK_LIST:-12 18}"
# must be among the Z of the workload (--Z_list of key_span_workload.py)
read -r -a Z_list <<< "${Z_LIST:-0.0 0.2 0.4 0.6 0.8 1.0}"
BCC_META_RATIO="${BCC_META_RATIO:-2}"
BCHPR="${BCHPR:-0.9}"
DB_HOME="${RAMFS_DB_HOME:-/dev/shm/key_span_${SETTING}_db}"
OUTPUT_DIR="${OUTPUT_DIR:-output-key-span}"
QUERY_LAT_EXP="${QUERY_LAT_EXP:-./query_lat_exp}"
SST_DUMP="${SST_DUMP:-../skew-aware-rocksdb-8.9.1/sst_dump}"
# ElasticBF knobs (see ../ELASTICBF.md), as in exp_cache_miss.sh
EBF_SEG_SIZE="${EBF_SEG_SIZE:-262144}"
EBF_UNITS="${EBF_UNITS:-6}"
EBF_LIFETIME="${EBF_LIFETIME:-10000}"
EBF_SEG_META_BYTES="${EBF_SEG_META_BYTES:-520}"
EBF_FLAGS="--ebf --ebf_seg_size ${EBF_SEG_SIZE} --ebf_units ${EBF_UNITS} --ebf_lifetime ${EBF_LIFETIME} --ebf_seg_meta_bytes ${EBF_SEG_META_BYTES}"
# SHaMBa knobs (see ../SHAMBA.md), as in exp_cache_miss.sh
SHAMBA_MODULES="${SHAMBA_MODULES:-2}"
SHAMBA_SKIP="${SHAMBA_SKIP:-P}"
SHAMBA_TH1="${SHAMBA_TH1:-0.01}"
SHAMBA_TH2="${SHAMBA_TH2:-0.02}"
SHAMBA_FLAGS="--shamba --shamba_modules ${SHAMBA_MODULES} --shamba_skip ${SHAMBA_SKIP} --shamba_th1 ${SHAMBA_TH1} --shamba_th2 ${SHAMBA_TH2}"

if [ -z "${SETTING}" ] || [ -z "${WORKLOAD_HOME}" ]; then
	echo "SETTING and WORKLOAD_HOME must be set (see ./main_key_span.sh)"
	exit 1
fi
if [ ! -f "${WORKLOAD_HOME}/layout_entries.txt" ]; then
	echo "${WORKLOAD_HOME}/layout_entries.txt not found"
	exit 1
fi
LAYOUT_ENTRIES=$(cat "${WORKLOAD_HOME}/layout_entries.txt")
# no --dr/--dw: direct I/O is disabled (tmpfs does not support it)
COMMON_FLAGS="-T ${T} -E ${E} -B ${B} -M ${M} -F ${F} --BCHPR ${BCHPR} --bcc_meta_ratio ${BCC_META_RATIO} --sst_dump_path ${SST_DUMP} --no_pin --no_compression --dd -p ${DB_HOME} -V 1 --monkey --monkey_load_only --layout_entries ${LAYOUT_ENTRIES} ${EBF_FLAGS} ${SHAMBA_FLAGS} ${EXTRA_QLE_FLAGS:-}"

FS_TYPE=$(stat -f -c %T "$(dirname "${DB_HOME}")")
if [ "${FS_TYPE}" != "tmpfs" ] && [ "${FS_TYPE}" != "ramfs" ]; then
	echo "$(dirname "${DB_HOME}") is ${FS_TYPE}, not a RAM file system (set RAMFS_DB_HOME)"
	exit 1
fi
if [ ! -x "${SST_DUMP}" ]; then
	echo "${SST_DUMP} not found (make DEBUG_LEVEL=0 LIB_MODE=static sst_dump in ../skew-aware-rocksdb-8.9.1)"
	exit 1
fi

# RESUME=1 keeps what a previous run has finished (see exp_resume_lib.sh)
source ./exp_resume_lib.sh

clean_db() {
	rm -rf "${DB_HOME}" "${DB_HOME}"-monkey "${DB_HOME}"-mnemosyne "${DB_HOME}"-mnemosyne-plus \
		"${DB_HOME}"-elasticbf "${DB_HOME}"-shamba
}

mkdir -p "${OUTPUT_DIR}"
for bpk in "${bpk_list[@]}"
do
	for Z in "${Z_list[@]}"
	do
		if [ ! -f "${WORKLOAD_HOME}/Z${Z}_query_workload.txt" ]; then
			echo "${WORKLOAD_HOME}/Z${Z}_query_workload.txt not found"
			exit 1
		fi
		OUT="${OUTPUT_DIR}/bpk${bpk}_Z${Z}_S${SETTING}-output.txt"
		CMD="${QUERY_LAT_EXP} ${COMMON_FLAGS} -b ${bpk} --iwp ${WORKLOAD_HOME}/ingestion_workload.txt --qwp ${WORKLOAD_HOME}/Z${Z}_query_workload.txt"
		echo "$(date) ${CMD}"
		run_cell "${OUT}" 0 ${CMD}
		clean_db
	done
done
