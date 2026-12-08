| Set | Configuration | Reps (pass) | T_nn | T_conv | T_xfer | T_sync | T_sat | Handoff share [min-max] | ms/puzzle [min-max] | Bytes moved |
|---|---|---|---|---|---|---|---|---|---|---|
| results | double_delta | 3 (3) | 897945 | 147 | 332 | 886501 | 12542 | -1.13% [-1.14--1.13] | 923.4 [923.2-925.8] | 3,940 |
| results | double_delta_resident | 3 (3) | 894674 | 146 | 333 | 892242 | 3281 | -0.16% [-0.16--0.15] | 920.3 [920.2-920.4] | 3,940 |
| results | double_faithful | 3 (3) | 898347 | 718122 | 608692 | 2212770 | 13506 | 58.53% [58.45-58.55] | 2258.2 [2254.9-2259.9] | 5,293,556 |
| results | double_lean | 3 (3) | 897780 | 408827 | 73109 | 1365396 | 13020 | 33.65% [33.64-33.67] | 1409.1 [1407.8-1411.1] | 632,212 |
| results | double_reasonlink | 2 (2) | 898388 | 0 | 61 | 886322 | 12526 | -1.19% [-1.19--1.19] | 923.9 [923.6-924.2] | 2,948 |
| results | double_reasonlink_resident | 1 (1) | 897651 | 0 | 61 | 894665 | 3261 | -0.21% [-0.21--0.21] | 922.3 [922.3-922.3] | 2,948 |
| results | serial_delta | 3 (3) | 894634 | 147 | 332 | 513 | 10115 | 0.11% [0.11-0.11] | 930.3 [929.5-931.9] | 3,940 |
| results | serial_delta_resident | 3 (3) | 896514 | 146 | 331 | 482 | 3015 | 0.11% [0.11-0.11] | 925.6 [924.2-927.6] | 3,940 |
| results | serial_faithful | 3 (3) | 895203 | 715139 | 609012 | 703 | 10972 | 59.32% [59.31-59.36] | 2259.8 [2256.5-2260.6] | 5,293,556 |
| results | serial_faithful_trace | 3 (3) | 157 | 715101 | 607860 | 692 | 10979 | 99.17% [99.17-99.17] | 1340.1 [1339.6-1340.9] | 5,293,556 |
| results | serial_lean | 3 (3) | 895602 | 409111 | 73163 | 534 | 10652 | 34.64% [34.60-34.65] | 1415.9 [1415.0-1418.1] | 632,212 |
| results | serial_reasonlink | 3 (3) | 896074 | 0 | 61 | 506 | 10045 | 0.06% [0.06-0.06] | 931.8 [931.5-935.0] | 2,948 |
| results | serial_reasonlink_resident | 2 (2) | 896971 | 0 | 61 | 459 | 2964 | 0.06% [0.06-0.06] | 925.3 [924.9-925.8] | 2,948 |

T_* are medians in microseconds per puzzle (median over repeats of each run's median). Handoff share and wall time: median over repeats [min-max]. See summarize_board.py for the definitions; trace runs replay the emulator's logits instead of running NVDLA.
