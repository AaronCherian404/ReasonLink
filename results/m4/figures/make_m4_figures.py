#!/usr/bin/env python3
"""Milestone 4 figures from the board summaries in results/m4/.

Usage (repository root):  python3 results/m4/figures/make_m4_figures.py
Reads results/m4/board_{quiet,abl,stock}/results/m4_summary.json (written by
board/summarize_m4.py) and writes PNG (300 dpi) + PDF next to this script.
The NVDLA per-cell numbers (fig 5) are the output of
  python3 board/nvprof_summary.py results/m4/nvprof/results results/p2/board/csv
  python3 board/nvprof_summary.py results/m4/nvprof/results_oldimage_1250 results/p2/board/csv
copied below. Runs no experiments.
"""
import json
import os
import statistics

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.ticker import FuncFormatter, LogLocator, NullFormatter

HERE = os.path.dirname(os.path.abspath(__file__))
M4 = os.path.dirname(HERE)

# validated categorical order (dataviz reference palette, light mode);
# slots 2-4 are under 3:1 contrast on white, so every bar carries a value label
BLUE, ORANGE, AQUA, YELLOW = "#257de0", "#f47230", "#00b894", "#f2a600"
GRAY, TEXT, TEXT2, GRID = "#b8b8b8", "#191919", "#666666", "#e6e6e6"

plt.rcParams.update({
    "font.family": "DejaVu Sans", "font.size": 8, "axes.titlesize": 9, "axes.labelsize": 8,
    "xtick.labelsize": 7.5, "ytick.labelsize": 7.5, "legend.fontsize": 7.5,
    "axes.edgecolor": TEXT2, "axes.labelcolor": TEXT, "xtick.color": TEXT2, "ytick.color": TEXT,
    "axes.spines.top": False, "axes.spines.right": False, "axes.linewidth": 0.6,
    "xtick.major.width": 0.6, "ytick.major.width": 0, "ytick.major.size": 0,
    "legend.frameon": False, "savefig.dpi": 300, "savefig.bbox": "tight", "pdf.fonttype": 42,
})


def load(name):
    with open(os.path.join(M4, name, "results", "m4_summary.json")) as f:
        return {k.split("/", 1)[1]: v for k, v in json.load(f).items()}


Q, A, S = load("board_quiet"), load("board_abl"), load("board_stock")


def med(d, cfg):
    m = d[cfg]["median_us"]
    return {"nn": m["T_nn"], "hand": m["T_conv"] + m["T_xfer"] + m["T_sync"], "sat": m["T_sat"],
            "wall": statistics.median(r["wall_us_per_puzzle"] for r in d[cfg]["runs"]),
            "share": statistics.median(d[cfg]["handoff_share_pct"])}


def xgrid(ax):
    ax.xaxis.grid(True, color=GRID, linewidth=0.6)
    ax.set_axisbelow(True)


def save(fig, name):
    for ext in ("png", "pdf"):
        fig.savefig(os.path.join(HERE, f"{name}.{ext}"))
    plt.close(fig)
    print("wrote", name)


def stacked_rows(ax, rows, segs, scale, gap=0.0):
    """rows: [(label, values dict)], segs: [(key, color, legend)]; horizontal stacked bars."""
    y = list(range(len(rows)))[::-1]
    for i, (_, v) in zip(y, rows):
        left = 0.0
        for key, color, _ in segs:
            w = max(v.get(key, 0.0), 0.0) / scale
            if w > 0:
                ax.barh(i, w, left=left, height=0.62, color=color, edgecolor="white", linewidth=1.0)
            left += w
    ax.set_yticks(y)
    ax.set_yticklabels([r[0] for r in rows])
    return y


# ---------------------------------------------------------------- fig 1: main result
def fig_main():
    rows = [("B1 faithful image", "serial_faithful"), ("B2 lean image", "serial_lean"),
            ("B3 CPU delta", "serial_delta"), ("ReasonLink (HW delta)", "serial_reasonlink"),
            ("B3 + base reuse", "serial_delta_resident"), ("ReasonLink + base reuse", "serial_reasonlink_resident"),
            ("B1, replayed logits*", "serial_faithful_trace")]
    data = [(lab, med(Q, cfg)) for lab, cfg in rows]
    segs = [("nn", BLUE, "NVDLA  $T_{nn}$"), ("hand", ORANGE, "Handoff  $T_{conv}+T_{xfer}+T_{sync}$"),
            ("sat", AQUA, "SAT solve  $T_{sat}$")]
    fig, ax = plt.subplots(figsize=(7.0, 2.7))
    y = stacked_rows(ax, data, segs, 1e6)
    for i, (_, v) in zip(y, data):
        tot = (v["nn"] + v["hand"] + v["sat"]) / 1e6
        share = f"{v['share']:.1f}%" if v["share"] >= 1 else f"{v['share']:.2f}%"
        ax.text(tot + 0.03, i, f"{v['wall'] / 1e3:,.0f} ms/puzzle  ·  handoff {share}",
                va="center", fontsize=7.5, color=TEXT)
    ax.set_xlim(0, 3.2)
    ax.set_xlabel("Seconds per puzzle (median stage times, serial)")
    xgrid(ax)
    ax.legend(handles=[plt.Rectangle((0, 0), 1, 1, color=c) for _, c, _ in segs], labels=[l for *_, l in segs],
              loc="lower center", bbox_to_anchor=(0.5, 1.0), ncol=3)
    save(fig, "fig1_main_breakdown")


