#!/usr/bin/env bash
# Resident-base boundary study (Milestone 4, 2026-12-03), functional model.
#   1/2  Sudoku, 1000 puzzles: tail cleanup on (reproduces P2) / off
#   3/4  SAT-Accel's 16 benchmarks x 12 fixed-decision sets (P2's list and seed;
#        includes hole7 with clause deletion): cleanup on / off
#   5/6  base formula changes between solves: Sudoku <-> X-Sudoku in blocks of 5,
#        first 100 puzzles: with the guard (a base change forces a full copy-in)
#        / without it (residentBase set regardless)
# Build first (from the repo root):
#   (cd sataccel_hw && bash prepare_src.sh sim)
#   (cd sataccel_sim && make BUILD=build_bnd SATACCEL=../sataccel_hw/build/src_sim build_bnd/resident_check)
# Usage: bash sataccel_sim/run_boundary.sh <data/sudoku> <out dir>
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
S=$(cd "$1" && pwd); OUT=$2; mkdir -p "$OUT"
RC=$REPO/sataccel_sim/build_bnd/resident_check
T=$REPO/third_party/FPGA25_SAT_Accel/SAT_test_cases
BENCH=()
for b in quinn.dimacs aim50.dimacs nqueens_4.dimacs nqueens_8.dimacs 4blocks.dimacs aalto.dimacs \
         sudoku_4_2_2.dimacs sudoku_6_2_3.dimacs bmc-ibm-2.dimacs bmc-ibm-5.dimacs aalto_2.dimacs \
         nqueens_3.dimacs dubois20.dimacs qg6-10.dimacs hole7_unsat.cnf aim-200-1_6-no-1.cnf; do
  f=$(find "$T" -name "$b" | head -1)
  [ -n "$f" ] || { echo "benchmark $b not found under $T"; exit 1; }
  tr -d '\r' < "$f" > "$OUT/$b"   # SAT-Accel's parser rejects CRLF
  BENCH+=("$OUT/$b")
done
python3 "$REPO/workload/sudoku_cnf.py" --diagonals --out "$OUT/base_x.cnf"
run() {   # name, env..., -- , args
  name=$1; shift
  echo "=== $name: $* ($(date +%T))"
  { echo "# resident_check $*"; /usr/bin/time -f "real %e s" env "$@"; } > "$OUT/$name.txt" 2>&1
  echo "    rc=$? $(grep -a "^PASS\|^FAIL\|^basechange\|TIMEOUT" "$OUT/$name.txt" | tail -2 | tr '\n' ' ')"
}
run sudoku_clean          RL_X=0 $RC sudoku "$S" 1000
run sudoku_noclean        RL_NO_TAIL_CLEAN=1 RL_SOLVE_TIMEOUT=120 $RC sudoku "$S" 1000
run bench_clean           RL_X=0 $RC cnf 12 1 "${BENCH[@]}"
run bench_noclean         RL_NO_TAIL_CLEAN=1 RL_SOLVE_TIMEOUT=120 $RC cnf 12 1 "${BENCH[@]}"
run basechange_guard      RL_X=0 $RC basechange 1 5 100 "$S" "$OUT/base_x.cnf"
run basechange_noguard    RL_SOLVE_TIMEOUT=120 $RC basechange 0 5 100 "$S" "$OUT/base_x.cnf"
echo "=== done ($(date +%T))"
