# ReasonLink: final results package (Milestone 4)

Source material for writing the Milestone 4 report, the poster and the final paper.
Every number here comes from board runs or simulations in this repository; paths are
relative to the repository root. If a number you need is not here, do not estimate
it: say it was not measured.

Course: COMS 6998 AI-Native Computing, Fall 2026. Authors: Vayun Gupta (vg2684),
Aaron Mano Cherian (amc2535). Earlier reports: `Project Updates/` (proposal, P1, P3;
the P3 report `Project Updates/P3 Evaluation Plan/neural-symbolic-p3.tex` fixed the
Milestone 4 plan used here).

---

## 1. One-paragraph summary

ReasonLink studies the **handoff** between a neural accelerator and a symbolic (SAT)
accelerator on one FPGA SoC: turning the neural network's outputs into solver input
and moving it. On a VCU118 running an ESP SoC with NVDLA (neural) and SAT-Accel
(SAT), solving visual Sudoku, the conventional handoff (rebuild and copy the full
solver image every puzzle) is **59% of runtime** once NVDLA's driver is fixed, and
**99%** when the neural stage is removed. Sending only a compact per-puzzle update
(the "delta", 2.9-3.9 KB instead of 5.3 MB) cuts the handoff to **about 0.1%** and
makes the pipeline **2.4x faster** (2,260 → 930 ms per puzzle). Keeping the solver's
base formula on chip (base reuse) cuts the solve **3.4x** and DRAM reads by **74%**.
Generating the delta in hardware (the ReasonLink core) instead of on the CPU gives
**no wall-time gain** on this platform: the CPU's per-cell control of the core over
ESP's register bus costs as much as the CPU doing the conversion itself. Its measured
benefits are a 25% smaller update and taking the conversion off the CPU. Double
buffering and a deeper push window do not help.

---

## 2. Research question, hypotheses, verdicts

**Question.** When both stages of a neural-symbolic pipeline run on accelerators,
does the handoff become the bottleneck, and which interface mechanisms remove it?

**Intended claim (from P3).** Separating invariant constraints from per-input
predictions (compact solver-native updates plus solver state kept on chip) removes
the handoff bottleneck; overlap alone does not; the extra value of generating the
update in hardware depends on how fast the neural stage produces its outputs.

| Hypothesis | Verdict | Evidence (quiet NVDLA driver, held-out puzzles, median of 3) |
|---|---|---|
| **H1:** the full-image handoff is a large share of serial runtime, caused by rebuilding unchanged constraints, not by the size of the neural output | **Holds** | B1: image build 715 ms + transfer 609 ms vs. an 11 ms solve = 59.3% of runtime; NVDLA's output is only about 310 B of logits per puzzle. B2 (lean image) still 34.6%. Replayed logits (no NVDLA): 99.2%. |
| **H2:** double buffering hides only as much handoff as there is solve time to overlap | **Holds** | Exposed handoff when double-buffered: B1 58.5% (serial 59.3%), B2 33.7% (34.6%). The solve it can hide is 11-13 ms; image building and NVDLA submission share one CPU. |
| H3 (harder instances, crossover) | Dropped in P3 | Not studied. Do not mention as a result. |

**Mechanism verdicts.**
- Compact delta (B3 CPU or ReasonLink hardware): removes the handoff (59% → 0.06-0.11%); 2.4x end to end.
- On-chip base reuse (+B): solve 10.0 → 3.0 ms (3.4x), DRAM reads 651 → 166 KB (-74%); end to end only -0.7% while NVDLA dominates, 3.1-3.3x with the fastest producer.
- Hardware vs. CPU delta generation: tie with NVDLA (932 vs 930 ms); CPU slightly faster with the fastest producer (9.6-9.8 vs 10.0-10.1 ms). Hardware's gains: 2,948 vs 3,940 B update, no CPU conversion.
- Overlap (double buffering): under 1% with NVDLA; 8% slower with the fastest producer.
- Push window 1-81: no effect.

---

