| Set | Configuration | Reps (pass) | T_nn | T_conv | T_xfer | T_sync | T_sat | Handoff share [min-max] | ms/puzzle [min-max] | Bytes moved |
|---|---|---|---|---|---|---|---|---|---|---|
| results | double_faithful | 1 (1) | 2441663 | 719102 | 608179 | 3754460 | 13459 | 34.40% [34.40-34.40] | 3842.9 [3842.9-3842.9] | 5,293,556 |
| results | double_reasonlink | 1 (1) | 2463403 | 0 | 63 | 2451244 | 12603 | -0.44% [-0.44--0.44] | 2530.0 [2530.0-2530.0] | 2,948 |
| results | serial_delta | 1 (1) | 2439365 | 147 | 338 | 558 | 10179 | 0.04% [0.04-0.04] | 2516.4 [2516.4-2516.4] | 3,940 |
| results | serial_faithful | 1 (1) | 2441462 | 719390 | 608637 | 709 | 10978 | 35.08% [35.08-35.08] | 3851.3 [3851.3-3851.3] | 5,293,556 |
| results | serial_lean | 1 (1) | 2439257 | 407852 | 73050 | 526 | 10586 | 16.37% [16.37-16.37] | 2999.2 [2999.2-2999.2] | 632,212 |
| results | serial_reasonlink | 1 (1) | 2458810 | 0 | 64 | 557 | 10118 | 0.03% [0.03-0.03] | 2530.9 [2530.9-2530.9] | 2,948 |

T_* are medians in microseconds per puzzle (median over repeats of each run's median). Handoff share and wall time: median over repeats [min-max]. See summarize_board.py for the definitions; trace runs replay the emulator's logits instead of running NVDLA.
