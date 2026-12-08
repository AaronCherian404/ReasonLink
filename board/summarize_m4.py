"""Aggregate the Milestone 4 repeated board runs (m4_run.sh: board_<config>_r<rep>.csv).

Runs summarize_board.py on each results directory (per-run checks and medians,
written to <dir>/board_summary.{md,json}), then groups the runs by configuration:
median across repeats and the min-max range of the wall time per puzzle and of
the handoff share, the median of each per-puzzle phase median, and how many
repeats passed their checks (answers identical across runs and none wrong).

Usage: python3 board/summarize_m4.py <results_dir> [<results_dir> ...]
       writes m4_summary.{md,json} into the first directory
"""
import json
import re
import subprocess
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent


def main():
    dirs = [Path(d) for d in sys.argv[1:]]
    if not dirs:
        sys.exit(__doc__)
    groups = {}
    for d in dirs:
        subprocess.run([sys.executable, str(HERE / "summarize_board.py"), str(d)], check=True,
                       stdout=subprocess.DEVNULL)
        for run, s in json.loads((d / "board_summary.json").read_text()).items():
            cfg = re.sub(r"^board_|_r\d+$", "", run)
            groups.setdefault((d.name, cfg), []).append(s)
    out, lines = {}, ["| Set | Configuration | Reps (pass) | T_nn | T_conv | T_xfer | T_sync | T_sat "
                      "| Handoff share [min-max] | ms/puzzle [min-max] | Bytes moved |",
                      "|---|---|---|---|---|---|---|---|---|---|---|"]
    for (dset, cfg), runs in sorted(groups.items()):
        wall = np.array([r["wall_us_per_puzzle"] for r in runs]) / 1e3
        share = np.array([r["handoff_share"] for r in runs]) * 100
        med = {k: float(np.median([r["median_us"][k] for r in runs])) for k in runs[0]["median_us"]}
        npass = sum(r["check"]["identical_across_runs"] and r["check"]["wrong"] == 0 for r in runs)
        out[f"{dset}/{cfg}"] = {"reps": len(runs), "pass": npass, "median_us": med,
                                "wall_ms_per_puzzle": [float(np.median(wall)), float(wall.min()), float(wall.max())],
                                "handoff_share_pct": [float(np.median(share)), float(share.min()), float(share.max())],
                                "bytes_moved": runs[0]["bytes_moved"], "runs": runs}
        lines.append(f"| {dset} | {cfg} | {len(runs)} ({npass}) | {med['T_nn']:.0f} | {med['T_conv']:.0f} | "
                     f"{med['T_xfer']:.0f} | {med['T_sync']:.0f} | {med['T_sat']:.0f} | "
                     f"{np.median(share):.2f}% [{share.min():.2f}-{share.max():.2f}] | "
                     f"{np.median(wall):.1f} [{wall.min():.1f}-{wall.max():.1f}] | {runs[0]['bytes_moved']:,} |")
    lines += ["", "T_* are medians in microseconds per puzzle (median over repeats of each run's median). "
              "Handoff share and wall time: median over repeats [min-max]. See summarize_board.py for the "
              "definitions; trace runs replay the emulator's logits instead of running NVDLA."]
    (dirs[0] / "m4_summary.md").write_text("\n".join(lines) + "\n")
    (dirs[0] / "m4_summary.json").write_text(json.dumps(out, indent=1))
    print("\n".join(lines))


if __name__ == "__main__":
    main()
