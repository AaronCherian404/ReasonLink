#!/bin/sh
# On the board: where does NVDLA's ~79 ms per LeNet task go? (2026-11-24, extended 2026-12-03)
# ESP builds opendla.ko with VERBOSE=1 (about 470 printk calls per task); every
# earlier board run used it. Drivers (all for the board's 5.1.0-gb842fcc58 kernel):
#   stock      /opt/drivers/opendla.ko (in the image; VERBOSE=1)
#   prof_v     /root/opendla_prof_v.ko  stock + per-task cycle counters (NVPROF line in dmesg)
#   prof_q     /root/opendla_prof_q.ko  VERBOSE=0 + the same counters
#   quiet      /root/opendla_quiet.ko   VERBOSE=0, no counters (candidate for the main runs)
# rl_board runs with RL_NVPROF=1: it prints its own per-cell split (NVPROF_UMD line):
# input quantization, the runtime's submit() (ioctl + driver + NVDLA), output read.
# Puzzles 0..19 by default (the debugging set; the held-out 100..199 stay unused).
# Progress on the serial console ("RLNV ..."); no SSH needed during the runs.
# Results: results/nvprof/<name>.{csv,out,kmd}
RL=/root/CU_SATACCEL/rl
cd $RL || exit 1
BIN=${RL_BIN:-/root/rl_board_nvprof}
N=${NVPROF_N:-20}
FIRST=${NVPROF_FIRST:-0}
OUT=results/nvprof
mkdir -p $OUT
ARGS="--data $RL/data --loadable $RL/rl_lenet_ip2.nvdla --first $FIRST --n $N"
dmesg -n 1
kill $(pidof klogd) 2>/dev/null
say() { echo "RLNV $(cut -d' ' -f1 /proc/uptime) $*" | tee -a /root/rl_nvprof.log > /dev/console; }
check() {
  nv=$(cd /root/NV_NVDLA && ./nvdla_runtime --loadable lenet_mnist.nvdla --image seven.pgm --rawdump > /dev/null && cat output.dimg)
  [ "$(echo $nv)" = "0 2 0 0 0 0 0 124 0 0" ]
}
sa=$(/root/CU_SATACCEL/sataccel_run cnf "$RL/data/base.cnf" 1)
echo "$sa" | grep -q "^1/1 correct" && check || { say "CHECKS FAILED: reprogram the FPGA"; exit 1; }
say "checks ok; binary $BIN $(md5sum $BIN | cut -c1-12); modules $(md5sum /root/opendla_*.ko | cut -c1-8 | tr '\n' ' ')"
swap() { rmmod opendla && insmod $1 && check || { say "MODULE SWAP FAILED $1"; exit 1; }; say "driver $1"; }
run() {   # name, rl_board options
  name=$1; shift
  dmesg -c > /dev/null
  say "start $name"
  RL_NVPROF=1 $BIN "$@" $ARGS --csv $OUT/$name.csv > $OUT/$name.out 2>&1
  rc=$?
  dmesg | grep NVPROF > $OUT/$name.kmd
  say "end $name rc=$rc $(grep NVPROF_UMD $OUT/$name.out)"
}
single() {   # 10 isolated tasks (ESP's seven.pgm), dmesg read after each one
  : > $OUT/$1.kmd
  for i in 1 2 3 4 5 6 7 8 9 10; do
    dmesg -c > /dev/null; check; dmesg | grep NVPROF >> $OUT/$1.kmd
  done
  say "single $1: $(tail -1 $OUT/$1.kmd | cut -c1-160)"
}

run stock_delta --mode serial --handoff delta
swap /root/opendla_prof_v.ko
single prof_v_single
run prof_v_delta --mode serial --handoff delta     # only the last tasks' NVPROF lines survive the log
swap /root/opendla_prof_q.ko
single prof_q_single
run prof_q_delta --mode serial --handoff delta
swap /root/opendla_quiet.ko
run quiet_delta --mode serial --handoff delta
run quiet_reasonlink --mode serial --handoff reasonlink
run quiet_faithful --mode serial --clear full --xfer allocated
say "BATCH DONE nvprof"
