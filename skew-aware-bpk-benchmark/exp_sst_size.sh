#!/bin/bash
# Block cache misses (data, index and filter blocks) of RocksDB, Monkey (bottom-up
# and top-down), Mnemosyne, Mnemosyne+, ElasticBF and SHaMBa for each SST file size,
# on point lookups only, at one bits-per-key and one proportion of zero-result
# lookups. The memtable has the size of the SST files, so the capacity of level 1 (T x
# memtable), the number of levels and the Monkey allocation change with it. The
# smallest size is 64 KB because SanitizeOptions in db/column_family.cc raises a smaller
# memtable to 64 KB.
# X is the index and filter size of vanilla RocksDB after the load phase at that SST
# file size, measured with sst_dump, and a method's block cache is 1.25 x X, less what
# it keeps in memory outside the block cache (see exp_cache_miss.sh). A method whose
# memory outside the block cache exceeds that gets an empty block cache.

set -e
# 64 KB SST files give about 30K files, and RocksDB keeps all of them open
ulimit -n 1048576

E=1024
# 4 KB data blocks
B=4
T=10
BPK="${BPK:-12}"
# proportion of zero-result lookups; must be in Z_LIST of
# ../workload_generator_scripts/filter_fp_workload.sh
Z="${Z:-0.6}"
# SST file and memtable sizes: 64 KB, 256 KB, 1 MB, 4 MB, 16 MB and 64 MB
read -r -a F_list <<< "${F_LIST:-65536 262144 1048576 4194304 16777216 67108864}"
# block cache = this x index and filter size of vanilla RocksDB at the same SST file
# size, with BCHPR of it reserved for the (high priority) index and filter blocks
BCC_META_RATIO="${BCC_META_RATIO:-1.25}"
BCHPR="${BCHPR:-0.9}"
# TAG (set by ../exp-scripts/fig_sst_size.sh) names the output directory
OUTPUT_DIR="${OUTPUT_DIR:-output-${TAG}}"
# RAM-backed (tmpfs) directory, one per TAG so that the distributions can run at the
# same time; every method adds a suffix to it
DB_HOME="${RAMFS_DB_HOME:-/dev/shm/${TAG}_db}"
WORKLOAD_TAG="${WORKLOAD_TAG:-cache-miss}"
WORKLOAD_HOME="${WORKLOAD_HOME:-../workload_generator_scripts/filter_fp_${WORKLOAD_TAG}}"
QUERY_LAT_EXP="${QUERY_LAT_EXP:-./query_lat_exp}"
SST_DUMP="${SST_DUMP:-../skew-aware-rocksdb-8.9.1/sst_dump}"
# ElasticBF knobs (see ../ELASTICBF.md). The segment size stays at 256 KB for every
# SST file size, so that a segment covers the same keys; a file smaller than that has
# one segment.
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
COMMON_FLAGS="-T ${T} -E ${E} -B ${B} --BCHPR ${BCHPR} --bcc_meta_ratio ${BCC_META_RATIO} --sst_dump_path ${SST_DUMP} --no_pin --no_compression --dd -p ${DB_HOME} -V 1 --monkey --monkey_load_only ${EBF_FLAGS} ${SHAMBA_FLAGS} ${EXTRA_QLE_FLAGS:-}"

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
for F in "${F_list[@]}"
do
	OUT="${OUTPUT_DIR}/bpk${BPK}_Z${Z}_F${F}-output.txt"
	CMD="${QUERY_LAT_EXP} ${COMMON_FLAGS} -M ${F} -F ${F} -b ${BPK} --iwp ${WORKLOAD_HOME}/ingestion_workload.txt --qwp ${WORKLOAD_HOME}/Z${Z}_query_workload.txt"
	echo "$(date) ${CMD}"
	run_cell "${OUT}" 0 ${CMD}
	clean_db
done
