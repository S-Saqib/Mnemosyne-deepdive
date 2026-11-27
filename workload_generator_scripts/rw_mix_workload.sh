#!/bin/bash
# Workloads of the read and write mix experiment (../exp-scripts/fig_rw_mix.sh):
# I unique random keys to load the database (64 B keys, 960 B values), and for
# each proportion of writes, Q operations in total in which inserts of new keys
# (uniform) and reads are interleaved. A third of the reads are scans of
# RANGE_ENTRIES entries, a third existing lookups and a third zero-result lookups,
# all from a normal distribution centred on the middle of the keys, with a standard
# deviation of about NDEV/62 of them (see rw_mix_gen.py).
I="${I:-2000000}"
Q="${Q:-1000000}"
E="1024"
L="0.0625"
NDEV="${NDEV:-1.0}"
RANGE_ENTRIES="${RANGE_ENTRIES:-100}"
WORKLOAD_DIR="${TAG}"
# this list must match write_pct_list in ../skew-aware-bpk-benchmark/exp_rw_mix.sh
WRITE_PCT_LIST=("0" "20" "40" "60" "80" "100")

mkdir -p ${WORKLOAD_DIR}
cd ${WORKLOAD_DIR}
../../K-V-Workload-Generator/load_gen -I${I} -E${E} -L ${L}
mv workload.txt ingestion_workload.txt
for write_pct in ${WRITE_PCT_LIST[@]}
do
	python3 ../rw_mix_gen.py ingestion_workload.txt W${write_pct}_query_workload.txt ${Q} ${write_pct} ${RANGE_ENTRIES} ${NDEV}
done
