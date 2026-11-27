#!/bin/bash
# Block cache misses (data, index and filter blocks) of RocksDB, Monkey (bottom-up
# and top-down), Mnemosyne, Mnemosyne+, ElasticBF and SHaMBa for each data block size
# of the SST files, on point lookups only, at one bits-per-key and one proportion of
# zero-result lookups. Same configuration as exp_sst_size.sh, with the SST files and
# memtable at 1 MB and the block size varied instead.
# X is the index and filter size of vanilla RocksDB after the load phase at that block
# size, measured with sst_dump, and a method's block cache is 1.25 x X, less what it
# keeps in memory outside the block cache (see exp_cache_miss.sh). A method whose
# memory outside the block cache exceeds that gets an empty block cache.

set -e
ulimit -n 65535

E=1024
# 1 MB memtable and SST files
M=1048576
F=1048576
T=10
BPK="${BPK:-12}"
# proportion of zero-result lookups; must be in Z_LIST of
# ../workload_generator_scripts/filter_fp_workload.sh
Z="${Z:-0.6}"
# data block sizes in KB: query_lat_exp's block size is -B entries of -E bytes, and
# an entry is 1 KB
read -r -a B_list <<< "${B_LIST:-4 8 16 32}"
# block cache = this x index and filter size of vanilla RocksDB at the same block
# size, with BCHPR of it reserved for the (high priority) index and filter blocks
BCC_META_RATIO="${BCC_META_RATIO:-1.25}"
BCHPR="${BCHPR:-0.9}"
# TAG (set by ../exp-scripts/fig_block_size.sh) names the output directory
OUTPUT_DIR="${OUTPUT_DIR:-output-${TAG}}"
# RAM-backed (tmpfs) directory, one per TAG so that the distributions can run at the
# same time; every method adds a suffix to it
DB_HOME="${RAMFS_DB_HOME:-/dev/shm/${TAG}_db}"
WORKLOAD_TAG="${WORKLOAD_TAG:-cache-miss}"
WORKLOAD_HOME="${WORKLOAD_HOME:-../workload_generator_scripts/filter_fp_${WORKLOAD_TAG}}"
QUERY_LAT_EXP="${QUERY_LAT_EXP:-./query_lat_exp}"
SST_DUMP="${SST_DUMP:-../skew-aware-rocksdb-8.9.1/sst_dump}"
# ElasticBF knobs (see ../ELASTICBF.md), as in exp_sst_size.sh: 256 KB segments
EBF_SEG_SIZE="${EBF_SEG_SIZE:-262144}"
EBF_UNITS="${EBF_UNITS:-6}"
EBF_LIFETIME="${EBF_LIFETIME:-10000}"
EBF_SEG_META_BYTES="${EBF_SEG_META_BYTES:-520}"
EBF_FLAGS="--ebf --ebf_seg_size ${EBF_SEG_SIZE} --ebf_units ${EBF_UNITS} --ebf_lifetime ${EBF_LIFETIME} --ebf_seg_meta_bytes ${EBF_SEG_META_BYTES}"
# SHaMBa knobs (see ../SHAMBA.md). SHAMBA_SKIP is none, P or F.
SHAMBA_MODULES="${SHAMBA_MODULES:-2}"
SHAMBA_SKIP="${SHAMBA_SKIP:-P}"
SHAMBA_TH1="${SHAMBA_TH1:-0.01}"
SHAMBA_TH2="${SHAMBA_TH2:-0.02}"
SHAMBA_FLAGS="--shamba --shamba_modules ${SHAMBA_MODULES} --shamba_skip ${SHAMBA_SKIP} --shamba_th1 ${SHAMBA_TH1} --shamba_th2 ${SHAMBA_TH2}"
# no --dr/--dw: direct I/O is disabled (tmpfs does not support it)
COMMON_FLAGS="-T ${T} -E ${E} -M ${M} -F ${F} --BCHPR ${BCHPR} --bcc_meta_ratio ${BCC_META_RATIO} --sst_dump_path ${SST_DUMP} --no_pin --no_compression --dd -p ${DB_HOME} -V 1 --monkey --monkey_load_only ${EBF_FLAGS} ${SHAMBA_FLAGS} ${EXTRA_QLE_FLAGS:-}"

FS_TYPE=$(stat -f -c %T "$(dirname "${DB_HOME}")")
if [ "${FS_TYPE}" != "tmpfs" ] && [ "${FS_TYPE}" != "ramfs" ]; then
	echo "$(dirname "${DB_HOME}") is ${FS_TYPE}, not a RAM file system (set RAMFS_DB_HOME)"
	exit 1
fi
if [ ! -x "${SST_DUMP}" ]; then
	echo "${SST_DUMP} not found (make DEBUG_LEVEL=0 LIB_MODE=static sst_dump in ../skew-aware-rocksdb-8.9.1)"
	exit 1
fi
if [ ! -f "${WORKLOAD_HOME}/Z${Z}_query_workload.txt" ]; then
	echo "${WORKLOAD_HOME}/Z${Z}_query_workload.txt not found"
	exit 1
fi

# RESUME=1 keeps what a previous run has finished (see exp_resume_lib.sh)
source ./exp_resume_lib.sh

clean_db() {
	rm -rf "${DB_HOME}" "${DB_HOME}"-monkey-bottom-up "${DB_HOME}"-monkey-top-down "${DB_HOME}"-mnemosyne \
		"${DB_HOME}"-mnemosyne-plus "${DB_HOME}"-elasticbf "${DB_HOME}"-shamba
}

mkdir -p "${OUTPUT_DIR}"
for B in "${B_list[@]}"
do
	OUT="${OUTPUT_DIR}/bpk${BPK}_Z${Z}_B${B}-output.txt"
	CMD="${QUERY_LAT_EXP} ${COMMON_FLAGS} -B ${B} -b ${BPK} --iwp ${WORKLOAD_HOME}/ingestion_workload.txt --qwp ${WORKLOAD_HOME}/Z${Z}_query_workload.txt"
	echo "$(date) ${CMD}"
	run_cell "${OUT}" 0 ${CMD}
	clean_db
done