# ---------------------------------------------------------------- fig 2: producer rate (A4)
def fig_producer():
    xs = ["Stock driver\nNVDLA 2.44 s/puzzle\n(1 run)", "Quiet driver\nNVDLA 0.90 s/puzzle\n(median of 3)",
          "Replayed logits\nno NVDLA\n(median of 3)"]
    series = [
        ("B1 faithful", BLUE, [S["serial_faithful"], Q["serial_faithful"], Q["serial_faithful_trace"]]),
        ("B2 lean", ORANGE, [S["serial_lean"], Q["serial_lean"], None]),
        ("B3 CPU delta", AQUA, [S["serial_delta"], Q["serial_delta"], A["serial_delta_trace"]]),
        ("ReasonLink", YELLOW, [S["serial_reasonlink"], Q["serial_reasonlink"], A["serial_reasonlink_trace_w16"]]),
    ]
    fig, ax = plt.subplots(figsize=(3.5, 2.8))
    for name, color, ds in series:
        pts = [(i, statistics.median(d["handoff_share_pct"])) for i, d in enumerate(ds) if d is not None]
        ax.plot([p[0] for p in pts], [p[1] for p in pts], color=color, linewidth=2, marker="o", markersize=5,
                markeredgecolor="white", markeredgewidth=1.0, label=name)
        for x, v in pts:
            ax.annotate(f"{v:.1f}%" if v >= 1 else f"{v:.2f}%", (x, v), textcoords="offset points",
                        xytext=(0, 6 if name in ("B1 faithful", "B3 CPU delta") else -11), ha="center", fontsize=6.5, color=TEXT)
    ax.set_yscale("log")
    ax.set_ylim(0.008, 250)
    ax.yaxis.set_major_locator(LogLocator(base=10, numticks=6))
    ax.yaxis.set_minor_formatter(NullFormatter())
    ax.yaxis.set_major_formatter(FuncFormatter(lambda v, _: f"{v:g}%"))
    ax.yaxis.grid(True, color=GRID, linewidth=0.6)
    ax.set_axisbelow(True)
    ax.tick_params(axis="y", which="both", length=0)
    ax.set_xticks(range(3))
    ax.set_xticklabels(xs, fontsize=6.5)
    ax.set_xlim(-0.35, 2.35)
    ax.set_ylabel("Handoff share of serial runtime (log)")
    ax.legend(loc="lower center", bbox_to_anchor=(0.5, 1.0), ncol=2)
    save(fig, "fig2_producer_rate")


