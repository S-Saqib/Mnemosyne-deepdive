#!/bin/bash
# The block cache size and SST file size experiments at a larger scale:
#   30M unique random keys (64 B keys, 960 B values, about 30 GB) and 10M point lookups
#   with 60% zero-result lookups, 12 bits-per-key, all methods, databases on /dev/shm.
# File sizes are scaled by 16 with the data, so that the trees keep about the same
# number of files as in ./fig_cache_size.sh and ./fig_sst_size.sh (2 GB):
#   cache size: 16 MB memtable and SST files (1 MB at 2 GB), block cache Y x X with
#               Y = 0.5, 2, 8, 32, 128 and 512
#   SST size:   1 MB, 4 MB, 16 MB, 64 MB, 256 MB and 1 GB (64 KB to 64 MB at 2 GB),
#               block cache 1.25 x X
#   ElasticBF:  4 MB segments (256 KB at 2 GB), 6 units, lifeTime 10000
# Everything else is as in the 2 GB experiments. Jobs run one after the other (two
# 30 GB databases can be in /dev/shm at a time), in the order of JOBS.
#
# Usage: ./fig_scale30g.sh            run every job not finished yet (RESUME=1)
#        JOBS="cache-uniform sst-uniform" ./fig_scale30g.sh
#        PLOT_ONLY=1 ./fig_scale30g.sh  only merge and plot what exists
# Jobs: cache-uniform sst-uniform cache-normal5 sst-normal5 cache-normal1
# Outputs: ../skew-aware-bpk-benchmark/output-<cache|sst>-size-30GB[-normal-sigma<N>]-run1/
# CSVs:    ../skew-aware-bpk-benchmark/agg_output/<cache|sst>_size-30GB[_normal-sigma<N>].csv
# Figures: ../exp-figures/Fig<CacheSize|SstSize>-30GB[-normal-sigma<N>]-bpk12.pdf
# Workloads: ../workload_generator_scripts/filter_fp_scale30g[-normal-sigma<N>]/
#   (the normal ones link to the uniform ingestion workload)

set -e
ulimit -n 1048576

I="${I:-30000000}"
Q="${Q:-10000000}"
E=1024
L=0.0625
BPK=12
Z=0.6
JOBS="${JOBS:-cache-uniform sst-uniform cache-normal5 sst-normal5 cache-normal1}"
SCALE_TAG="${SCALE_TAG:-30GB}"
CACHE_FILE_SIZE=16777216
SST_F_LIST="${SST_F_LIST:-1048576 4194304 16777216 67108864 268435456 1073741824}"
SEG_SIZE=4194304

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "${HERE}/.." && pwd)"
BENCH="${ROOT}/skew-aware-bpk-benchmark"
WGS="${ROOT}/workload_generator_scripts"
LG="${ROOT}/K-V-Workload-Generator/load_gen"
UNI_WD="${WGS}/filter_fp_${WORKLOAD_NAME:-scale30g}"
FIG_DIR="${FIG_DIR:-${ROOT}/exp-figures}"
DB_HOME="${DB_HOME:-/dev/shm/scale30g_db}"

log() { echo "$(date -u '+%F %T') [scale30g] $*" >&2; }

# a job is done when its run directory has its 6 finished cells
job_done() {
	[ "$(grep -l 'Average stats' "${BENCH}/output-$1-run1/"*-output.txt 2>/dev/null | wc -l)" -ge 6 ]
}

build() {
	(cd "${ROOT}/K-V-Workload-Generator" && make load_gen)
	(cd "${ROOT}/skew-aware-rocksdb-8.9.1" && make -j"$(nproc)" static_lib \
		&& make -j"$(nproc)" DEBUG_LEVEL=0 LIB_MODE=static sst_dump)
	(cd "${BENCH}" && make -j"$(nproc)" query_lat_exp)
}

# workloads: <dist> is uniform, normal1 or normal5
make_workload() {
	local dist=$1 wd flags ndev
	case "${dist}" in
		uniform) wd="${UNI_WD}"; flags="--ED 0 --ZD 0" ;;
		normal1) ndev=1.0 ;;
		normal5) ndev=5.0 ;;
	esac
	if [ -n "${ndev:-}" ]; then
		wd="${UNI_WD}-normal-sigma${ndev}"
		flags="--ED 1 --ZD 1 --ED_NDEV ${ndev} --ZD_NDEV ${ndev}"
	fi
	mkdir -p "${wd}"
	if [ ! -s "${UNI_WD}/ingestion_workload.txt" ]; then
		log "generating ${I} keys in ${UNI_WD}"
		(cd "${UNI_WD}" && { "${LG}" -I"${I}" -E${E} -L ${L} > /dev/null || true; } && mv workload.txt ingestion_workload.txt)
	fi
	if [ "${wd}" != "${UNI_WD}" ] && [ ! -e "${wd}/ingestion_workload.txt" ]; then
		ln -s "${UNI_WD}/ingestion_workload.txt" "${wd}/ingestion_workload.txt"
	fi
	if [ ! -s "${wd}/Z${Z}_query_workload.txt" ]; then
		log "generating ${Q} lookups (${dist}) in ${wd}"
		(cd "${wd}" && ln -sf ingestion_workload.txt workload.txt \
			&& { "${LG}" -L${L} -E${E} -Q"${Q}" -Z ${Z} ${flags} --PL --OP Z${Z}.tmp > /dev/null || true; } \
			&& mv Z${Z}.tmp Z${Z}_query_workload.txt && rm -f workload.txt)
	fi
	local n
	n=$(wc -l < "${wd}/Z${Z}_query_workload.txt")
	if [ "${n}" -lt "${Q}" ]; then
		log "${wd}/Z${Z}_query_workload.txt has ${n} lines, fewer than ${Q}"
		return 1
	fi
	echo "${wd}"
}

