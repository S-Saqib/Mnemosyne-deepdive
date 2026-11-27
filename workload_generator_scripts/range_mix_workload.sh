#!/bin/bash
# Workloads of the point and range query mix experiment (../exp-scripts/fig_range_mix.sh):
# I unique random keys to load the database (64 B keys, 960 B values), and for
# each proportion of point queries, Q queries in total in which point lookups
# (uniform, a proportion Z of them zero-result) and range queries are interleaved.
# Every range query starts at a uniformly chosen key and scans RANGE_ENTRIES entries.
I="${I:-2000000}"
Q="${Q:-1000000}"
E="1024"
L="0.0625"
Z="${Z:-0.5}"
RANGE_ENTRIES="${RANGE_ENTRIES:-100}"
WORKLOAD_DIR="${TAG}"
# this list must match point_pct_list in ../skew-aware-bpk-benchmark/exp_range_mix.sh
POINT_PCT_LIST=("0" "20" "40" "60" "80" "100")

# load_gen scans floor(selectivity x I) entries; the half entry absorbs float rounding
Y=$(awk -v e="${RANGE_ENTRIES}" -v i="${I}" 'BEGIN {printf "%.10f", (e + 0.5) / i}')

mkdir -p ${WORKLOAD_DIR}
cd ${WORKLOAD_DIR}
../../K-V-Workload-Generator/load_gen -I${I} -E${E} -L ${L}
for point_pct in ${POINT_PCT_LIST[@]}
do
	point_queries=$((Q * point_pct / 100))
	range_queries=$((Q - point_queries))
	../../K-V-Workload-Generator/load_gen -L${L} -E${E} -Q${point_queries} -S${range_queries} -Y ${Y} -Z ${Z} --ED 0 --ZD 0 --PL --OP P${point_pct}_query_workload.txt
done
mv workload.txt ingestion_workload.txt