## 3. Platform and implementation (for the setup section)

- **Board:** Xilinx VCU118. **SoC:** ESP (Columbia) at **78 MHz**, Ariane RISC-V CPU running Linux 5.1.
- **Neural accelerator:** NVDLA nv_small in ESP's stock tile; int8 LeNet retrained for the task (99.2% digit accuracy); NVDLA's Linux runtime (UMD) and kernel driver (KMD, opendla).
- **SAT accelerator:** SAT-Accel (third-party HLS CDCL solver) built to RTL with **Vitis HLS only** (no v++/XRT), with our own tile shell and Linux driver, in an ESP third-party tile.
- **ReasonLink core** (`reasonlink_core.v`, inside SAT-Accel's tile): reads NVDLA's int8 logits from DRAM per cell, takes the argmax in hardware and writes the solver-native literal into an on-chip queue (up to 127 cells pending); a commit writes the per-puzzle update (2,948 B) into the solver image. CPU interface: memory-mapped registers (logit address, cell push, commit, status) over ESP's APB bus. The core converts a cell in about 85 tile cycles; one CPU push + credit costs about 18 µs over APB (P2 measurement).
- **Milestone 1** (P3 naming): hardware delta (ReasonLink). **Milestone 2** (+B): resident base: the base formula stays in SAT-Accel's on-chip memories between puzzles, and only what a solve changed is restored (literal-list tail cleanup); a guard forces a full copy-in when the base changes.
- **One bitstream** (`top_rl.bit`, md5 192946a1) runs every configuration; timing met on all endpoints (WNS +0.369 ns, WHS +0.009 ns). SoC uses about 345k LUTs and 434 URAM (45%). SAT-Accel netlist: 113,062 LUTs; with ReasonLink 117,698 (+4,636 LUTs, +4.1%); URAM unchanged.
- **Timing:** CPU `rdcycle` around each stage; SAT-Accel's own counters (busy cycles, memory-stall cycles, DRAM read beats).
- **Bugs found and fixed while bringing this up** (useful for a "lessons" paragraph): ESP's APB reads have no setup phase (our APB→AXI-Lite bridge hung on the first read); ESP's AXI socket ignores write strobes, so SAT-Accel's partial writes overwrote its results (fixed with a write-splitting adapter in the tile); ESP builds NVDLA's driver with verbose logging, costing about 50 ms per inference (Section 7).

### Workload

- Visual Sudoku: 1,000 puzzles, 24-40 givens each, digits drawn from MNIST **test** images. One base CNF (729 variables, 11,988 clauses); the classified givens become fixed decisions.
- **Held-out set for all Milestone 4 runs: puzzles 100-199** (never run on the board before; 0-99 were used for debugging). 3,184 given cells. Reference answers: 82 SAT / 18 UNSAT, from PySAT on the same predicted givens.
- Boundary study: SAT-Accel's 16 benchmark CNFs x 12 random decision sets, plus 1,000 Sudoku puzzles, plus an X-Sudoku variant (same 729 variables, +666 diagonal clauses).

### Configurations

| Name in paper | Config key in data | What it does |
|---|---|---|
| B1 faithful | `faithful` | CPU takes argmax, rebuilds SAT-Accel's full memory image the way SAT-Accel's host flow does, copies it (5,293,556 B) |
| B2 lean | `lean` | Same but builds and copies only the used regions (632,212 B) |
| B3 CPU delta | `delta` | CPU writes only the per-puzzle update into a base image loaded once (3,940 B) |
| ReasonLink (HW delta) | `reasonlink` | ReasonLink core converts logits to literals per cell; commit writes 2,948 B |
| +B (base reuse) | `*_resident` | Base formula kept on chip between puzzles; only changed state restored |
| Serial / double-buffered | `serial_*` / `double_*` | Double: the host prepares puzzle i+1 while SAT-Accel solves puzzle i |
| Replayed logits | `*_trace` | NVDLA not used: the CPU supplies the logits recorded from the int8 emulator (the fastest possible producer). For ReasonLink, the CPU writes them into NVDLA's output buffers and the core reads them as usual |
| B3 on ReasonLink's schedule (A1) | `*_delta_cell` | CPU stores each literal right after its cell is classified (ReasonLink's schedule) and writes the same 2,948 B payload |
| Push window w (A5) | `*_w<w>` | w rotating NVDLA output buffers; the CPU pushes cell i once the core has converted cell i-w |
| Stock / quiet driver (A4) | `board_stock` / `board_quiet` | NVDLA's kernel driver as ESP builds it (`VERBOSE=1`) / with logging compiled out |