dist_of() { echo "${1#*-}"; }
dist_tag() {
	case "$1" in
		uniform) echo "" ;;
		normal1) echo "-normal-sigma1.0" ;;
		normal5) echo "-normal-sigma5.0" ;;
	esac
}
dist_title() {
	case "$1" in
		uniform) echo ", uniform lookups" ;;
		normal1) echo ", normal lookups (SDEV 1.0)" ;;
		normal5) echo ", normal lookups (SDEV 5.0)" ;;
	esac
}

run_job() {
	local job=$1 kind dist dtag wd
	kind="${job%%-*}"
	dist=$(dist_of "${job}")
	dtag=$(dist_tag "${dist}")
	local csv_dtag="${dtag/-normal/_normal}"
	local title="${BPK} bits-per-key, 60\\% zero-result lookups, ${SIZE_TITLE:-30 GB, 10M lookups}$(dist_title "${dist}")"
	if [ "${PLOT_ONLY:-0}" != "1" ]; then
		wd=$(make_workload "${dist}")
	fi
	case "${kind}" in
		cache)
			local tag="cache-size-${SCALE_TAG}${dtag}" csv="cache_size-${SCALE_TAG}${csv_dtag}.csv"
			if job_done "${tag}"; then
				log "job ${job} already finished, replotting only"
				(cd "${BENCH}" && python3 merge_cache_size.py 1 "agg_output/${csv}" "output-${tag}-run")
			elif [ "${PLOT_ONLY:-0}" != "1" ]; then
				log "job ${job}: ${tag}"
				(cd "${BENCH}" && RESUME=1 TAG="${tag}" WORKLOAD_TAG="$(basename "${wd}" | sed 's/^filter_fp_//')" \
					CACHE_SIZE_CSV="${csv}" FILE_SIZE=${CACHE_FILE_SIZE} EBF_SEG_SIZE=${SEG_SIZE} \
					BPK=${BPK} Z=${Z} RAMFS_DB_HOME="${DB_HOME}" ./main_cache_size.sh 1)
			else
				(cd "${BENCH}" && python3 merge_cache_size.py 1 "agg_output/${csv}" "output-${tag}-run")
			fi
			(cd "${ROOT}/plot_scripts" && python3 cache-size-plot.py --path="../skew-aware-bpk-benchmark/agg_output/${csv}" \
				--bpk=${BPK} --zero_pct=60 --name="${FIG_DIR}/FigCacheSize-${SCALE_TAG}${dtag}-bpk${BPK}.pdf" \
				--title="${title}, 16 MB files")
			;;
		sst)
			local tag="sst-size-${SCALE_TAG}${dtag}" csv="sst_size-${SCALE_TAG}${csv_dtag}.csv"
			if job_done "${tag}"; then
				log "job ${job} already finished, replotting only"
				(cd "${BENCH}" && python3 merge_sst_size.py 1 "agg_output/${csv}" "output-${tag}-run")
			elif [ "${PLOT_ONLY:-0}" != "1" ]; then
				log "job ${job}: ${tag}"
				(cd "${BENCH}" && RESUME=1 TAG="${tag}" WORKLOAD_TAG="$(basename "${wd}" | sed 's/^filter_fp_//')" \
					SST_SIZE_CSV="${csv}" F_LIST="${SST_F_LIST}" EBF_SEG_SIZE=${SEG_SIZE} \
					BPK=${BPK} Z=${Z} RAMFS_DB_HOME="${DB_HOME}" ./main_sst_size.sh 1)
			else
				(cd "${BENCH}" && python3 merge_sst_size.py 1 "agg_output/${csv}" "output-${tag}-run")
			fi
			(cd "${ROOT}/plot_scripts" && python3 sst-size-plot.py --path="../skew-aware-bpk-benchmark/agg_output/${csv}" \
				--bpk=${BPK} --zero_pct=60 --name="${FIG_DIR}/FigSstSize-${SCALE_TAG}${dtag}-bpk${BPK}.pdf" \
				--title="${title}, block cache 1.25X")
			;;
		*) echo "unknown job ${job}"; exit 1 ;;
	esac
	log "job ${job} finished"
}

if [ "${PLOT_ONLY:-0}" != "1" ] && [ "${SKIP_BUILD:-0}" != "1" ]; then
	build
fi
for job in ${JOBS}; do
	run_job "${job}"
done
log "all jobs finished: ${JOBS}"