# ---------------------------------------------------------------- fig 3: ablations, fast producer
def fig_ablations():
    groups = [
        ("A1  where the delta is generated", [
            ("B3 CPU delta (per puzzle)", "serial_delta_trace"),
            ("B3 on ReasonLink's schedule (per cell)", "serial_delta_cell_trace"),
            ("ReasonLink, window 16", "serial_reasonlink_trace_w16")]),
        ("A5  ReasonLink push window", [
            ("window 1", "serial_reasonlink_trace_w1"), ("window 4", "serial_reasonlink_trace_w4"),
            ("window 81", "serial_reasonlink_trace_w81")]),
        ("A2  on-chip base reuse", [
            ("B3 + base reuse", "serial_delta_resident_trace"),
            ("ReasonLink + base reuse", "serial_reasonlink_resident_trace_w16")]),
        ("A3  double buffering (wall time only)", [
            ("B3 double-buffered", "double_delta_trace"), ("ReasonLink double-buffered", "double_reasonlink_trace_w16")]),
    ]
    segs = [("nn", BLUE, "CPU: logit write + per-cell control  $T_{nn}$"),
            ("hand", ORANGE, "Handoff  $T_{conv}+T_{xfer}+T_{sync}$"), ("sat", AQUA, "SAT solve  $T_{sat}$"),
            ("other", GRAY, "Loop overhead (wall - stages)")]
    rows, heads = [], []
    for title, items in groups:
        heads.append((len(rows), title))
        rows.append((None, None))
        for lab, cfg in items:
            v = med(A, cfg)
            if cfg.startswith("double"):
                v = {"wall": v["wall"], "double": True}
            else:
                v["other"] = v["wall"] - v["nn"] - v["hand"] - v["sat"]
            rows.append((lab, v))
    n = len(rows)
    fig, ax = plt.subplots(figsize=(7.0, 3.9))
    for idx, (lab, v) in enumerate(rows):
        y = n - 1 - idx
        if lab is None:
            continue
        if v.get("double"):
            ax.barh(y, v["wall"] / 1e3, height=0.62, color="white", edgecolor=TEXT2, hatch="////", linewidth=0.6)
        else:
            left = 0.0
            for key, color, _ in segs:
                w = max(v[key], 0.0) / 1e3
                ax.barh(y, w, left=left, height=0.62, color=color, edgecolor="white", linewidth=1.0)
                left += w
        ax.text(v["wall"] / 1e3 + 0.12, y, f"{v['wall'] / 1e3:.1f} ms", va="center", fontsize=7.5, color=TEXT)
    ax.set_yticks([n - 1 - i for i, (lab, _) in enumerate(rows) if lab is not None])
    ax.set_yticklabels([lab for lab, _ in rows if lab is not None])
    for idx, title in heads:
        ax.text(-0.01, n - 1 - idx, title, transform=ax.get_yaxis_transform(), ha="right", va="center",
                fontsize=8, fontweight="bold", color=TEXT)
    ax.set_xlim(0, 12.5)
    ax.set_ylim(-0.6, n - 0.4)
    ax.set_xlabel("Milliseconds per puzzle, replayed logits (fastest producer; median of 3 runs)")
    xgrid(ax)
    handles = [plt.Rectangle((0, 0), 1, 1, color=c) for _, c, _ in segs]
    handles.append(plt.Rectangle((0, 0), 1, 1, facecolor="white", edgecolor=TEXT2, hatch="////", linewidth=0.6))
    ax.legend(handles=handles, labels=[l for *_, l in segs] + ["Double-buffered: stages overlap"],
              loc="lower center", bbox_to_anchor=(0.45, 1.0), ncol=3)
    save(fig, "fig3_ablations_replay")


# ---------------------------------------------------------------- fig 4: bytes per update
def fig_bytes():
    rows = [("B1 faithful image", "serial_faithful"), ("B2 lean image", "serial_lean"),
            ("B3 CPU delta", "serial_delta"), ("ReasonLink (HW delta)", "serial_reasonlink")]
    vals = [Q[cfg]["bytes_moved"] for _, cfg in rows]
    fig, ax = plt.subplots(figsize=(3.5, 1.7))
    y = list(range(len(rows)))[::-1]
    ax.barh(y, vals, height=0.6, color=BLUE)
    for i, v in zip(y, vals):
        lab = f"{v / 1e6:.2f} MB" if v >= 1e6 else (f"{v / 1e3:.0f} KB" if v >= 1e4 else f"{v:,} B")
        ax.text(v * 1.3, i, lab, va="center", fontsize=7.5, color=TEXT)
    ax.set_xscale("log")
    ax.set_xlim(1e3, 1e8)
    ax.set_yticks(y)
    ax.set_yticklabels([r[0] for r in rows])
    ax.set_xlabel("Bytes written per puzzle for the solver (log)")
    xgrid(ax)
    save(fig, "fig4_update_bytes")


