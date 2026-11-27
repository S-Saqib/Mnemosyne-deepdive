#!/usr/bin/env python3
"""Figures of the E&A paper, made from the merged CSVs of the experiments.

    python3 scripts/make_figures.py [--agg ../skew-aware-bpk-benchmark/agg_output] [--out figures]

Every figure reads only the CSVs written by the exp-scripts/fig_*.sh runs, so a rerun
of an experiment only needs this script to be run again.
"""
import argparse
import csv
import os
from collections import defaultdict

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
from matplotlib.ticker import FuncFormatter  # noqa: E402

plt.rcParams.update({
    "font.family": "STIXGeneral",
    "mathtext.fontset": "stix",
    "font.size": 8,
    "axes.titlesize": 8,
    "axes.labelsize": 8,
    "xtick.labelsize": 7,
    "ytick.labelsize": 7,
    "legend.fontsize": 7,
    "axes.spines.top": False,
    "axes.spines.right": False,
    "axes.edgecolor": "#52514e",
    "axes.linewidth": 0.6,
    "xtick.color": "#52514e",
    "ytick.color": "#52514e",
    "xtick.major.width": 0.6,
    "ytick.major.width": 0.6,
    "axes.grid": True,
    "axes.grid.axis": "y",
    "grid.color": "#e4e3df",
    "grid.linewidth": 0.5,
    "pdf.fonttype": 42,
    "savefig.bbox": "tight",
    "savefig.pad_inches": 0.02,
})

# Fixed identity of every method: the baseline is neutral gray, the others take the
# reference categorical slots in a fixed order; markers give a second encoding.
STYLE = {
    "rocksdb": ("RocksDB", "#52514e", "o"),
    "monkey-bottom-up": ("Monkey-BU", "#2a78d6", "s"),
    "monkey": ("Monkey", "#2a78d6", "s"),
    "monkey-top-down": ("Monkey-TD", "#eb6834", "D"),
    "mnemosyne": ("Mnemosyne", "#1baf7a", "^"),
    "mnemosyne-plus": ("Mnemosyne+", "#eda100", "v"),
    "elasticbf": ("ElasticBF", "#e87ba4", "P"),
    "shamba": ("SHaMBa", "#008300", "X"),
}
ALL = ["rocksdb", "monkey-bottom-up", "monkey-top-down", "mnemosyne", "mnemosyne-plus",
       "elasticbf", "shamba"]
LAYOUT = ["rocksdb", "monkey", "mnemosyne", "mnemosyne-plus", "elasticbf", "shamba"]

SINGLE = 3.33
DOUBLE = 7.0


def load(agg, name):
    with open(os.path.join(agg, name)) as f:
        return list(csv.DictReader(f))


def total(r, data="data_misses"):
    return float(r[data]) + float(r["index_misses"]) + float(r["filter_misses"])


def meta(r):
    return float(r["index_misses"]) + float(r["filter_misses"])


def index_by(rows, *keys):
    out = defaultdict(dict)
    for r in rows:
        out[tuple(r[k] for k in keys)][r["method"]] = r
    return out


def kfmt(v, _pos=None):
    if v >= 1e6:
        return "%gM" % (v / 1e6)
    if v >= 1e3:
        return "%gK" % (v / 1e3)
    return "%g" % v


def dotplot(ax, cats, methods, value, log=False, width=0.76):
    """One dot per method within every category, offset side by side."""
    n = len(methods)
    for j, m in enumerate(methods):
        label, color, marker = STYLE[m]
        xs, ys = [], []
        for i, c in enumerate(cats):
            v = value(c, m)
            if v is None:
                continue
            xs.append(i - width / 2 + width * (j + 0.5) / n)
            ys.append(v)
        ax.scatter(xs, ys, s=16, color=color, marker=marker, label=label, zorder=3,
                   edgecolors="white", linewidths=0.4)
        for x, y in zip(xs, ys):
            ax.plot([x, x], [ax_floor(ax, log), y], color=color, lw=0.6, alpha=0.35, zorder=2)
    ax.set_xticks(range(len(cats)))
    for i in range(len(cats) - 1):
        ax.axvline(i + 0.5, color="#e4e3df", lw=0.5, zorder=1)
    ax.set_xlim(-0.5, len(cats) - 0.5)
    if log:
        ax.set_yscale("log")
    ax.yaxis.set_major_formatter(FuncFormatter(kfmt))


