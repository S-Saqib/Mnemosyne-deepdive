#!/bin/bash
# Block cache misses (data, index and filter blocks) of RocksDB, Monkey (bottom-up
# and top-down), Mnemosyne, Mnemosyne+, ElasticBF and SHaMBa for each block cache
# size, on the point lookups of exp_cache_miss.sh at one bits-per-key and one
# proportion of zero-result lookups. X is the index and filter size of vanilla
# RocksDB at that bits-per-key after the load phase, measured with sst_dump, and a
# method's block cache is Y x X, less what it keeps in memory outside the block
# cache (see exp_cache_miss.sh). A method whose memory outside the block cache
# exceeds Y x X (ElasticBF at Y=0.5) gets an empty block cache and exceeds Y x X.

set -e

E=1024
# 4 KB data blocks
B=4
# 1 MB memtable and SST files, unless FILE_SIZE (bytes) is set
M="${FILE_SIZE:-1048576}"
F="${FILE_SIZE:-1048576}"
T=10
bpk_list=("${BPK:-12}")
# proportion of zero-result lookups; must be in Z_LIST of
# ../workload_generator_scripts/filter_fp_workload.sh
Z_list=("${Z:-0.6}")
# block cache = Y x index and filter size of vanilla RocksDB at the same
# bits-per-key, with this proportion reserved for the (high priority) index and
# filter blocks
read -r -a Y_list <<< "${Y_LIST:-0.5 2 8 32 128 512}"
BCHPR="${BCHPR:-0.9}"
# RAM-backed (tmpfs) directory; every method adds a suffix to it
DB_HOME="${RAMFS_DB_HOME:-/dev/shm/cache_size_db}"
# the workloads of the block cache miss experiment by default, so that Y=2 can be
# compared with its run at the same bits-per-key and zero-result lookups
WORKLOAD_TAG="${WORKLOAD_TAG:-cache-miss}"
WORKLOAD_HOME="../workload_generator_scripts/filter_fp_${WORKLOAD_TAG}"
# TAG (set by ../exp-scripts/fig_cache_size.sh) names the output directory
OUTPUT_DIR="output-${TAG}"
QUERY_LAT_EXP="${QUERY_LAT_EXP:-./query_lat_exp}"
SST_DUMP="${SST_DUMP:-../skew-aware-rocksdb-8.9.1/sst_dump}"
# ElasticBF knobs (see ../ELASTICBF.md): 256 KB segments keep 4 segments per
# 1 MB file, as in Figure 12
EBF_SEG_SIZE="${EBF_SEG_SIZE:-262144}"
EBF_UNITS="${EBF_UNITS:-6}"
EBF_LIFETIME="${EBF_LIFETIME:-10000}"
# memory of one segment outside the unit budget, 2 x 64 B keys included (see the
# structures of ../skew-aware-rocksdb-8.9.1/table/block_based/elastic_bf.h)
EBF_SEG_META_BYTES="${EBF_SEG_META_BYTES:-520}"
EBF_FLAGS="--ebf --ebf_seg_size ${EBF_SEG_SIZE} --ebf_units ${EBF_UNITS} --ebf_lifetime ${EBF_LIFETIME} --ebf_seg_meta_bytes ${EBF_SEG_META_BYTES}"
# SHaMBa knobs (see ../SHAMBA.md). SHAMBA_SKIP is none, P or F.
SHAMBA_MODULES="${SHAMBA_MODULES:-2}"
SHAMBA_SKIP="${SHAMBA_SKIP:-P}"
SHAMBA_TH1="${SHAMBA_TH1:-0.01}"
SHAMBA_TH2="${SHAMBA_TH2:-0.02}"
SHAMBA_FLAGS="--shamba --shamba_modules ${SHAMBA_MODULES} --shamba_skip ${SHAMBA_SKIP} --shamba_th1 ${SHAMBA_TH1} --shamba_th2 ${SHAMBA_TH2}"
# no --dr/--dw: direct I/O is disabled (tmpfs does not support it)
COMMON_FLAGS="-T ${T} -E ${E} -B ${B} -M ${M} -F ${F} --BCHPR ${BCHPR} --sst_dump_path ${SST_DUMP} --no_pin --no_compression --dd -p ${DB_HOME} -V 1 --monkey --monkey_load_only ${EBF_FLAGS} ${SHAMBA_FLAGS}"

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
	rm -rf "${DB_HOME}" "${DB_HOME}"-monkey-bottom-up "${DB_HOME}"-monkey-top-down "${DB_HOME}"-mnemosyne \
		"${DB_HOME}"-mnemosyne-plus "${DB_HOME}"-elasticbf "${DB_HOME}"-shamba
}

mkdir -p "${OUTPUT_DIR}"
for bpk in ${bpk_list[@]}
do
	for Z in ${Z_list[@]}
	do
		for Y in ${Y_list[@]}
		do
			OUT="${OUTPUT_DIR}/bpk${bpk}_Z${Z}_Y${Y}-output.txt"
			CMD="${QUERY_LAT_EXP} ${COMMON_FLAGS} --bcc_meta_ratio ${Y} -b ${bpk} --iwp ${WORKLOAD_HOME}/ingestion_workload.txt --qwp ${WORKLOAD_HOME}/Z${Z}_query_workload.txt"
			echo "${CMD}"
			run_cell "${OUT}" 0 ${CMD}
			clean_db
		done
	done
done