### Measurement protocol

- Each run: 100 puzzles (100-199). **3 repeats** per configuration, in a randomized order (seed 20261202); the stock-driver set is **1 repeat**.
- No SSH or network access to the board while timing (P2 showed each SSH login stalls the 78 MHz CPU for 1-1.5 s); progress lines go over the UART, results are fetched in gaps between runs.
- Reported: median over repeats of each run's per-puzzle medians; ranges are min-max over repeats. **Spread between repeats (max-min over median) is under 0.5% of wall time for every NVDLA configuration** (largest 0.43%, ReasonLink w1) **and under 1.7% for the replayed-logit runs** (largest 1.65%, B3 replay, 9.8-10.0 ms).
- Metrics: wall ms per puzzle; T_nn (neural), T_conv (argmax + image build), T_xfer (copy/commit), T_sync (CPU-accelerator synchronization), T_sat (solve). Handoff = T_conv + T_xfer + T_sync.
  - Serial runs: handoff share = median over puzzles of handoff / (T_nn + handoff + T_sat).
  - Double-buffered runs: exposed handoff share = (wall - ΣT_nn - ΣT_sat) / wall. Negative means the overlap hid more than the handoff (the solve is hidden). In double-buffered runs the per-stage medians include waiting, so **compare double-buffered runs by wall time only**.
  - Caveat for ReasonLink: the CPU's per-cell push and credit wait are inside T_nn (they happen in the classify loop), not in the handoff. Compare ReasonLink with B3 by **wall time**, not by handoff share alone.
- Board time: 93 runs (39 main + 48 ablation + 6 stock), 2026-12-08/09.

---

## 4. Correctness

- **All 93 Milestone 4 board runs are correct:** every run matches the PySAT reference on 100/100 puzzles (SAT/UNSAT and grid), and answers are identical across repeats and configurations.
- NVDLA vs. the int8 emulator: 915 of 3,184 given cells have int8 logits that differ from the emulator's (915-917 depending on run), but **no predicted digit differs**: NVDLA runs give the same grids as the replayed-logit runs. The size of the logit differences was not quantified.
- Base reuse and the A1/A5 code paths were also checked off-board in the functional model (A1: identical SAT flags, grids, decisions and conflicts to B3 on puzzles 100-149).

---

## 5. Main results (quiet driver, held-out puzzles, median of 3)

Figure: `results/m4/figures/fig1_main_breakdown.{pdf,png}`; bytes: `fig4_update_bytes`.

### Serial

| Configuration | Wall ms/puzzle [min-max] | T_nn (ms) | Handoff (ms) | T_sat (ms) | Handoff share | Update bytes |
|---|---|---|---|---|---|---|
| B1 faithful | **2,259.8** [2,256.5-2,260.6] | 895.2 | 1,324.9 (build 715.1, copy 609.0) | 10.97 | **59.32%** | 5,293,556 |
| B2 lean | **1,415.9** [1,415.0-1,418.1] | 895.6 | 482.8 (build 409.1, copy 73.2) | 10.65 | **34.64%** | 632,212 |
| B3 CPU delta | **930.3** [929.5-931.9] | 894.6 | 0.99 | 10.11 | 0.11% | 3,940 |
| ReasonLink | **931.8** [931.5-935.0] | 896.1 | 0.57 | 10.04 | 0.06% | 2,948 |
| B3 + base reuse | **925.6** [924.2-927.6] | 896.5 | 0.96 | 3.02 | 0.11% | 3,940 |
| ReasonLink + base reuse | **924.9** [924.0-925.8] | 896.6 | 0.52 | 2.96 | 0.06% | 2,948 |
| B1, replayed logits | **1,340.1** [1,339.6-1,340.9] | 0.16 | 1,323.7 | 10.98 | **99.17%** | 5,293,556 |

