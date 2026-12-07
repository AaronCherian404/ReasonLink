# Milestone 4 results (board and functional model)

Copied from torino `~/m2/` on 2026-12-07 so plots and tables can be made from the
repository alone (see `PROGRESS.md`, update 2026-12-03).

## `nvprof/`: NVDLA time breakdown on the board (puzzles 0-19)
- `results/`: 2026-12-03 image (`board/ops/build_image.sh`, linux.bin 2be209e3).
  `prof_q_*` = driver with counters, logging off; `quiet_*` = logging-free driver
  (the Milestone 4 driver). `*.csv` = `rl_board` per-puzzle rows, `*.out` = its
  stdout (`NVPROF_UMD` per-cell split), `*.kmd` = per-task `NVPROF` driver lines.
- `results_oldimage_1250/`: ESP's stock driver (`VERBOSE=1`) on the 11-05 image.
- `nvprof.log`, `nvprof_oldimage_1250.log`: runner logs with the `RLNV` progress lines.

Summaries (answers compared with the 11-05 runs in `results/p2/board/csv`):

    python3 board/nvprof_summary.py results/m4/nvprof/results results/p2/board/csv
    python3 board/nvprof_summary.py results/m4/nvprof/results_oldimage_1250 results/p2/board/csv

## `boundary/`: stale-state boundary study (functional model, `sataccel_sim/run_boundary.sh`)
`sudoku_*` (1000 puzzles), `bench_*` (16 benchmark CNFs x 12), `basechange_*`
(Sudoku <-> X-Sudoku in blocks of 5, guard on/off); `*_noclean_progress.txt` give the
per-solve comparison with a fresh copy-in up to the deadlock. X-Sudoku's base comes
from `workload/sudoku_cnf.py --diagonals`.