def ax_floor(ax, log):
    # stems start at the bottom of the axis; the limits are set before plotting
    lo = ax.get_ylim()[0]
    return lo


def lines(ax, xs, methods, value, log_y=False):
    for m in methods:
        label, color, marker = STYLE[m]
        pts = [(x, value(x, m)) for x in xs]
        pts = [(x, y) for x, y in pts if y is not None]
        ax.plot([p[0] for p in pts], [p[1] for p in pts], color=color, marker=marker, ms=3.5,
                lw=1.2, label=label, markeredgecolor="white", markeredgewidth=0.3)
    if log_y:
        ax.set_yscale("log")
    ax.yaxis.set_major_formatter(FuncFormatter(kfmt))


def legend_top(fig, methods, ncol=7, y=1.0):
    handles = []
    for m in methods:
        label, color, marker = STYLE[m]
        handles.append(plt.Line2D([], [], color=color, marker=marker, lw=1.2, ms=4, label=label,
                                  markeredgecolor="white", markeredgewidth=0.3))
    fig.legend(handles=handles, loc="lower center", ncol=ncol, frameon=False,
               bbox_to_anchor=(0.5, y), handlelength=1.6, columnspacing=1.0)


# ---------------------------------------------------------------------------------------
def fig_baseline(agg, out):
    """Lookup mix at 2X memory: Z=60% (linear, zoomed) and Z=100% (log), per bits-per-key."""
    g = index_by(load(agg, "cache_miss.csv"), "bpk", "zero_pct")
    bpks = ["6", "12", "18"]
    fig, axes = plt.subplots(1, 2, figsize=(DOUBLE, 1.7))
    ax = axes[0]
    ax.set_ylim(380e3, 720e3)
    dotplot(ax, bpks, ALL, lambda c, m: total(g[(c, "60")][m]))
    ax.set_xticklabels(["%s bits/key" % b for b in bpks])
    ax.set_ylabel("Block cache misses")
    ax.set_title("(a) 60% zero-result lookups (axis starts at 380K)")
    ax = axes[1]
    ax.set_ylim(150, 6e5)
    dotplot(ax, bpks, ALL, lambda c, m: total(g[(c, "100")][m]), log=True)
    ax.set_xticklabels(["%s bits/key" % b for b in bpks])
    ax.set_title("(b) 100% zero-result lookups (log scale)")
    legend_top(fig, ALL, y=0.97)
    fig.tight_layout(rect=(0, 0, 1, 0.92))
    fig.savefig(os.path.join(out, "fig_baseline.pdf"))
    plt.close(fig)


def fig_cache_size(agg, out):
    files = [("cache_size.csv", "(a) uniform lookups"),
             ("cache_size_normal-sigma5.0.csv", r"(b) normal lookups, $\sigma$=5"),
             ("cache_size_normal-sigma1.0.csv", r"(c) normal lookups, $\sigma$=1")]
    ys = ["0.5", "2", "8", "32", "128", "512"]
    fig, axes = plt.subplots(1, 3, figsize=(DOUBLE, 1.75), sharey=False)
    for ax, (f, title) in zip(axes, files):
        g = index_by(load(agg, f), "y")
        lines(ax, range(len(ys)), ALL, lambda x, m: total(g[(ys[x],)][m]) if m in g[(ys[x],)] else None)
        ax.set_xticks(range(len(ys)))
        ax.set_xticklabels(["%sX" % y for y in ys])
        ax.set_xlabel("Memory budget (multiple of RocksDB index+filter size X)")
        ax.set_title(title)
        ax.set_ylim(bottom=0)
    axes[0].set_ylabel("Block cache misses")
    for ax in axes[1:]:
        ax.set_xlabel("")
    legend_top(fig, ALL, y=0.97)
    fig.tight_layout(rect=(0, 0, 1, 0.92))
    fig.savefig(os.path.join(out, "fig_cache_size.pdf"))
    plt.close(fig)


