import matplotlib as mpl
mpl.use('Agg')
import matplotlib.pyplot as plt
import matplotlib.font_manager as font_manager
from matplotlib.transforms import blended_transform_factory
import pandas as pd
import argparse

prop = font_manager.FontProperties(fname="../fonts/LinLibertine_Mah.ttf")
mpl.rcParams['font.family'] = prop.get_name()
mpl.rcParams['text.usetex'] = True
fontsize = 24
mpl.rcParams.update({'font.size': fontsize})

# method in query_lat_exp's "cache stats (<method>)" lines, label under its bar
methods = [
    ['rocksdb', 'RocksDB'],
    ['monkey-bottom-up', 'Monkey-BU'],
    ['monkey-top-down', 'Monkey-TD'],
    ['monkey-coverage', 'Monkey-Cov'],
    ['mnemosyne', 'Mnemosyne'],
    ['mnemosyne-plus', 'Mnemosyne$^+$'],
    ['elasticbf', 'ElasticBF'],
    ['shamba', 'SHaMBa']
]
# fill order of merge_fill_order.py's CSV, name under its group (db_bench benchmark)
workloads = [
    ['fillseq', 'fillseq'],
    ['filluniquerandom', 'filluniquerandom'],
    ['fillmostlyseq', 'mostly seq.'],
    ['fillrandom', 'fillrandom']
]
# column of merge_fill_order.py's CSV, legend label, color; bottom to top
segments = [
    ['data_misses', 'Data miss', '#e87ba4'],
    ['index_misses', 'Index miss', '#2a78d6'],
    ['filter_misses', 'Filter miss', '#1baf7a']
]
# fraction of the slot of a workload used by its bars, and of the slot of a bar
# left empty
GROUP_WIDTH = 0.85
BAR_GAP = 0.12


def format_count(value, _pos=None):
    if value >= 1e6:
        return '%gM' % (value / 1e6)
    if value >= 1e3:
        return '%gK' % (value / 1e3)
    return '%g' % value


def main(args):
    df = pd.read_csv(args.path)
    df = df[(df['bpk'] == args.bpk) & (df['zero_pct'] == args.zero_pct)]
    if df.empty:
        raise SystemExit('no rows for %g bits-per-key and %d%% zero-result lookups in %s'
                         % (args.bpk, args.zero_pct, args.path))
    present = [m for m in methods if m[0] in set(df['method'])]

    fig, ax = plt.subplots(figsize=(12, 6))
    slot = GROUP_WIDTH / len(present)
    tick_pos, tick_labels = [], []
    for gi, (workload, _) in enumerate(workloads):
        for mi, (name, label) in enumerate(present):
            x = gi - GROUP_WIDTH / 2 + slot * (mi + 0.5)
            tick_pos.append(x)
            tick_labels.append(label)
            row = df[(df['order'] == workload) & (df['method'] == name)]
            if row.empty:
                continue
            bottom = 0
            for column, seg_label, color in segments:
                value = row[column].iloc[0]
                ax.bar(x, value, width=slot * (1 - BAR_GAP), bottom=bottom, color=color,
                       edgecolor='white', linewidth=0.5, zorder=3,
                       label=seg_label if gi == 0 and mi == 0 else None)
                bottom += value

    # method under each bar, workload under each group
    ax.set_xticks(tick_pos)
    ax.set_xticklabels(tick_labels, rotation=90, fontsize=fontsize - 10)
    ax.tick_params(axis='x', length=0, pad=2)
    ax.set_xlim(-0.5, len(workloads) - 0.5)
    ax.set_ylabel('Block cache misses')
    # the group labels and the x-axis label go below the lowest method label
    fig.tight_layout()
    fig.canvas.draw()
    renderer = fig.canvas.get_renderer()
    lowest = min(t.get_window_extent(renderer).y0 for t in ax.get_xticklabels())
    label_y = ax.transAxes.inverted().transform((0, lowest))[1] - 0.03
    trans = blended_transform_factory(ax.transData, ax.transAxes)
    for gi, (_, workload_label) in enumerate(workloads):
        ax.text(gi, label_y, workload_label, transform=trans, ha='center', va='top')
    ax.text(0.5, label_y - 0.14, 'Fill order of the database (db\\_bench analog)',
            transform=ax.transAxes, ha='center', va='top')
    ax.yaxis.set_major_formatter(format_count)
    ax.grid(True, axis='y', color='#d9d8d3', linewidth=1, zorder=0)
    ax.set_axisbelow(True)
    for spine in ('top', 'right'):
        ax.spines[spine].set_visible(False)

    # top segment first, so the legend reads like the bars
    handles, labels = ax.get_legend_handles_labels()
    fig.legend(handles[::-1], labels[::-1], loc='lower center', ncol=len(segments),
               fontsize=fontsize - 4, frameon=False, bbox_to_anchor=(0.5, 1.0),
               title=args.title or None, title_fontsize=fontsize)
    fig.savefig(args.name, bbox_inches='tight', pad_inches=0.02)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--path', required=True, help='CSV written by merge_fill_order.py')
    parser.add_argument('--bpk', required=True, type=float, help='bits-per-key to plot')
    parser.add_argument('--zero_pct', required=True, type=int,
                        help='proportion of zero-result lookups to plot (%%)')
    parser.add_argument('--name', required=True, help='output figure')
    parser.add_argument('--title', default='', help='figure title')
    main(parser.parse_args())