# ---------------------------------------------------------------- fig 5: NVDLA per cell
def fig_nvdla():
    # nvprof_summary.py: stock driver (old image, puzzles 0-19): quantize 1.71, submit 78.19 ms/cell.
    # prof_q (quiet + counters, 614 tasks): quantize 1.53, submit 28.63; driver task 21.01 =
    # wait for NVDLA 10.15 + CPU work (programming 5.65, event processing 5.37 incl. ISR, rest) 10.86;
    # outside the driver task (UMD runtime, ioctl) 28.63 - 21.01 = 7.62.
    rows = [("Stock ESP driver\n(VERBOSE=1)", {"q": 1.71, "unprof": 78.19}),
            ("Quiet driver\n(logging compiled out)", {"q": 1.53, "hw": 10.15, "drv": 10.86, "rt": 7.62})]
    segs = [("q", GRAY, "Input quantization (CPU)"), ("hw", BLUE, "Waiting for NVDLA hardware"),
            ("drv", ORANGE, "Kernel driver CPU work"), ("rt", AQUA, "User runtime outside the driver"),
            ("unprof", None, "submit(), not profiled")]
    fig, ax = plt.subplots(figsize=(7.0, 1.6))
    y = [1, 0]
    for i, (_, v) in zip(y, rows):
        left = 0.0
        for key, color, _ in segs:
            w = v.get(key, 0.0)
            if not w:
                continue
            if color is None:
                ax.barh(i, w, left=left, height=0.55, color="white", edgecolor=TEXT2, hatch="////", linewidth=0.6)
            else:
                ax.barh(i, w, left=left, height=0.55, color=color, edgecolor="white", linewidth=1.0)
            left += w
        ax.text(left + 0.8, i, f"{left:.1f} ms/cell", va="center", fontsize=7.5, color=TEXT)
    ax.annotate("≈50 ms of this is kernel logging\n(stock − quiet, same hardware)", xy=(45, 1), xytext=(45, 1),
                ha="center", va="center", fontsize=7, color=TEXT,
                bbox=dict(boxstyle="round,pad=0.25", facecolor="white", edgecolor="none"))
    ax.set_yticks(y)
    ax.set_yticklabels([r[0] for r in rows])
    ax.set_xlim(0, 90)
    ax.set_ylim(-0.5, 1.5)
    ax.set_xlabel("Milliseconds per classified cell (puzzles 0-19; quiet bar measured with driver counters)")
    xgrid(ax)
    handles = []
    for _, c, _ in segs:
        handles.append(plt.Rectangle((0, 0), 1, 1, facecolor=c or "white", edgecolor=TEXT2 if c is None else c,
                                     hatch="////" if c is None else None, linewidth=0.6))
    ax.legend(handles=handles, labels=[l for *_, l in segs], loc="lower center", bbox_to_anchor=(0.5, 1.0), ncol=5,
              fontsize=6.8, handlelength=1.2, columnspacing=1.0)
    save(fig, "fig5_nvdla_per_cell")


# ---------------------------------------------------------------- fig 6: base reuse (A2)
def fig_reuse():
    pairs = [("B3, NVDLA", Q["serial_delta"], Q["serial_delta_resident"]),
             ("ReasonLink, NVDLA", Q["serial_reasonlink"], Q["serial_reasonlink_resident"]),
             ("B3, replay", A["serial_delta_trace"], A["serial_delta_resident_trace"]),
             ("ReasonLink, replay", A["serial_reasonlink_trace_w16"], A["serial_reasonlink_resident_trace_w16"])]
    fig, (a1, a2) = plt.subplots(1, 2, figsize=(7.0, 2.1), gridspec_kw={"width_ratios": [2.2, 1]})
    y = list(range(len(pairs)))[::-1]
    h = 0.36
    for i, (lab, fresh, res) in zip(y, pairs):
        for off, d, c in ((h / 2, fresh, BLUE), (-h / 2, res, ORANGE)):
            v = d["median_us"]["T_sat"] / 1e3
            a1.barh(i + off, v, height=h - 0.04, color=c)
            a1.text(v + 0.15, i + off, f"{v:.1f} ms", va="center", fontsize=7, color=TEXT)
    a1.set_yticks(y)
    a1.set_yticklabels([p[0] for p in pairs])
    a1.set_xlim(0, 12)
    a1.set_xlabel("SAT solve per puzzle, median (ms)")
    a1.set_title("(a) Solve time", loc="left")
    xgrid(a1)
    rd = [("Fresh copy-in", Q["serial_delta"]["runs"][0]["tile_read_bytes"], BLUE),
          ("Base reuse", Q["serial_delta_resident"]["runs"][0]["tile_read_bytes"], ORANGE)]
    for i, (lab, v, c) in zip([1, 0], rd):
        a2.barh(i, v / 1e3, height=0.55, color=c)
        a2.text(v / 1e3 + 15, i, f"{v / 1e3:.0f} KB", va="center", fontsize=7, color=TEXT)
    a2.set_yticks([1, 0])
    a2.set_yticklabels([r[0] for r in rd])
    a2.set_xlim(0, 850)
    a2.set_xlabel("DRAM reads (KB/puzzle)")
    a2.set_title(f"(b) DRAM reads: -{100 * (1 - rd[1][1] / rd[0][1]):.0f}%", loc="left")
    xgrid(a2)
    fig.legend(handles=[plt.Rectangle((0, 0), 1, 1, color=BLUE), plt.Rectangle((0, 0), 1, 1, color=ORANGE)],
               labels=["Fresh copy-in", "Base reuse (+B)"], loc="upper center", ncol=2, bbox_to_anchor=(0.5, 1.02))
    fig.tight_layout(w_pad=2.5, rect=(0, 0, 0.97, 0.9))
    save(fig, "fig6_base_reuse")


if __name__ == "__main__":
    fig_main()
    fig_producer()
    fig_ablations()
    fig_bytes()
    fig_nvdla()
    fig_reuse()
