#!/bin/bash
# Runs every experiment that sizes the block cache from the metadata of vanilla
# RocksDB, at full scale, with one log each in this directory:
#   fig_filter_memory.sh (range mix, read:write mix, point query types)
#   fig_cache_miss.sh, then fig_workload_miss.sh
#   fig_filter_fp.sh for uniform, normal NDEV=1 and normal NDEV=5, on disk
# A database set takes about 16 GB of /dev/shm, so that fig_workload_miss.sh (3
# sets) waits for fig_cache_miss.sh and the point query types of
# fig_filter_memory.sh (1 set each) to finish.
# RESUME=1 continues a run that was stopped, with the same workloads: what has
# finished is kept (see skew-aware-bpk-benchmark/exp_resume_lib.sh).
# Start it in tmux, not from a session of Claude or of an editor, so that it does
# not stop with them.

ulimit -n 65535
cd "$(dirname "$0")/exp-scripts" || exit 1
ROOT=..
FP_DB_PREFIX="${FP_DB_PREFIX:-/home/cc/db_working_home_fp}"

echo "$(date) building"
(cd ../K-V-Workload-Generator && make load_gen) || exit 1
(cd ../skew-aware-rocksdb-8.9.1 && make -j$(nproc) static_lib && make -j$(nproc) DEBUG_LEVEL=0 LIB_MODE=static sst_dump) || exit 1
(cd ../skew-aware-bpk-benchmark && make -j$(nproc) query_lat_exp) || exit 1
export SKIP_BUILD=1

PIDS=()
NAMES=()
start() {
	local name=$1
	shift
	"$@" > "${ROOT}/run_${name}.out" 2>&1 &
	PIDS+=($!)
	NAMES+=("${name}")
	echo "$(date) started ${name}"
}

start filter_memory ./fig_filter_memory.sh
start cache_miss ./fig_cache_miss.sh
CACHE_MISS_PID=$!
start filter_fp_uniform env FAST_DB_HOME=${FP_DB_PREFIX}_uniform ./fig_filter_fp.sh
start filter_fp_normal_sigma1.0 env DIST=1 NDEV=1.0 FAST_DB_HOME=${FP_DB_PREFIX}_sigma1 ./fig_filter_fp.sh
start filter_fp_normal_sigma5.0 env DIST=1 NDEV=5.0 FAST_DB_HOME=${FP_DB_PREFIX}_sigma5 ./fig_filter_fp.sh

# let the point query types start before looking for them
sleep 60
wait ${CACHE_MISS_PID}
CACHE_MISS_STATUS=$?
while pgrep -f main_filter_memory_point.sh > /dev/null
do
	sleep 30
done
start workload_miss ./fig_workload_miss.sh

STATUS=0
for idx in "${!PIDS[@]}"
do
	if [ "${PIDS[$idx]}" = "${CACHE_MISS_PID}" ]; then
		code=${CACHE_MISS_STATUS}
	else
		wait "${PIDS[$idx]}"
		code=$?
	fi
	echo "$(date) ${NAMES[$idx]} exit=${code}"
	[ ${code} -eq 0 ] || STATUS=1
done
rm -rf ${FP_DB_PREFIX}_uniform* ${FP_DB_PREFIX}_sigma1* ${FP_DB_PREFIX}_sigma5*
echo "$(date) all done, status=${STATUS}"
exit ${STATUS}