def fig_layout_params(agg, out):
    """SST file size and data block size, both with a 1.25X memory budget."""
    sst = index_by(load(agg, "sst_size.csv"), "file_size")
    sizes = ["65536", "262144", "1048576", "4194304", "16777216", "67108864"]
    slabels = ["64K", "256K", "1M", "4M", "16M", "64M"]
    blk = index_by(load(agg, "block_size.csv"), "bpk", "block_size")
    bsizes = ["4096", "8192", "16384", "32768"]
    blabels = ["4K", "8K", "16K", "32K"]
    fig, axes = plt.subplots(1, 4, figsize=(DOUBLE, 1.75))
    lines(axes[0], range(len(sizes)), ALL, lambda x, m: total(sst[(sizes[x],)][m]))
    axes[0].set_title("(a) SST size: total misses")
    lines(axes[1], range(len(sizes)), ALL, lambda x, m: max(meta(sst[(sizes[x],)][m]), 10), log_y=True)
    axes[1].set_title("(b) SST size: index+filter misses")
    for ax in axes[:2]:
        ax.set_xticks(range(len(sizes)))
        ax.set_xticklabels(slabels)
        ax.set_xlabel("SST file size (bytes)")
    lines(axes[2], range(len(bsizes)), ALL, lambda x, m: total(blk[("12", bsizes[x])][m]))
    axes[2].set_title("(c) Block size: total misses")
    lines(axes[3], range(len(bsizes)), ALL, lambda x, m: max(meta(blk[("12", bsizes[x])][m]), 10),
          log_y=True)
    axes[3].set_title("(d) Block size: index+filter misses")
    for ax in axes[2:]:
        ax.set_xticks(range(len(bsizes)))
        ax.set_xticklabels(blabels)
        ax.set_xlabel("Data block size (bytes)")
    axes[0].set_ylim(300e3, 1000e3)
    axes[2].set_ylim(300e3, 1000e3)
    axes[0].set_ylabel("Block cache misses")
    legend_top(fig, ALL, y=0.97)
    fig.tight_layout(rect=(0, 0, 1, 0.92), w_pad=0.6)
    fig.savefig(os.path.join(out, "fig_layout_params.pdf"))
    plt.close(fig)