Speedups: B1 → B3/ReasonLink **2.43x**; B2 → B3/ReasonLink **1.52x**; B1 → B2 1.60x.
Update size: delta is 1,343x (B3) / 1,796x (ReasonLink) smaller than B1; ReasonLink's update is 25% smaller than B3's.

### Double-buffered (A3 with NVDLA; compare by wall time)

| Configuration | Wall ms/puzzle | vs. serial | Exposed handoff share |
|---|---|---|---|
| B1 faithful | 2,258.2 | -0.1% | 58.53% |
| B2 lean | 1,409.1 | -0.5% | 33.65% |
| B3 CPU delta | 923.4 | -0.7% | -1.13% (solve hidden) |
| ReasonLink | 923.6 | -0.9% | -1.19% |
| B3 + base reuse | 920.3 | -0.6% | -0.16% |
| ReasonLink + base reuse | 922.3 | -0.3% | -0.21% |

### SAT-Accel memory behavior (A2)

- DRAM reads per puzzle: 650,656 B (fresh copy-in) → 165,952 B (base reuse): **-74.5%**.
- SAT-Accel memory-stall share of busy time: 98.0% (fresh) → 90.1% (base reuse, NVDLA runs) / 77-79% (base reuse, replayed logits). The solver is memory-bound.
- Solve time: B3 10.11 → 3.02 ms (3.35x), ReasonLink 10.04 → 2.96 ms (3.39x).
- Figure: `fig6_base_reuse`.

---

## 6. Ablations

### A4: producer rate (does the handoff matter as the neural stage gets faster?)

Figure: `fig2_producer_rate`. Serial handoff share; NVDLA time per puzzle in the header.

| Handoff | Stock driver (NVDLA 2.44 s/puzzle, 1 run) | Quiet driver (0.90 s, 3 runs) | Replayed logits (no NVDLA, 3 runs) |
|---|---|---|---|
| B1 faithful | 35.08% (3,851 ms) | 59.32% (2,260 ms) | 99.17% (1,340 ms) |
| B2 lean | 16.37% (2,999 ms) | 34.64% (1,416 ms) | not run |
| B3 CPU delta | 0.04% (2,516 ms) | 0.11% (930 ms) | 6.85% (9.8 ms) |
| ReasonLink | 0.03% (2,531 ms) | 0.06% (932 ms) | 5.57% (10.1 ms, window 16) |

Reading: as the producer gets faster, the full-image handoff goes from a third of the
run to nearly all of it; the delta handoffs stay small but become visible (5-7% of a
fresh solve, 18-25% of a base-reuse solve). Speedup of the delta over B1 grows from
1.53x (stock) to 2.43x (quiet) to 137x (replayed: 1,340 vs 9.8 ms).
Stock-driver double-buffered: B1 3,842.9 ms (exposed 34.40%), ReasonLink 2,530.0 ms.

### A1: where the delta is generated (matched CPU control)

| Producer | B3 CPU delta (per puzzle) | B3 on ReasonLink's schedule (per cell, same 2,948 B) | ReasonLink |
|---|---|---|---|
| NVDLA (quiet), serial | 930.3 ms | 930.3 ms | 931.8 ms |
| NVDLA (quiet), double | 923.4 ms | 924.2 ms | 923.6 ms |
| Replayed logits, serial | 9.8 ms | **9.6 ms** | 10.1 ms (w16) |

