| Set | Configuration | Reps (pass) | T_nn | T_conv | T_xfer | T_sync | T_sat | Handoff share [min-max] | ms/puzzle [min-max] | Bytes moved |
|---|---|---|---|---|---|---|---|---|---|---|
| results | double_delta_cell | 3 (3) | 897934 | 0 | 209 | 885938 | 12531 | -1.18% [-1.18--1.18] | 924.2 [922.4-924.9] | 2,948 |
| results | double_delta_trace | 3 (3) | 165 | 89 | 152 | 451 | 9299 | 10.16% [10.11-10.34] | 10.6 [10.6-10.6] | 3,940 |
| results | double_reasonlink_trace_w16 | 3 (3) | 2614 | 0 | 2900 | 428 | 9313 | -13.41% [-13.57--13.25] | 10.6 [10.6-10.6] | 2,948 |
| results | serial_delta_cell | 3 (3) | 894640 | 0 | 210 | 504 | 10096 | 0.08% [0.08-0.08] | 930.3 [930.1-931.3] | 2,948 |
| results | serial_delta_cell_trace | 3 (3) | 211 | 0 | 32 | 395 | 8061 | 4.96% [4.95-4.97] | 9.6 [9.6-9.6] | 2,948 |
| results | serial_delta_resident_trace | 3 (3) | 145 | 85 | 70 | 325 | 1353 | 24.90% [24.83-25.19] | 3.0 [2.9-3.0] | 3,940 |
| results | serial_delta_trace | 3 (3) | 147 | 86 | 95 | 415 | 8152 | 6.85% [6.73-6.99] | 9.8 [9.8-10.0] | 3,940 |
| results | serial_reasonlink_resident_trace_w16 | 3 (3) | 548 | 0 | 78 | 328 | 1288 | 17.64% [17.39-17.66] | 3.2 [3.2-3.3] | 2,948 |
| results | serial_reasonlink_trace_w1 | 3 (3) | 557 | 0 | 79 | 427 | 8069 | 5.53% [5.44-5.59] | 10.0 [10.0-10.0] | 2,948 |
| results | serial_reasonlink_trace_w16 | 3 (3) | 555 | 0 | 78 | 431 | 8034 | 5.57% [5.37-5.58] | 10.1 [10.0-10.1] | 2,948 |
| results | serial_reasonlink_trace_w4 | 3 (3) | 567 | 0 | 79 | 434 | 8034 | 5.66% [5.32-5.69] | 10.1 [10.0-10.1] | 2,948 |
| results | serial_reasonlink_trace_w81 | 3 (3) | 543 | 0 | 79 | 446 | 8036 | 5.72% [5.64-6.07] | 10.0 [10.0-10.1] | 2,948 |
| results | serial_reasonlink_w1 | 3 (3) | 896432 | 0 | 61 | 507 | 10051 | 0.06% [0.06-0.06] | 931.9 [931.1-935.1] | 2,948 |
| results | serial_reasonlink_w16 | 3 (3) | 900823 | 0 | 61 | 507 | 10050 | 0.06% [0.06-0.06] | 937.1 [934.8-937.4] | 2,948 |
| results | serial_reasonlink_w4 | 3 (3) | 899290 | 0 | 61 | 506 | 10047 | 0.06% [0.06-0.06] | 935.2 [934.3-935.5] | 2,948 |
| results | serial_reasonlink_w81 | 3 (3) | 900969 | 0 | 61 | 501 | 10052 | 0.06% [0.06-0.06] | 937.0 [936.3-938.3] | 2,948 |

T_* are medians in microseconds per puzzle (median over repeats of each run's median). Handoff share and wall time: median over repeats [min-max]. See summarize_board.py for the definitions; trace runs replay the emulator's logits instead of running NVDLA.
