#!/bin/bash
# Sourced by exp_cache_miss.sh, exp_range_mix.sh, exp_rw_mix.sh and exp_filter_fp.sh.
# run_cell runs one combination of an experiment. With RESUME=1 it keeps what a
# previous run has finished, so that a run that was stopped can continue:
#   finished, without misses from RocksDB's LOG:     all the methods run
#   finished, with Monkey sized from the load phase: nothing to do
#   finished, with Monkey from before that fix:      only Monkey runs, with the
#     block cache of that run, and replaces the lines of Monkey in its output
#   anything else (not finished, or force=1):        all the methods run
# Without RESUME, all the methods always run.

MONKEY_MARKER="Monkey levels from the load phase keys"
ROCKSDB_LOG_MARKER="rocksdb log stats ("

cell_finished() {
	[ -f "$1" ] && grep -q 'Average stats' "$1"
}

# run_cell <output file> <force: 0 or 1> <query_lat_exp command without --run-stats-op>
run_cell() {
	local out=$1 force=$2
	shift 2
	if [ "${RESUME:-0}" = "1" ] && [ "${force}" != "1" ] && cell_finished "${out}" && grep -q "${ROCKSDB_LOG_MARKER}" "${out}"; then
		if grep -q "${MONKEY_MARKER}" "${out}"; then
			echo "[resume] already finished: ${out}"
			return 0
		fi
		local metadata_bytes
		metadata_bytes=$(sed -n 's/^index and filter size of RocksDB by sst_dump (bytes): //p' "${out}" | head -n 1)
		if [ -z "${metadata_bytes}" ]; then
			echo "[resume] no index and filter size of RocksDB in ${out}"
			return 1
		fi
		local rerun="${out%.txt}.monkey-rerun"
		echo "[resume] only Monkey: ${out}"
		"$@" --only_monkey --bcc_meta_bytes "${metadata_bytes}" --run-stats-op "${rerun}"
		python3 splice_monkey_rerun.py "${out}" "${rerun}"
		rm -f "${rerun}"
		return 0
	fi
	echo "[resume] all the methods: ${out}"
	"$@" --run-stats-op "${out}"
}