Stage detail with replayed logits (ms per puzzle): B3 per-cell schedule T_nn 0.21 + commit 0.03 + sync 0.40; ReasonLink T_nn 0.55 (CPU writes logits and pushes each cell) + commit 0.08 + sync 0.43.
Reading: with NVDLA all three are within 0.2%. With the fastest producer the CPU on
ReasonLink's schedule is the fastest; ReasonLink's per-cell push over APB costs more
than the CPU's own conversion. **The hardware core does not win on wall time here.**
Its win is a smaller update (2,948 vs 3,940 B) and a CPU free of conversion work.

### A5: push window (queue depth)

| Producer | w = 1 | w = 4 | w = 16 | w = 81 |
|---|---|---|---|---|
| Replayed logits | 10.0 ms | 10.1 ms | 10.1 ms | 10.0 ms |
| NVDLA (quiet) | 931.9 ms | 935.2 ms | 937.1 ms | 937.0 ms |

Reading: no effect with replayed logits (the core converts a cell faster than the CPU
pushes the next, so the queue never fills); with NVDLA, windows above 1 cost about
0.5% (NVDLA's output tensor is rebound before every submit). The planned per-cell vs.
per-puzzle commit comparison was **not run** (not implemented); the window sweep
already shows per-cell control dominates.

### A2: base reuse with the fastest producer

| | Fresh | Base reuse | Speedup |
|---|---|---|---|
| B3, wall | 9.8 ms | 3.0 ms | 3.3x |
| ReasonLink (w16), wall | 10.1 ms | 3.2 ms | 3.1x |
| B3, T_sat | 8.15 ms | 1.35 ms | 6.0x |
| ReasonLink, T_sat | 8.03 ms | 1.29 ms | 6.2x |

With base reuse the handoff becomes 24.9% (B3) / 17.6% (ReasonLink) of the run.

### A3: double buffering with the fastest producer

B3 10.6 ms (serial 9.8), ReasonLink 10.6 ms (serial 10.1): overlap makes it **slower**
(SAT-Accel's solve grows from 8.1 to 9.3 ms when the CPU works in parallel: shared
memory contention).

Figure for A1/A5/A2/A3: `fig3_ablations_replay`.

---

## 7. Why the neural stage was slow: NVDLA per-cell breakdown

Figure: `fig5_nvdla_per_cell`. Puzzles 0-19, measured 2026-12-03
(`results/m4/nvprof/`, `board/nvprof_summary.py`).

| Per classified cell | Stock ESP driver (VERBOSE=1) | Quiet driver (logging compiled out) |
|---|---|---|
| Total NVDLA time per cell | 80.0 ms | 29.1 ms (30.3 ms with profiling counters) |
| Input quantization (CPU) | 1.71 ms | 1.53 ms |
| `submit()` | 78.2 ms | 27.5 ms (28.6 with counters) |
|  of which: waiting for NVDLA hardware | not profiled | 10.15 ms |
|  of which: kernel driver CPU work (programming 5.65, event processing 5.37, other) | not profiled | 10.86 ms |
|  of which: user runtime outside the driver task | not profiled | 7.62 ms |
| Wall per puzzle (B3) | 2.47 s | 0.91 s |

- The difference (about 50 ms per cell) is kernel logging: ESP builds the driver with `VERBOSE=1`, and its scheduler formats about 470-518 log messages per inference on the 78 MHz CPU even with the console silenced.
- Per inference the driver handles 10 interrupts, 676 register accesses (44 cycles each, 0.38 ms in total) and 41 descriptor reads/writes (69 µs each, 2.8 ms: each maps a DMA buffer).
- NVDLA hardware itself is about 10 ms per inference (2.3 M MACs; nv_small, 64 MAC/cycle, 78 MHz, no on-chip SRAM, 433 KB of weights read per task). Even with the quiet driver, **two thirds of NVDLA's per-cell time is CPU software**.
- Unexplained: 7.6 ms per cell outside the driver task. NVDLA's runtime reloads the dependency graph from the loadable on every `submit()` (found in `Runtime::submitInternal`); likely part of it, not measured.
- Consequence: the quiet driver made the whole pipeline 2.7x faster (2,516 → 930 ms, B3) and raised B1's handoff share from 35% to 59%.

---

## 8. Boundary case: stale on-chip state under base reuse

Functional model of SAT-Accel (`sataccel_sim/`, results in `results/m4/boundary/`).
Base reuse is correct only if everything a solve changed on chip is undone.

| Case | Result |
|---|---|
| Sudoku 1,000, cleanup on | 1000/1000 resident solves equal to a fresh copy-in |
| Sudoku, cleanup off | 103 resident solves equal to fresh although 92 had stale tails; then the solver **deadlocks** at solve 104 |
| 16 benchmarks x 12, cleanup on (incl. `hole7`, 17,752 conflicts) | 192/192 equal to fresh (54 SAT, 138 UNSAT, 23,765 conflicts in total) |
| Benchmarks, cleanup off | quinn 12/12, then **deadlock** at aim50's first resident solve |
| Base change Sudoku ↔ X-Sudoku (blocks of 5, 200 solves), guard on | 200/200 equal to fresh; 39 base changes forced a full copy-in, 160 solves resident |
| Same, guard off | **76/200 wrong, silently**: solvable Sudoku puzzles reported UNSAT (X-Sudoku's diagonal clauses still on chip); no error, no hang |

Earlier (P3): without the literal-list tail cleanup, stale learned entries survive in
33/999 Sudoku and 62/176 benchmark runs. Reading: the cleanup prevents a **hang**, the
base-change guard prevents **silent wrong answers**. Both are needed for base reuse.

---

## 9. Failure cases and robustness

- **No NVDLA hangs** in 87 runs with the quiet driver and no SSH during timing. (P2 had 2 hangs, both while the board was polled over SSH.)
- **One kernel crash in 12 windowed NVDLA runs** (w > 1, i.e. rotating NVDLA output buffers): `serial_reasonlink_w81` repeat 3, 37 s into the run, a kernel `Oops` (NULL pointer + 8 load fault) in the `rl_board` process context, most likely inside NVDLA's driver module. The runner detected no progress for 20 min, reprogrammed the FPGA and reran; the rerun passed. 0 crashes in the other 81 runs.
- Lab-side interruptions (UART server and FPGA programming server restarts, a host reboot) stopped the queue twice; the runner resumes missing runs, so no data was lost. Not counted as failures of the system.

---

## 10. Limitations and what NOT to claim

- Do **not** claim ReasonLink is faster than the CPU delta: it ties with NVDLA and is 3-5% slower with the fastest producer.
- Do **not** claim double buffering or a deeper push window helps on this platform.
- **Not measured:** energy or power; NVDLA utilization beyond the per-task wait time; the size of NVDLA-vs-emulator logit differences; lean (B2) with replayed logits; per-cell vs. per-puzzle commit granularity; harder SAT workloads (H3 dropped).
- One workload (visual Sudoku, 9x9) with one base formula; the base-reuse benefit depends on the base being large relative to the per-puzzle update.
- 78 MHz FPGA prototype: absolute times are slow; ratios and shares are the transferable results. The CPU is in the loop for every NVDLA inference and every ReasonLink push; there is no direct NVDLA→ReasonLink path (both go through DRAM, separate tiles).
- The stock-driver set is a single repeat (NVDLA repeats elsewhere vary by under 0.5%).
- Handoff share for ReasonLink excludes its per-cell push cost (counted in T_nn); use wall time to compare.

---

## 11. Suggested storyline (paper / poster)

1. Neural-symbolic pipelines put two accelerators back to back; the handoff between them is usually ignored.
2. On a real SoC, the conventional handoff is 59% of runtime (99% without the neural stage) because the solver image is rebuilt every input, not because the neural output is big (about 310 B of logits per puzzle).
3. Fix 1, compact delta: 5.3 MB → 2.9-3.9 KB per puzzle, handoff → 0.1%, 2.4x end to end.
4. Fix 2, keep the base on chip: solve 3.4x faster, DRAM reads -74%; correct only with cleanup + a base-change guard (boundary study: otherwise deadlocks or silent wrong answers).
5. Hardware delta generation (ReasonLink core): correct and small (+4.1% LUTs), but no wall-time win because per-cell CPU control over the register bus costs as much as converting in software: the interface's control path, not its datapath, is the bottleneck.
6. The producer's speed decides how much any of this matters: fixing NVDLA's driver logging (80 → 29 ms per cell) alone raised the handoff share from 35% to 59%.
7. Lesson: remove rebuilding of invariant state first; move conversion into hardware only with a control path that does not need the CPU per item (e.g. the core reading NVDLA's completion or a whole puzzle's outputs directly).

Key numbers for a poster banner: **59% → 0.1% handoff**, **2.4x faster**, **5.3 MB → 2.9 KB**, **solve 3.4x faster, -74% DRAM reads**, **93/93 board runs correct**.

---

## 12. Figures

All in `results/m4/figures/` as PDF (vector, for LaTeX) and PNG (300 dpi). Regenerate
with `python3 results/m4/figures/make_m4_figures.py` (reads the summaries below).

| File | Shows | Suggested caption |
|---|---|---|
| `fig1_main_breakdown` | Serial stage breakdown, 7 configurations | Median per-puzzle stage times on the board (quiet NVDLA driver, puzzles 100-199, 3 repeats). Labels: wall time and handoff share. The solve (11 ms or less) is a sliver at this scale. *B1 with replayed logits: NVDLA replaced by recorded logits. |
| `fig2_producer_rate` | Handoff share vs. producer speed (A4), log scale | Handoff share of serial runtime as the neural stage gets faster: stock NVDLA driver, quiet driver, replayed logits. B2 was not run with replay. |
| `fig3_ablations_replay` | A1, A5, A2, A3 with replayed logits | Per-puzzle time with the fastest producer. A1: the CPU on ReasonLink's schedule matches or beats the core; A5: the push window has no effect; A2: base reuse 3.1-3.3x; A3: double buffering is slower. |
| `fig4_update_bytes` | Bytes written per puzzle, log scale | Per-puzzle solver update: 5.29 MB (B1), 632 KB (B2), 3,940 B (B3), 2,948 B (ReasonLink). |
| `fig5_nvdla_per_cell` | NVDLA per-cell time, stock vs. quiet driver | NVDLA time per classified cell. Logging in ESP's driver costs about 50 ms; with it removed, two thirds of the remaining time is CPU software. |
| `fig6_base_reuse` | Solve time and DRAM reads, fresh vs. base reuse | Base reuse: solve 3.4x (NVDLA) to 6x (replay) faster, SAT-Accel DRAM reads -74%. |

Existing diagram from P3 (pipeline and handoff paths): `Project Updates/P3 Evaluation Plan/figures/pipeline-diagram.png`.

---

## 13. Data and reproduction

| What | Where |
|---|---|
| Main runs (39) | `results/m4/board_quiet/results/` (`board_<cfg>_r<n>.csv` per-puzzle rows, `.out` stdout, `m4_summary.{md,json}`), runner log `results/m4/board_quiet/m4.log`, run order `order.txt` |
| Ablation runs (48) | `results/m4/board_abl/` |
| Stock-driver runs (6) | `results/m4/board_stock/` |
| NVDLA profile | `results/m4/nvprof/`; `python3 board/nvprof_summary.py results/m4/nvprof/results results/p2/board/csv` |
| Boundary study | `results/m4/boundary/` |
| P2 board runs (stock driver, puzzles 0-99, single runs, some SSH-disturbed) | `results/p2/board/csv/` |
| Per-configuration summary | `python3 board/summarize_m4.py results/m4/board_quiet/results results/m4/board_abl/results results/m4/board_stock/results` |
| Run scripts | `board/ops/m4_run.sh`, `board/ops/rl_repeats.sh`, `board/ops/wait_hw_then_run.sh`; board program `board/rl_board.c` |
| Full log of decisions and runs | `PROGRESS.md` |
