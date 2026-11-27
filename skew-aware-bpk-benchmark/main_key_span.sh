#!/bin/bash
# Key span experiment: for every setting, makes its workload
# (../workload_generator_scripts/key_span_workload.py) and runs exp_key_span.sh. The
# settings run at the same time, with one database directory and one log each
# (../run_key_span_<setting>.out); a set of databases takes about 14 GB of /dev/shm.
#   ./main_key_span.sh <runs>
# Environment: I and Q (keys and lookups, for a small test), SETTINGS (a subset of the
# names below), OUTPUT_PREFIX, LOG_PREFIX, DB_PREFIX, KEY_SPAN_CSV, BCC_META_RATIO,
# KEEP_WORKLOADS=1 (reuses the workloads), RESUME=1 (keeps the workloads and what has
# finished).

runs=$1

# name and span of each level in % of the key space, top (L3) to bottom (L6). The
# levels hold 0.1%, 0.9%, 9% and 90% of the keys, as a 2M-key load with T=10 does.
declare -A SPANS=(
	[grow]="25,50,75,100"
	[shrink]="100,75,50,25"
	[equal]="100,100,100,100"
	[peak]="50,100,100,50"
	[hourglass]="100,50,50,100"
)
read -r -a settings <<< "${SETTINGS:-grow shrink equal peak hourglass}"
FRACTIONS="${FRACTIONS:-0.001,0.009,0.09,0.9}"
I="${I:-2000000}"
Q="${Q:-1000000}"
# the Z of exp_key_span.sh, comma-separated
Z_CSV=$(echo "${Z_LIST:-0.0 0.2 0.4 0.6 0.8 1.0}" | tr ' ' ',')
OUTPUT_PREFIX="${OUTPUT_PREFIX:-output-key-span-}"
WORKLOAD_PREFIX="${WORKLOAD_PREFIX:-../workload_generator_scripts/key_span_}"
LOG_PREFIX="${LOG_PREFIX:-../run_key_span_}"
DB_PREFIX="${DB_PREFIX:-/dev/shm/key_span_}"

run_setting() {
	local setting=$1
	export SETTING="${setting}"
	export WORKLOAD_HOME="${WORKLOAD_PREFIX}${setting}"
	export RAMFS_DB_HOME="${DB_PREFIX}${setting}_db"
	export OUTPUT_DIR="${OUTPUT_PREFIX}${setting}"
	for i in `seq 1 ${runs}`
	do
		# RESUME=1 continues with the workloads of the run that was stopped
		# KEEP_WORKLOADS=1 reuses existing workloads (the generator is deterministic for a
		# run, so they are the ones it would write)
		if { [ "${RESUME:-0}" != "1" ] && [ "${KEEP_WORKLOADS:-0}" != "1" ]; } || [ ! -f "${WORKLOAD_HOME}/layout_entries.txt" ]; then
			echo "[Key Span] ⏳ Preparing the ${setting} workloads for Run ${i}..."
			python3 ../workload_generator_scripts/key_span_workload.py --out_dir "${WORKLOAD_HOME}" \
				--spans "${SPANS[${setting}]}" --fractions "${FRACTIONS}" -I "${I}" -Q "${Q}" \
				--Z_list "${Z_CSV}" --seed "${i}" || exit 1
		fi
		./exp_key_span.sh || exit 1
		mkdir -p "${OUTPUT_DIR}-run${i}"
		mv ${OUTPUT_DIR}/*.txt "${OUTPUT_DIR}-run${i}/"
	done
}

for setting in "${settings[@]}"
do
	if [ -z "${SPANS[${setting}]}" ]; then
		echo "[Key Span] unknown setting: ${setting} (one of ${!SPANS[*]})"
		exit 1
	fi
done

PIDS=()
for setting in "${settings[@]}"
do
	( run_setting "${setting}" ) > "${LOG_PREFIX}${setting}.out" 2>&1 &
	PIDS+=($!)
done

STATUS=0
for idx in "${!PIDS[@]}"
do
	wait "${PIDS[$idx]}" || { echo "[Key Span] ❌ see ${LOG_PREFIX}${settings[$idx]}.out"; STATUS=1; }
done
if [ ${STATUS} -ne 0 ]; then
	exit ${STATUS}
fi

mkdir -p "agg_output/"
python3 merge_key_span.py ${runs} "${KEY_SPAN_CSV:-agg_output/key_span.csv}" "${OUTPUT_PREFIX}"
