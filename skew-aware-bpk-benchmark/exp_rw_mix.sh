#!/bin/bash
# Block cache misses (data, index and filter blocks), number of SST files and
# index and filter size of RocksDB, Monkey (bottom-up and top-down), Mnemosyne,
# Mnemosyne+, ElasticBF and SHaMBa on a mix of reads (scans, existing and zero-result lookups) and writes,
# for each bits-per-key and proportion of writes. The databases are kept
# on a RAM-backed file system. All the methods get the same memory at a given
# bits-per-key: X is the index and filter size of vanilla RocksDB at that
# bits-per-key after the load phase, measured with sst_dump, and a method's block
# cache is BCC_META_RATIO x X, less what it keeps in memory outside the block cache:
#   Mnemosyne+: its per-file point read windows (estimated in query_lat_exp.cc)
#   ElasticBF:  its filter units (the budget of bits-per-key x keys) and its
#               segment metadata (EBF_SEG_META_BYTES per segment)
# The other methods keep their filters in the block cache and nothing else of
# note outside it.

set -e

E=1024
# 4 KB data blocks
B=4
# 1 MB memtable and SST files
M=1048576
F=1048576
T=10
bpk_list=("6" "12" "18")
# this list must match WRITE_PCT_LIST in ../workload_generator_scripts/rw_mix_workload.sh
write_pct_list=("0" "20" "40" "60" "80" "100")
# with RESUME=1, the write percentages whose runs from before the memory was
# measured after compactions are run again with all the methods
RW_SETTLE_WRITE_PCTS="${RW_SETTLE_WRITE_PCTS:-100}"
# block cache = BCC_META_RATIO x index and filter size of vanilla RocksDB at the
# same bits-per-key, with this proportion reserved for the (high priority) index
# and filter blocks
BCC_META_RATIO="${BCC_META_RATIO:-2}"
BCHPR="${BCHPR:-0.9}"
# RAM-backed (tmpfs) directory; every method adds a suffix to it
DB_HOME="${RAMFS_DB_HOME:-/dev/shm/rw_mix_db}"
# TAG (set by ../exp-scripts/fig_rw_mix.sh) names the workload and output directories
WORKLOAD_HOME="../workload_generator_scripts/${TAG}"
OUTPUT_DIR="output-${TAG}"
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
COMMON_FLAGS="-T ${T} -E ${E} -B ${B} -M ${M} -F ${F} --BCHPR ${BCHPR} --bcc_meta_ratio ${BCC_META_RATIO} --sst_dump_path ${SST_DUMP} --no_pin --no_compression --dd -p ${DB_HOME} -V 1 --monkey --monkey_load_only ${EBF_FLAGS} ${SHAMBA_FLAGS} ${EXTRA_QLE_FLAGS:-}"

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
	for write_pct in ${write_pct_list[@]}
	do
		OUT="${OUTPUT_DIR}/bpk${bpk}_W${write_pct}-output.txt"
		# the memory of these workloads is measured after their compactions, so a
		# finished run from before that needs all its methods again
		FORCE=0
		if [[ " ${RW_SETTLE_WRITE_PCTS} " == *" ${write_pct} "* ]] && cell_finished "${OUT}" && ! grep -q 'compactions settled (rocksdb)' "${OUT}"; then
			FORCE=1
		fi
		CMD="./query_lat_exp ${COMMON_FLAGS} -b ${bpk} --iwp ${WORKLOAD_HOME}/ingestion_workload.txt --qwp ${WORKLOAD_HOME}/W${write_pct}_query_workload.txt"
		echo "${CMD}"
		run_cell "${OUT}" ${FORCE} ${CMD}
		clean_db
	done
done
