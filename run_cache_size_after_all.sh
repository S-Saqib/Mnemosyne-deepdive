#!/bin/bash
# Waits for run_all_experiments.sh to finish without a failure, then rebuilds
# query_lat_exp (never while the other experiments run: they start it again for
# each run) and runs the block cache size experiment, with one log:
# run_cache_size.out. Start it in tmux, not from a session of Claude or of an editor.

cd "$(dirname "$0")" || exit 1
ulimit -n 65535

until grep -q 'all done, status=' run_all_experiments.out
do
	sleep 60
done
if ! grep -q 'all done, status=0' run_all_experiments.out; then
	echo "$(date) run_all_experiments.sh failed: the block cache size experiment did not start"
	exit 1
fi

echo "$(date) building"
(cd skew-aware-bpk-benchmark && make -j$(nproc) query_lat_exp) || exit 1
echo "$(date) starting the block cache size experiment"
(cd exp-scripts && RESUME=1 SKIP_BUILD=1 ./fig_cache_size.sh)
echo "$(date) block cache size experiment done, status=$?"
