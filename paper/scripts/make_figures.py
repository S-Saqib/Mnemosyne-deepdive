#!/usr/bin/env python3
"""Figures of the E&A paper, made from data/runs.csv (scripts/collect.py).

    python3 scripts/collect.py && python3 scripts/make_figures.py [--out figures]

Every point is the mean over the runs of an experiment; when there is more than one run,
a vertical bar shows the minimum and maximum. Only the outputs made with an empty block
cache at the start of every query phase (source=new) are used, except in fig_warm.pdf,
which compares them with the archived outputs (source=warm). A figure whose data are not
there yet is skipped, with a message.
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
    "monkey-coverage": ("Monkey-Cov", "#6250d6", "*"),
    "rocksdb-partitioned": ("RocksDB-Part", "#e34948", "h"),
}
ALL = ["rocksdb", "monkey-bottom-up", "monkey-top-down", "mnemosyne", "mnemosyne-plus",
       "elasticbf", "shamba"]

SINGLE = 3.33
DOUBLE = 7.0


# ---------------------------------------------------------------------------------------
class Data:
    """runs.csv, indexed by (source, experiment) -> list of rows."""

    def __init__(self, path):
        self.rows = defaultdict(list)
        with open(path) as f:
            for r in csv.DictReader(f):
                self.rows[(r['source'], r['experiment'])].append(r)

    def has(self, experiment, source='new'):
        return bool(self.rows.get((source, experiment)))

    def values(self, experiment, method, fn, source='new', **params):
        """fn(row) for every run of the cell given by params."""
        out = []
        for r in self.rows.get((source, experiment), []):
            if r['method'] != method:
                continue
            if all(str(r.get(k, '')) == str(v) for k, v in params.items()):
                try:
                    out.append(fn(r))
                except (ValueError, KeyError):
                    pass
        return out


def f(r, k):
    return float(r[k])


def total(r):
    return f(r, 'data_misses') + f(r, 'index_misses') + f(r, 'filter_misses')


def fg_total(r):
    return f(r, 'fg_data_misses') + f(r, 'fg_index_misses') + f(r, 'fg_filter_misses')


def meta(r):
    return f(r, 'index_misses') + f(r, 'filter_misses')


def stat(vals):
    if not vals:
        return None
    return sum(vals) / len(vals), min(vals), max(vals)


def kfmt(v, _pos=None):
    if v >= 1e6:
        return "%gM" % (v / 1e6)
    if v >= 1e3:
        return "%gK" % (v / 1e3)
    return "%g" % v


def present(data, experiment, methods, source='new'):
    names = {r['method'] for r in data.rows.get((source, experiment), [])}
    return [m for m in methods if m in names]


def dotplot(ax, cats, methods, value, log=False, width=0.8, fmt=kfmt):
    """One dot per method within every category (mean, min-max bar)."""
    n = len(methods)
    lo = ax.get_ylim()[0]
    for j, m in enumerate(methods):
        label, color, marker = STYLE[m]
        for i, c in enumerate(cats):
            s = value(c, m)
            if s is None:
                continue
            x = i - width / 2 + width * (j + 0.5) / n
            ax.plot([x, x], [lo, s[0]], color=color, lw=0.6, alpha=0.35, zorder=2)
            if s[2] > s[1]:
                ax.plot([x, x], [s[1], s[2]], color=color, lw=1.4, zorder=3, solid_capstyle='butt')
            ax.scatter([x], [s[0]], s=16, color=color, marker=marker, zorder=4,
                       edgecolors="white", linewidths=0.4)
    ax.set_xticks(range(len(cats)))
    for i in range(len(cats) - 1):
        ax.axvline(i + 0.5, color="#e4e3df", lw=0.5, zorder=1)
    ax.set_xlim(-0.5, len(cats) - 0.5)
    if log:
        ax.set_yscale("log")
    ax.yaxis.set_major_formatter(FuncFormatter(fmt))


def lines(ax, xs, methods, value, log_y=False, fmt=kfmt):
    for m in methods:
        label, color, marker = STYLE[m]
        pts = [(x, value(x, m)) for x in xs]
        pts = [(x, s) for x, s in pts if s is not None]
        if not pts:
            continue
        ax.plot([p[0] for p in pts], [p[1][0] for p in pts], color=color, marker=marker, ms=3.5,
                lw=1.2, markeredgecolor="white", markeredgewidth=0.3)
        for x, s in pts:
            if s[2] > s[1]:
                ax.plot([x, x], [s[1], s[2]], color=color, lw=1.0)
    if log_y:
        ax.set_yscale("log")
    if fmt:
        ax.yaxis.set_major_formatter(FuncFormatter(fmt))


def legend_top(fig, methods, ncol=None, y=1.0):
    handles = []
    for m in methods:
        label, color, marker = STYLE[m]
        handles.append(plt.Line2D([], [], color=color, marker=marker, lw=1.2, ms=4, label=label,
                                  markeredgecolor="white", markeredgewidth=0.3))
    fig.legend(handles=handles, loc="lower center", ncol=ncol or len(methods), frameon=False,
               bbox_to_anchor=(0.5, y), handlelength=1.6, columnspacing=1.0)


def save(fig, out, name):
    fig.savefig(os.path.join(out, name))
    plt.close(fig)
    print("wrote", name)


def skip(name, why):
    print("skipped %s: %s" % (name, why))


# ---------------------------------------------------------------------------------------
def fig_baseline(d, out):
    name = "fig_baseline.pdf"
    if not d.has('cache-miss'):
        return skip(name, 'no cache-miss')
    bpks = ["6", "12", "18"]
    fig, axes = plt.subplots(1, 2, figsize=(DOUBLE, 1.7))
    axes[0].set_ylim(380e3, 720e3)
    dotplot(axes[0], bpks, ALL, lambda c, m: stat(d.values('cache-miss', m, total, bpk=c, Z='0.6')))
    axes[0].set_title("(a) 60% zero-result lookups (axis starts at 380K)")
    axes[0].set_ylabel("Block cache misses")
    axes[1].set_ylim(150, 6e5)
    dotplot(axes[1], bpks, ALL, lambda c, m: stat(d.values('cache-miss', m, total, bpk=c, Z='1.0')), log=True)
    axes[1].set_title("(b) 100% zero-result lookups (log scale)")
    for ax in axes:
        ax.set_xticklabels(["%s bits/key" % b for b in bpks])
    legend_top(fig, ALL, y=0.97)
    fig.tight_layout(rect=(0, 0, 1, 0.92))
    save(fig, out, name)


def fig_cache_size(d, out):
    name = "fig_cache_size.pdf"
    exps = [('cache-size', "(a) uniform lookups"),
            ('cache-size-normal-sigma5.0', r"(b) normal lookups, $\sigma$=5"),
            ('cache-size-normal-sigma1.0', r"(c) normal lookups, $\sigma$=1")]
    if not all(d.has(e) for e, _ in exps):
        return skip(name, 'cache-size runs missing')
    ys = ["0.5", "2", "8", "32", "128", "512"]
    fig, axes = plt.subplots(1, 3, figsize=(DOUBLE, 1.75))
    for ax, (e, title) in zip(axes, exps):
        lines(ax, range(len(ys)), ALL, lambda x, m: stat(d.values(e, m, total, Y=ys[x])))
        ax.set_xticks(range(len(ys)))
        ax.set_xticklabels(["%sX" % y for y in ys])
        ax.set_title(title)
        ax.set_ylim(bottom=0)
    axes[0].set_ylabel("Block cache misses")
    axes[1].set_xlabel("Memory budget (multiple of RocksDB's index+filter size X)")
    legend_top(fig, ALL, y=0.97)
    fig.tight_layout(rect=(0, 0, 1, 0.92))
    save(fig, out, name)


def fig_cache_fine(d, out):
    name = "fig_cache_fine.pdf"
    if not d.has('cache-size-fine'):
        return skip(name, 'no cache-size-fine')
    ys = ["0.75", "1", "1.25", "1.5"]
    fig, axes = plt.subplots(1, 3, figsize=(DOUBLE, 1.75))
    for ax, bpk in zip(axes, ["6", "12", "18"]):
        def v(x, m):
            if ys[x] == "2":
                return stat(d.values('cache-miss', m, total, bpk=bpk, Z='0.6'))
            return stat(d.values('cache-size-fine', m, total, bpk=bpk, Y=ys[x]))
        lines(ax, range(len(ys)), ALL, v)
        ax.set_xticks(range(len(ys)))
        ax.set_xticklabels(["%sX" % y for y in ys])
        ax.set_title("(%s) %s bits/key" % ("abc"[["6", "12", "18"].index(bpk)], bpk))
    axes[0].set_ylabel("Block cache misses")
    axes[1].set_xlabel("Memory budget (multiple of X), uniform lookups, 60% zero-result")
    legend_top(fig, ALL, y=0.97)
    fig.tight_layout(rect=(0, 0, 1, 0.92))
    save(fig, out, name)


def fig_warm(d, out):
    """Same allocation, warm vs. cold cache at the start of the query phase."""
    name = "fig_warm.pdf"
    cells = [('cache-size', '2', "2X, uniform"), ('cache-size', '32', "32X, uniform"),
             ('cache-size-normal-sigma1.0', '8', r"8X, $\sigma$=1"),
             ('cache-size-normal-sigma5.0', '32', r"32X, $\sigma$=5")]
    if not all(d.has(e) and d.has(e, 'warm') for e, _, _ in cells):
        return skip(name, 'cache-size runs missing')
    methods = ["monkey-bottom-up", "monkey-top-down", "mnemosyne", "shamba"]
    fig, axes = plt.subplots(1, len(cells), figsize=(DOUBLE, 1.6), sharey=False)
    for ax, (e, y, title) in zip(axes, cells):
        xs = range(len(methods))
        for k, (src, color, lab) in enumerate([('warm', '#b7b5ae', 'warm (loading cache)'),
                                                ('new', '#2a78d6', 'cold (empty cache)')]):
            vals = [stat(d.values(e, m, total, source=src, Y=y)) for m in methods]
            ax.bar([x + (k - 0.5) * 0.38 for x in xs], [v[0] if v else 0 for v in vals], 0.36,
                   color=color, label=lab)
        ax.set_xticks(list(xs))
        ax.set_xticklabels([STYLE[m][0] for m in methods], rotation=30, ha='right')
        ax.set_title(title)
        ax.yaxis.set_major_formatter(FuncFormatter(kfmt))
    axes[0].set_ylabel("Block cache misses")
    h, l = axes[0].get_legend_handles_labels()
    fig.legend(h, l, loc="lower center", ncol=2, frameon=False, bbox_to_anchor=(0.5, 0.95))
    fig.tight_layout(rect=(0, 0, 1, 0.92))
    save(fig, out, name)


def fig_layout_params(d, out):
    name = "fig_layout_params.pdf"
    if not (d.has('sst-size') and d.has('block-size')):
        return skip(name, 'sst-size or block-size missing')
    methods = present(d, 'sst-size', ALL + ["rocksdb-partitioned"])
    sizes = ["65536", "262144", "1048576", "4194304", "16777216", "67108864"]
    slabels = ["64K", "256K", "1M", "4M", "16M", "64M"]
    bsizes = ["4", "8", "16", "32"]
    fig, axes = plt.subplots(1, 4, figsize=(DOUBLE, 1.8))
    lines(axes[0], range(len(sizes)), methods, lambda x, m: stat(d.values('sst-size', m, total, F=sizes[x])))
    axes[0].set_title("(a) SST size: total misses")
    lines(axes[1], range(len(sizes)), methods,
          lambda x, m: stat([max(v, 10) for v in d.values('sst-size', m, meta, F=sizes[x])]), log_y=True)
    axes[1].set_title("(b) SST size: index+filter misses")
    for ax in axes[:2]:
        ax.set_xticks(range(len(sizes)))
        ax.set_xticklabels(slabels)
        ax.set_xlabel("SST file size (bytes)")
    lines(axes[2], range(len(bsizes)), methods, lambda x, m: stat(d.values('block-size', m, total, bpk='12', B=bsizes[x])))
    axes[2].set_title("(c) Block size: total misses")
    lines(axes[3], range(len(bsizes)), methods,
          lambda x, m: stat([max(v, 10) for v in d.values('block-size', m, meta, bpk='12', B=bsizes[x])]), log_y=True)
    axes[3].set_title("(d) Block size: index+filter misses")
    for ax in axes[2:]:
        ax.set_xticks(range(len(bsizes)))
        ax.set_xticklabels([b + "K" for b in bsizes])
        ax.set_xlabel("Data block size (bytes)")
    axes[0].set_ylim(300e3, 1000e3)
    axes[2].set_ylim(300e3, 1000e3)
    axes[0].set_ylabel("Block cache misses")
    legend_top(fig, methods, y=0.97)
    fig.tight_layout(rect=(0, 0, 1, 0.92), w_pad=0.6)
    save(fig, out, name)


def fig_order(d, out):
    """Key span of the levels (a, b) and fill order (c, d)."""
    name = "fig_order.pdf"
    settings = ["grow", "shrink", "equal", "peak", "hourglass"]
    orders = ["fillseq", "fillmostlyseq", "filluniquerandom", "fillrandom"]
    if not all(d.has('key-span-' + s) for s in settings) or not all(d.has('fill-order-' + o) for o in orders):
        return skip(name, 'key-span or fill-order runs missing')
    ks_methods = ["rocksdb", "monkey", "monkey-coverage", "mnemosyne", "mnemosyne-plus", "elasticbf", "shamba"]
    fo_methods = ALL + ["monkey-coverage"]

    def ks(prefix, z):
        return lambda c, m: stat(d.values(prefix + c, m, total, bpk='12', Z=z))

    def fo(prefix, z):
        return lambda c, m: stat(d.values(prefix + c, m, total, bpk='12', Z=z))

    fig, axes = plt.subplots(1, 4, figsize=(DOUBLE, 1.95), gridspec_kw={"width_ratios": [5, 5, 4, 4]})
    axes[0].set_ylim(300, 3e5)
    dotplot(axes[0], settings, ks_methods, ks('key-span-', '1.0'), log=True)
    axes[0].set_title("(a) Key span, 2X, 100% zero-result")
    axes[0].set_ylabel("Block cache misses")
    axes[1].set_ylim(380e3, 700e3)
    dotplot(axes[1], settings, ks_methods, ks('key-span-bcc1.25-', '0.6'))
    axes[1].set_title("(b) Key span, 1.25X, 60% zero-result")
    for ax in axes[:2]:
        ax.set_xticklabels([s.capitalize() for s in settings], fontsize=6.5)
    axes[2].set_ylim(300, 3e5)
    dotplot(axes[2], orders, fo_methods, fo('fill-order-', '1.0'), log=True)
    axes[2].set_title("(c) Fill order, 2X, 100%")
    axes[3].set_ylim(380e3, 700e3)
    dotplot(axes[3], orders, fo_methods, fo('fill-order-bcc1.25-', '0.6'))
    axes[3].set_title("(d) Fill order, 1.25X, 60%")
    for ax in axes[2:]:
        ax.set_xticklabels(["seq", "mostly\nseq", "uniq.\nrand.", "rand."], fontsize=6.5)
    legend_top(fig, ALL + ["monkey-coverage"], y=0.97)
    fig.tight_layout(rect=(0, 0, 1, 0.9), w_pad=0.5)
    save(fig, out, name)


def fig_rebuild(d, out):
    """Warm-up lookups, filters rebuilt in place (R=1) or not (R=0), then the measured
    lookups, 100% zero-result. Mnemosyne+ is left out: after the rewrite its filters never
    hit in the cache (see the text)."""
    name = "fig_rebuild.pdf"
    if not d.has('rebuild'):
        return skip(name, 'no rebuild')
    methods = [m for m in ALL if m != "mnemosyne-plus"]
    workloads = ["uniform", "normal5", "zerohot", "shifted"]
    labels = ["uniform", "normal\n$\\sigma$=5", "zero-result\nhot range", "hot range\nmoves"]
    fig, axes = plt.subplots(1, 2, figsize=(DOUBLE, 1.8))
    axes[0].set_ylim(5e3, 6e5)
    dotplot(axes[0], workloads, methods,
            lambda c, m: stat(d.values('rebuild', m, total, bpk='6', Z='1.0', W=c, R='1')), log=True)
    axes[0].set_title("(a) 6 bits/key, rebuilt: misses (log scale)")
    axes[0].set_ylabel("Block cache misses")

    def ratio(c, m):
        r1 = d.values('rebuild', m, total, bpk='12', Z='1.0', W=c, R='1')
        r0 = d.values('rebuild', m, total, bpk='12', Z='1.0', W=c, R='0')
        if not r1 or not r0:
            return None
        v = (sum(r1) / len(r1)) / (sum(r0) / len(r0))
        return v, v, v
    axes[1].set_ylim(0.5, 2.5)
    dotplot(axes[1], workloads, methods, ratio, fmt=lambda v, _p: "%gx" % v)
    axes[1].axhline(1, color="#52514e", lw=0.6)
    axes[1].set_title("(b) 12 bits/key: misses rebuilt / not rebuilt")
    for ax in axes:
        ax.set_xticklabels(labels, fontsize=6.5)
    legend_top(fig, methods, y=0.97)
    fig.tight_layout(rect=(0, 0, 1, 0.9))
    save(fig, out, name)


def fig_write_mix(d, out):
    name = "fig_write_mix.pdf"
    if not d.has('write-mix'):
        return skip(name, 'no write-mix')
    cells = [("50", "uniform"), ("80", "uniform"), ("50", "normal"), ("80", "normal")]
    labels = ["50% writes\nuniform", "80% writes\nuniform", "50% writes\nnormal", "80% writes\nnormal"]
    fig, axes = plt.subplots(1, 2, figsize=(DOUBLE, 1.8))
    for ax, bpk in zip(axes, ["6", "12"]):
        ax.set_ylim(10, 3e6)
        dotplot(ax, labels, ALL, lambda c, m: stat(d.values('write-mix', m, fg_total, bpk=bpk,
                                                             W=cells[labels.index(c)][0], D=cells[labels.index(c)][1])), log=True)
        ax.set_xticklabels(labels, fontsize=6.5)
        ax.set_title("(%s) %s bits/key: lookup misses (log scale)" % ("ab"[["6", "12"].index(bpk)], bpk))
    axes[0].set_ylabel("Block cache misses of lookups")
    legend_top(fig, ALL, y=0.97)
    fig.tight_layout(rect=(0, 0, 1, 0.9))
    save(fig, out, name)


def fig_mixes(d, out):
    name = "fig_mixes.pdf"
    if not (d.has('range-mix') and d.has('rw-mix')):
        return skip(name, 'range-mix or rw-mix missing')
    fig, axes = plt.subplots(1, 2, figsize=(SINGLE, 1.55), sharey=True)

    def rel(exp, key, val, fn):
        def g(x, m):
            base = d.values(exp, 'rocksdb', fn, bpk='12', **{key: val[x]})
            mine = d.values(exp, m, fn, bpk='12', **{key: val[x]})
            if not base or not mine or sum(base) == 0:
                return None
            v = 100.0 * (sum(mine) / len(mine) / (sum(base) / len(base)) - 1)
            return v, v, v
        return g

    pts = ["0", "20", "40", "60", "80", "100"]
    lines(axes[0], range(len(pts)), ALL, rel('range-mix', 'P', pts, total), fmt=None)
    axes[0].set_xticks(range(len(pts)))
    axes[0].set_xticklabels(pts)
    axes[0].set_xlabel("Point lookups (%)")
    axes[0].set_title("(a) point:range")
    wpts = ["80", "60", "40", "20", "0"]
    lines(axes[1], range(len(wpts)), ALL, rel('rw-mix', 'W', wpts, fg_total), fmt=None)
    axes[1].set_xticks(range(len(wpts)))
    axes[1].set_xticklabels([str(100 - int(w)) for w in wpts])
    axes[1].set_xlabel("Reads (%)")
    axes[1].set_title("(b) read:write")
    for ax in axes:
        ax.yaxis.set_major_formatter(FuncFormatter(lambda v, _p: "%+g%%" % v))
        ax.axhline(0, color="#52514e", lw=0.6)
    axes[0].set_ylabel("Misses vs. RocksDB")
    legend_top(fig, ALL, ncol=4, y=0.80)
    fig.tight_layout(rect=(0, 0, 1, 0.80))
    save(fig, out, name)


def fig_e2e(d, out):
    """SSD with direct I/O: latency per lookup vs. misses per lookup."""
    name = "fig_e2e.pdf"
    if not d.has('e2e'):
        return skip(name, 'no e2e')
    fig, axes = plt.subplots(1, 2, figsize=(DOUBLE, 1.8), gridspec_kw={"width_ratios": [3, 2]})
    zs = ["0.0", "0.6", "1.0"]
    cats = ["%s bpk, %d%%" % (b, round(float(z) * 100)) for b in ["6", "12", "18"] for z in zs]

    def lat(c, m):
        b, z = c.split(" bpk, ")
        z = "%.1f" % (float(z.rstrip('%')) / 100)
        return stat([1000 * v for v in d.values('e2e', m, lambda r: f(r, 'latency_ms'), bpk=b, Z=z)])
    top = max((s[2] for c in cats for m in ALL for s in [lat(c, m)] if s), default=1)
    axes[0].set_ylim(0, top * 1.08)
    dotplot(axes[0], cats, ALL, lat)
    axes[0].yaxis.set_major_formatter(FuncFormatter(lambda v, _p: "%g" % v))
    axes[0].set_xticklabels([c.replace(", ", "\n") for c in cats], fontsize=6)
    axes[0].set_ylabel("Mean lookup latency ($\\mu$s)")
    axes[0].set_title("(a) Lookup latency, SSD, direct I/O")
    for m in ALL:
        label, color, marker = STYLE[m]
        xs, ys = [], []
        for r in d.rows.get(('new', 'e2e'), []):
            if r['method'] == m and r.get('latency_ms'):
                xs.append(total(r) / 1e6)
                ys.append(1000 * f(r, 'latency_ms'))
        axes[1].scatter(xs, ys, s=12, color=color, marker=marker, edgecolors="white", linewidths=0.3)
    axes[1].set_xlabel("Block cache misses per lookup")
    axes[1].set_ylabel("Latency ($\\mu$s)")
    axes[1].set_title("(b) Latency vs. misses (all cells)")
    axes[1].grid(True, axis='both')
    legend_top(fig, ALL, y=0.97)
    fig.tight_layout(rect=(0, 0, 1, 0.9))
    save(fig, out, name)


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    p = argparse.ArgumentParser()
    p.add_argument("--data", default=os.path.join(here, "..", "data", "runs.csv"))
    p.add_argument("--out", default=os.path.join(here, "..", "figures"))
    p.add_argument("--only", default="")
    a = p.parse_args()
    os.makedirs(a.out, exist_ok=True)
    d = Data(a.data)
    figs = [fig_baseline, fig_cache_size, fig_cache_fine, fig_warm, fig_layout_params, fig_order,
            fig_rebuild, fig_write_mix, fig_mixes, fig_e2e]
    for fn in figs:
        if a.only and a.only not in fn.__name__:
            continue
        fn(d, a.out)


if __name__ == "__main__":
    main()
