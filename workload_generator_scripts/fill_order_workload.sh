#!/bin/bash
# Workloads of the fill order experiment (../exp-scripts/fig_fill_order.sh): analogs of
# db_bench's fill benchmarks with ../K-V-Workload-Generator/load_gen, all ending with the
# same I unique keys (64 B keys, 960 B values), and for each proportion of zero-result
# lookups Z, Q point lookups in which existing and zero-result lookups are interleaved
# (existing ones uniform over the keys, zero-result ones from load_gen's pool of keys that
# are not in the database).
#   filluniquerandom  every key inserted once, in random order (load_gen -I)
#   fillseq           the same inserts, sorted by key (load_gen cannot order inserts by
#                     key, so the filluniquerandom file is sorted, bytewise as in RocksDB)
#   fillrandom        random writes that may hit a key already written: load_gen -I with
#                     U overwrites (-U) of keys already inserted, interleaved. In db_bench,
#                     N random writes over N keys leave N(1 - 1/e) unique keys; for I unique
#                     keys that is I/(e - 1) overwrites [def: U = 0.582 x I]
# load_gen does not seed its random numbers, so the same arguments give the same keys:
# filluniquerandom is the workload of the block cache miss experiment
# (filter_fp_cache-miss/, made by ./filter_fp_workload.sh), which is reused when it exists,
# and fillseq and fillrandom have the same keys.
# Written to fill_order_<order>/; fillseq shares the lookup files of filluniquerandom
# (hard links).
set -e
cd "$(dirname "$0")"
I="${I:-2000000}"
Q="${Q:-1000000}"
U="${U:-$(python3 -c "import math; print(round(${I} / (math.e - 1)))")}"
E="1024"
L="0.0625"
# must match Z_LIST of ../skew-aware-bpk-benchmark/exp_fill_order.sh
Z_LIST=(${Z_LIST:-0.0 0.2 0.4 0.6 0.8 1.0})
LOAD_GEN_BIN="$(pwd)/../K-V-Workload-Generator/load_gen"
# load_gen exits with 1 even when it succeeds: check the file it writes instead
# load_gen <output file> <arguments>
load_gen() {
	local out=$1
	shift
	rm -f "${out}"
	"${LOAD_GEN_BIN}" "$@" > /dev/null || true
	[ -s "${out}" ] || { echo "load_gen $* wrote no ${out}"; exit 1; }
}
PREFIX="${PREFIX:-fill_order_}"

queries() {
	# lookups for the keys of workload.txt in the current directory
	for Z in "${Z_LIST[@]}"
	do
		load_gen Z${Z}_query_workload.txt -L${L} -E${E} -Q${Q} -Z ${Z} --ED 0 --ZD 0 --PL --OP Z${Z}_query_workload.txt
	done
}

# filluniquerandom
UNIQ="${PREFIX}filluniquerandom"
mkdir -p "${UNIQ}"
REUSE="filter_fp_cache-miss"
reusable=0
if [ "${I}" = "2000000" ] && [ "${Q}" = "1000000" ] && [ -f "${REUSE}/ingestion_workload.txt" ]; then
	reusable=1
	for Z in "${Z_LIST[@]}"; do [ -f "${REUSE}/Z${Z}_query_workload.txt" ] || reusable=0; done
fi
if [ "${reusable}" = "1" ]; then
	echo "filluniquerandom: hard links to ${REUSE}/"
	ln -f "${REUSE}/ingestion_workload.txt" "${UNIQ}/ingestion_workload.txt"
	for Z in "${Z_LIST[@]}"; do ln -f "${REUSE}/Z${Z}_query_workload.txt" "${UNIQ}/"; done
else
	echo "filluniquerandom: load_gen -I${I}"
	(cd "${UNIQ}" && load_gen workload.txt -I${I} -E${E} -L ${L} && queries && mv workload.txt ingestion_workload.txt)
fi

# fillseq: the same inserts sorted by key, bytewise (LC_ALL=C) as RocksDB's comparator
SEQ="${PREFIX}fillseq"
mkdir -p "${SEQ}"
echo "fillseq: sorting the filluniquerandom inserts"
LC_ALL=C sort -k2,2 -S 4G -T "${SEQ}" "${UNIQ}/ingestion_workload.txt" > "${SEQ}/ingestion_workload.txt"
for Z in "${Z_LIST[@]}"; do ln -f "${UNIQ}/Z${Z}_query_workload.txt" "${SEQ}/"; done

# fillmostlyseq: 90% of the filluniquerandom inserts in key order, the other 10% at random
# positions among them (time-ordered keys with late or random writes)
MSEQ="${PREFIX}fillmostlyseq"
mkdir -p "${MSEQ}"
echo "fillmostlyseq: ${MOSTLY_SEQ_RANDOM:-0.1} of the inserts at random positions"
python3 mostly_seq_fill.py "${UNIQ}/ingestion_workload.txt" "${MSEQ}/ingestion_workload.txt" "${MOSTLY_SEQ_RANDOM:-0.1}"
for Z in "${Z_LIST[@]}"; do ln -f "${UNIQ}/Z${Z}_query_workload.txt" "${MSEQ}/"; done
if [ "${MOSTLY_SEQ_ONLY:-0}" = "1" ]; then exit 0; fi

# fillrandom
RND="${PREFIX}fillrandom"
mkdir -p "${RND}"
echo "fillrandom: load_gen -I${I} -U${U}"
(cd "${RND}" && load_gen workload.txt -I${I} -U${U} -E${E} -L ${L} --UD 0 && queries && mv workload.txt ingestion_workload.txt)

for d in "${UNIQ}" "${SEQ}" "${MSEQ}" "${RND}"; do
	echo "${d}: $(cut -c1 "${d}/ingestion_workload.txt" | sort | uniq -c | tr '\n' ' ')unique keys $(cut -d' ' -f2 "${d}/ingestion_workload.txt" | LC_ALL=C sort -u -S 4G | wc -l)"
done