def fig_order(agg, out):
    """Key span of the levels (a, b) and fill order (c, d)."""
    ks2 = index_by(load(agg, "key_span.csv"), "bpk", "zero_pct", "setting")
    ks125 = index_by(load(agg, "key_span-bcc1.25.csv"), "bpk", "zero_pct", "setting")
    fo2 = index_by(load(agg, "fill_order.csv"), "bpk", "zero_pct", "order")
    fo125 = index_by(load(agg, "fill_order-bcc1.25.csv"), "bpk", "zero_pct", "order")
    settings = ["grow", "shrink", "equal", "peak", "hourglass"]
    orders = ["fillseq", "filluniquerandom", "fillrandom"]
    fig, axes = plt.subplots(1, 4, figsize=(DOUBLE, 1.9),
                             gridspec_kw={"width_ratios": [5, 5, 3, 3]})
    axes[0].set_ylim(500, 3e5)
    dotplot(axes[0], settings, LAYOUT, lambda c, m: total(ks2[("12", "100", c)][m]), log=True)
    axes[0].set_xticklabels([s.capitalize() for s in settings], rotation=0)
    axes[0].set_title("(a) Key span, 2X, 100% zero-result")
    axes[0].set_ylabel("Block cache misses")
    axes[1].set_ylim(380e3, 700e3)
    dotplot(axes[1], settings, LAYOUT, lambda c, m: total(ks125[("12", "60", c)][m]))
    axes[1].set_xticklabels([s.capitalize() for s in settings])
    axes[1].set_title("(b) Key span, 1.25X, 60% zero-result")
    axes[2].set_ylim(500, 3e5)
    dotplot(axes[2], orders, ALL, lambda c, m: total(fo2[("12", "100", c)][m]), log=True)
    axes[2].set_xticklabels(["seq", "uniq.\nrandom", "random"])
    axes[2].set_title("(c) Fill order, 2X, 100%")
    axes[3].set_ylim(380e3, 700e3)
    dotplot(axes[3], orders, ALL, lambda c, m: total(fo125[("12", "60", c)][m]))
    axes[3].set_xticklabels(["seq", "uniq.\nrandom", "random"])
    axes[3].set_title("(d) Fill order, 1.25X, 60%")
    legend_top(fig, ALL, ncol=7, y=0.97)
    fig.tight_layout(rect=(0, 0, 1, 0.89), w_pad=0.5)
    fig.savefig(os.path.join(out, "fig_order.pdf"))
    plt.close(fig)


def fig_mixes(agg, out):
    """Point:range and read:write mixes, misses relative to RocksDB, 12 bits-per-key."""
    rm = index_by(load(agg, "range_mix.csv"), "bpk", "point_pct")
    rw = index_by(load(agg, "rw_mix.csv"), "bpk", "read_pct")
    fig, axes = plt.subplots(1, 2, figsize=(SINGLE, 1.55), sharey=True)
    pts = ["0", "20", "40", "60", "80", "100"]

    def rel(g, key, m, data="data_misses"):
        r = g[key]
        base = total(r["rocksdb"], data)
        if base == 0:
            return None
        return 100.0 * (total(r[m], data) / base - 1)

    lines(axes[0], range(len(pts)), ALL, lambda x, m: rel(rm, ("12", pts[x]), m))
    axes[0].set_xticks(range(len(pts)))
    axes[0].set_xticklabels(pts)
    axes[0].set_xlabel("Point lookups (%)")
    axes[0].set_title("(a) point:range")
    rpts = ["20", "40", "60", "80", "100"]
    lines(axes[1], range(len(rpts)), ALL, lambda x, m: rel(rw, ("12", rpts[x]), m, "fg_data_misses"))
    axes[1].set_xticks(range(len(rpts)))
    axes[1].set_xticklabels(rpts)
    axes[1].set_xlabel("Reads (%)")
    axes[1].set_title("(b) read:write")
    for ax in axes:
        ax.yaxis.set_major_formatter(FuncFormatter(lambda v, _p: "%+g%%" % v))
        ax.axhline(0, color="#52514e", lw=0.6)
    axes[0].set_ylabel("Misses vs. RocksDB")
    legend_top(fig, ALL, ncol=4, y=0.80)
    fig.tight_layout(rect=(0, 0, 1, 0.80))
    fig.savefig(os.path.join(out, "fig_mixes.pdf"))
    plt.close(fig)


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    p = argparse.ArgumentParser()
    p.add_argument("--agg", default=os.path.join(here, "..", "..", "skew-aware-bpk-benchmark",
                                                 "agg_output"))
    p.add_argument("--out", default=os.path.join(here, "..", "figures"))
    a = p.parse_args()
    os.makedirs(a.out, exist_ok=True)
    fig_baseline(a.agg, a.out)
    fig_cache_size(a.agg, a.out)
    fig_layout_params(a.agg, a.out)
    fig_order(a.agg, a.out)
    fig_mixes(a.agg, a.out)
    print("figures written to", os.path.abspath(a.out))


if __name__ == "__main__":
    main()
