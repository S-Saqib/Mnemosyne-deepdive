#!/bin/bash
# Runs the jobs of one lane in order and records every job in run_log.tsv.
#   ./lane.sh <lanes/NAME.jobs>
# Each line of the jobs file is "<job id><TAB><command>"; the command runs in exp-scripts/
# (bash -c), with its output in ../run_<job id>.out at the repository root. Lines starting
# with # are skipped. The lane waits for more lines until the file has a line "END", so
# jobs can be appended while it runs. A failed job is recorded and the lane continues.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "${HERE}/../.." && pwd)"
JOBS="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
LANE="$(basename "$1" .jobs)"
LOG="${HERE}/run_log.tsv"
[ -f "${LOG}" ] || printf "job\tlane\tstart\tend\texit\tcommand\tlog\n" > "${LOG}"
n=0
while true; do
	n=$((n + 1))
	while true; do
		line="$(sed -n "${n}p" "${JOBS}")"
		if [ -n "${line}" ]; then break; fi
		if grep -qx "END" "${JOBS}"; then exit 0; fi
		sleep 60
	done
	[ "${line}" = "END" ] && exit 0
	case "${line}" in \#*) continue ;; esac
	id="${line%%$'\t'*}"
	cmd="${line#*$'\t'}"
	out="${ROOT}/run_${id}.out"
	start="$(date -u '+%Y-%m-%d %H:%M:%S')"
	echo "$(date -u) [${LANE}] start ${id}: ${cmd}"
	(cd "${ROOT}/exp-scripts" && bash -c "${cmd}") > "${out}" 2>&1
	status=$?
	end="$(date -u '+%Y-%m-%d %H:%M:%S')"
	printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\n" "${id}" "${LANE}" "${start}" "${end}" "${status}" "${cmd}" "run_${id}.out" >> "${LOG}"
	echo "$(date -u) [${LANE}] end ${id}: exit ${status}"
done
