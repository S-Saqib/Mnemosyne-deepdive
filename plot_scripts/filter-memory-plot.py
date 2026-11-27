import matplotlib as mpl
mpl.use('Agg')
import matplotlib.pyplot as plt
import matplotlib.font_manager as font_manager
from matplotlib.lines import Line2D
from matplotlib.patches import Patch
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
    ['mnemosyne', 'Mnemosyne'],
    ['mnemosyne-plus', 'Mnemosyne$^+$'],
    ['elasticbf', 'ElasticBF'],
    ['shamba', 'SHaMBa']
]
# experiment of merge_filter_memory.py's CSV, label of the x-axis; figures are in
# the order of the x-axis of the experiment's own figure (rw goes from 100:0 to 0:100)
X_LABELS = {
    'point': r'Zero-result lookups (\%)',
    'range': r'Point queries : range queries (\%)',
    'rw': r'Reads : writes (\%)'
}
BAR_COLOR = '#2a78d6'
MARKER_COLOR = '#1b1b19'
# fraction of the slot of a workload used by its bars, and of the slot of a bar
# left empty
GROUP_WIDTH = 0.85
BAR_GAP = 0.12


def main(args):
    df = pd.read_csv(args.path)
    df = df[(df['experiment'] == args.experiment) & (df['bpk'] == args.bpk)]
    groups = df[['x', 'workload']].drop_duplicates().sort_values('x')
    present = [m for m in methods if m[0] in set(df['method'])]

    fig, ax = plt.subplots(figsize=(18, 6))
    slot = GROUP_WIDTH / len(present)
    tick_pos, tick_labels = [], []
    for gi, x_value in enumerate(groups['x']):
        for mi, (name, label) in enumerate(present):
            x = gi - GROUP_WIDTH / 2 + slot * (mi + 0.5)
            tick_pos.append(x)
            tick_labels.append(label)
            row = df[(df['x'] == x_value) & (df['method'] == name)]
            if row.empty:
                continue
            ax.bar(x, row['filter_required_bytes'].iloc[0] / 2**20, width=slot * (1 - BAR_GAP),
                   color=BAR_COLOR, linewidth=0, zorder=3)
            ax.plot(x, row['filter_resident_bytes'].iloc[0] / 2**20, marker='o', markersize=5,
                    color=MARKER_COLOR, markeredgecolor='white', markeredgewidth=0.8, zorder=4)

    # method under each bar, workload under each group
    ax.set_xticks(tick_pos)
    ax.set_xticklabels(tick_labels, rotation=90, fontsize=fontsize - 10)
    ax.tick_params(axis='x', length=0, pad=2)
    ax.set_xlim(-0.5, len(groups) - 0.5)
    ax.set_ylim(bottom=0)
    ax.set_ylabel('Filter memory (MB)')
    # the group labels and the x-axis label go below the lowest method label
    fig.tight_layout()
    fig.canvas.draw()
    renderer = fig.canvas.get_renderer()
    lowest = min(t.get_window_extent(renderer).y0 for t in ax.get_xticklabels())
    label_y = ax.transAxes.inverted().transform((0, lowest))[1] - 0.03
    trans = blended_transform_factory(ax.transData, ax.transAxes)
    for gi, workload in enumerate(groups['workload']):
        ax.text(gi, label_y, str(workload), transform=trans, ha='center', va='top')
    ax.text(0.5, label_y - 0.14, X_LABELS[args.experiment], transform=ax.transAxes,
            ha='center', va='top')
    ax.grid(True, axis='y', color='#d9d8d3', linewidth=1, zorder=0)
    ax.set_axisbelow(True)
    for spine in ('top', 'right'):
        ax.spines[spine].set_visible(False)

    handles = [Patch(color=BAR_COLOR, label='Required (all filters, or ElasticBF budget)'),
               Line2D([], [], marker='o', linestyle='none', markersize=7, color=MARKER_COLOR,
                      label='In memory at the end of the workload')]
    fig.legend(handles=handles, loc='lower center', ncol=2, fontsize=fontsize - 4, frameon=False,
               bbox_to_anchor=(0.5, 1.0), title=args.title or None, title_fontsize=fontsize)
    fig.savefig(args.name, bbox_inches='tight', pad_inches=0.02)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--path', required=True, help='CSV written by merge_filter_memory.py')
    parser.add_argument('--experiment', required=True, choices=sorted(X_LABELS), help='experiment to plot')
    parser.add_argument('--bpk', required=True, type=float, help='bits-per-key to plot')
    parser.add_argument('--name', required=True, help='output figure')
    parser.add_argument('--title', default='', help='figure title')
    main(parser.parse_args())
