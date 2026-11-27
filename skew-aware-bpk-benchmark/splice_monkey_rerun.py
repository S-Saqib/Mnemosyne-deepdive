#!/usr/bin/env python3
# Replace the results of Monkey in the output of a finished run with those of a
# rerun of Monkey alone (--only_monkey), for the merge scripts:
#   python3 splice_monkey_rerun.py <output file> <rerun output file>
# The former lines of Monkey stay in the file, prefixed with "superseded: ", which
# the merge scripts ignore, and the rerun is appended. The file is replaced at once,
# so that being stopped here cannot leave half of it.
import os
import re
import sys

SUPERSEDED_RE = re.compile(r'\(monkey-(bottom-up|top-down)\)|^monkey-(bottom-up|top-down) sst hit|'
                           r'^Configuring naive Monkey|^num_levels :')


def main(output_path, rerun_path):
    with open(rerun_path) as f:
        rerun = f.read()
    for method in ['monkey-bottom-up', 'monkey-top-down']:
        if len(re.findall(r'^cache stats \(%s\):' % method, rerun, re.M)) != 1:
            sys.exit('%s: no single line of cache stats for %s' % (rerun_path, method))
    if 'Average stats' not in rerun:
        sys.exit('%s is not finished' % rerun_path)
    with open(output_path) as f:
        lines = f.readlines()
    tmp_path = output_path + '.tmp'
    with open(tmp_path, 'w') as f:
        for line in lines:
            f.write('superseded: ' + line if SUPERSEDED_RE.search(line) else line)
        f.write('===== Monkey rerun =====\n')
        f.write(rerun)
    os.replace(tmp_path, output_path)


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
