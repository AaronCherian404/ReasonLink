| Run | T_nn | T_conv | T_xfer | T_sync | T_sat | Handoff share | ms/puzzle (wall, no SSH stalls) | Bytes moved | Checks |
|---|---|---|---|---|---|---|---|---|---|
| board_double_faithful_r1 | 2441663.0 | 719101.7 | 608179.2 | 3754460.5 | 13459.5 | 34.40% | 3842.9 (3842.2) | 5,293,556 | PASS (100+0 alt, NVDLA logit diffs 915) |
| board_double_reasonlink_r1 | 2463403.1 | 0.0 | 63.2 | 2451243.7 | 12603.1 | -0.44% | 2530.0 (2529.2) | 2,948 | PASS (100+0 alt, NVDLA logit diffs 915) |
| board_serial_delta_r1 | 2439364.5 | 147.1 | 338.1 | 558.1 | 10179.0 | 0.04% | 2516.4 (2515.7) | 3,940 | PASS (100+0 alt, NVDLA logit diffs 915) |
| board_serial_faithful_r1 | 2441461.9 | 719390.1 | 608637.1 | 709.2 | 10978.0 | 35.08% | 3851.3 (3850.4) | 5,293,556 | PASS (100+0 alt, NVDLA logit diffs 915) |
| board_serial_lean_r1 | 2439257.4 | 407851.9 | 73050.5 | 526.5 | 10585.9 | 16.37% | 2999.2 (2998.4) | 632,212 | PASS (100+0 alt, NVDLA logit diffs 916) |
| board_serial_reasonlink_r1 | 2458809.8 | 0.0 | 63.8 | 557.3 | 10118.2 | 0.03% | 2530.9 (2529.5) | 2,948 | PASS (100+0 alt, NVDLA logit diffs 915) |

T_* are medians in microseconds per puzzle. Handoff share: T_handoff / T_e2e for serial runs, the exposed handoff fraction of wall time for double-buffered runs. ReasonLink's per-cell push and credit wait (about 18 us per cell) are inside T_nn. A negative exposed handoff means the solve itself was hidden behind the next puzzle's NVDLA work (wall < sum T_nn + sum T_sat): nothing of the handoff is exposed. The no-SSH-stall wall time removes, per puzzle, the NVDLA time above the run's median per cell.
