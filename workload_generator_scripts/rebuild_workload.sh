#!/bin/bash
# Workloads of the filter rebuild experiment (E&A paper, ../skew-aware-bpk-benchmark/exp_rebuild.sh):
# the keys of the block cache miss experiment (filter_fp_cache-miss), and for every lookup
# distribution and proportion Z of zero-result lookups, 1M warm-up lookups and 1M measured
# lookups. With the same distribution for both, 2M lookups are drawn and split (load_gen is
# deterministic, so two calls would draw the same lookups); "shifted" draws the warm-up
# around 30% of the key space and the measured lookups around 70% (the other
# distributions are centered on the smallest key, as load_gen does by default).
# Written to rebuild_<name>/{warmup,query}_Z<Z>.txt.
set -e
cd "$(dirname "$0")"
LG="$(pwd)/../K-V-Workload-Generator/load_gen"
BASE="$(pwd)/filter_fp_cache-miss/ingestion_workload.txt"
Q="${Q:-1000000}"
declare -A FLAGS=(
	[uniform]="--ED 0 --ZD 0"
	[normal5]="--ED 1 --ZD 1 --ED_NDEV 5.0 --ZD_NDEV 5.0"
	[zerohot]="--ED 0 --ZD 1 --ZD_NDEV 5.0"
)
SHIFT_WARM="--ED 1 --ZD 1 --ED_NDEV 5.0 --ZD_NDEV 5.0 --ED_NMP 0.3 --ZD_NMP 0.3"
SHIFT_QUERY="--ED 1 --ZD 1 --ED_NDEV 5.0 --ZD_NDEV 5.0 --ED_NMP 0.7 --ZD_NMP 0.7"
gen() {  # gen <out> <flags...>
	local out=$1; shift
	rm -f "${out}"
	"${LG}" -L0.0625 -E1024 "$@" --PL --OP "${out}" > /dev/null || true
	[ -s "${out}" ] || { echo "load_gen $* wrote no ${out}"; exit 1; }
}
for name in uniform normal5 zerohot shifted; do
	mkdir -p "rebuild_${name}"
	cd "rebuild_${name}"
	# a copy: load_gen --PL reads workload.txt, and must not write into the shared file
	[ -f workload.txt ] || cp "${BASE}" workload.txt
	for Z in ${Z_LIST:-0.6 1.0}; do
		if [ "${name}" = "shifted" ]; then
			gen "warmup_Z${Z}.txt" -Q${Q} -Z ${Z} ${SHIFT_WARM}
			gen "query_Z${Z}.txt" -Q${Q} -Z ${Z} ${SHIFT_QUERY}
		else
			gen "all_Z${Z}.txt" -Q$((2 * Q)) -Z ${Z} ${FLAGS[${name}]}
			head -n ${Q} "all_Z${Z}.txt" > "warmup_Z${Z}.txt"
			tail -n +$((Q + 1)) "all_Z${Z}.txt" > "query_Z${Z}.txt"
			rm "all_Z${Z}.txt"
		fi
		echo "rebuild_${name} Z${Z}: $(wc -l < warmup_Z${Z}.txt) warm-up, $(wc -l < query_Z${Z}.txt) measured lookups"
	done
	rm -f workload.txt
	cd ..
done
