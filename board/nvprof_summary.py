#!/usr/bin/env python3
"""Summarize the NVDLA time breakdown (board/ops/rl_nvprof.sh; 2026-11-24, extended 2026-12-03).

Usage: python3 board/nvprof_summary.py DIR [DIR_OLD]
  DIR      results/nvprof from the board: <run>.csv, <run>.out (NVPROF_UMD line),
           <run>.kmd (the driver's per-task NVPROF lines)
  DIR_OLD  optional: results/p2/board/csv, to check answers against the 11-05 runs
           on the same puzzles (board_serial_*.csv)
Per run: wall time per puzzle, NVDLA time per cell, stage medians, handoff share,
the user-side split of a classify (quantize / submit / output read) and the
driver's median per-task split (initial programming, waiting for NVDLA, event
processing, ISR, logging, register and descriptor access), in ms at 78 MHz.
"""
import csv, os, re, statistics, sys

RUNS = ['stock_delta', 'prof_v_single', 'prof_v_delta', 'prof_q_single', 'prof_q_delta',
        'quiet_delta', 'quiet_reasonlink', 'quiet_faithful']
OLD = {'delta': 'board_serial_delta.csv', 'reasonlink': 'board_serial_reasonlink.csv',
       'faithful': 'board_serial_faithful.csv'}
KMD = ['tot', 'exec', 'wait', 'proc', 'isr', 'log', 'reg', 'data']
MHZ = 78.125   # Ariane clock; the CSVs carry their own cycles_per_us


def load(path):
    with open(path) as f:
        hdr = f.readline().lstrip('# ').split()
        meta = dict(kv.split('=', 1) for kv in hdr if '=' in kv)
        rows = list(csv.DictReader(f))
    return meta, rows


def summary(meta, rows):
    mhz = float(meta['cycles_per_us'])
    ms = lambda c: c / mhz / 1000.0
    per_cell = [int(r['nn_cyc']) / int(r['givens']) for r in rows]
    med = lambda k: statistics.median(int(r[k]) for r in rows)
    handoff = statistics.median(
        (int(r['argmax_cyc']) + int(r['image_cyc']) + int(r['xfer_cyc'])) /
        (int(r['nn_cyc']) + int(r['argmax_cyc']) + int(r['image_cyc']) + int(r['xfer_cyc'])
         + int(r['sync_cyc'])) for r in rows)
    return (f"wall {ms(int(meta['wall_cycles'])) / 1000 / len(rows):.3f} s/puzzle | NVDLA/cell "
            f"{ms(statistics.median(per_cell)):.2f} ms [{ms(min(per_cell)):.2f}-{ms(max(per_cell)):.2f}] | "
            f"image {ms(med('image_cyc')):.1f} xfer {ms(med('xfer_cyc')):.2f} sat {ms(med('sat_cyc')):.2f} ms | "
            f"handoff {100 * handoff:.2f}%")


def same_answers(a, b):
    key = lambda r: (r['puzzle'], r['sat'], r['grid'], r['decisions'], r['conflicts'])
    bm = {r['puzzle']: key(r) for r in b}
    return sum(1 for r in a if bm.get(r['puzzle']) == key(r)), len(a)


def kmd(path):
    rows = []
    for line in open(path, errors='replace'):
        if 'NVPROF tot=' in line:
            rows.append({k: int(v) for k, v in re.findall(r'(\w+)=(\d+)', line.split('NVPROF', 1)[1])})
    if not rows:
        return None
    m = {k: statistics.median(r[k] for r in rows) for k in rows[0]}
    ms = lambda c: c / MHZ / 1000.0
    return (f"  driver, median of {len(rows)} tasks (ms): " +
            ' '.join(f"{k} {ms(m[k]):.2f}" for k in KMD) +
            f" | per task: {m['nirq']:.0f} irq, {m['nwake']:.0f} wakes, {m['nlog']:.0f} log calls, "
            f"{m['nreg']:.0f} reg ops ({m['reg'] / max(m['nreg'], 1):.0f} cyc each), "
            f"{m['ndata']:.0f} descriptor ops")


d = sys.argv[1]
old = sys.argv[2] if len(sys.argv) > 2 else None
for name in RUNS:
    p = os.path.join(d, f'{name}.csv')
    if os.path.exists(p):
        meta, rows = load(p)
        line = f"{name:17s} n={len(rows):3d} " + summary(meta, rows)
        if old:
            _, orows = load(os.path.join(old, OLD[name.split('_')[-1]]))
            ok, n = same_answers(rows, orows)
            line += f' | answers = 11-05: {ok}/{n}'
        print(line)
    elif not name.endswith('single'):
        print(f'{name}: missing')
        continue
    else:
        print(f'{name}')
    out = os.path.join(d, f'{name}.out')
    if os.path.exists(out):
        for l in open(out, errors='replace'):
            m = re.search(r'NVPROF_UMD cells=(\d+) quant=(\d+) submit=(\d+) out=(\d+)', l)
            if m:
                q, s, o = (int(x) / MHZ / 1000 for x in m.groups()[1:])
                print(f"  user side per cell (ms): quantize {q:.2f} submit {s:.2f} output {o:.3f}")
    k = os.path.join(d, f'{name}.kmd')
    if os.path.exists(k):
        print(kmd(k) or '  driver: no NVPROF lines')
