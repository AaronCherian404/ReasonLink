#!/bin/sh
# On the board: where does NVDLA's ~79 ms per LeNet task go? (2026-11-24, reworked 2026-12-03)
# ESP builds opendla.ko with VERBOSE=1 (about 470 printk calls per task); every
# earlier board run used it. A reloaded opendla never binds the device again,
# so each driver gets its own boot of the 2026-12-03 image, which leaves NVDLA
# unloaded: sh rl_nvprof.sh <driver>, one of
#   stock    /opt/nvdla/opendla_stock.ko   ESP's (VERBOSE=1)
#   prof_v   /opt/nvdla/opendla_prof_v.ko  stock + per-task cycle counters (NVPROF line in dmesg)
#   prof_q   /opt/nvdla/opendla_prof_q.ko  VERBOSE=0 + the same counters
#   quiet    /opt/nvdla/opendla_quiet.ko   VERBOSE=0, no counters (candidate for the main runs)
# rl_board runs with RL_NVPROF=1: it prints its own per-cell split (NVPROF_UMD line):
# input quantization, the runtime's submit() (ioctl + driver + NVDLA), output read.
# Puzzles 0..19 by default (the debugging set; the held-out 100..199 stay unused).
# Progress on the serial console ("RLNV ..."); no SSH needed during the runs.
# Results: results/nvprof/<name>.{csv,out,kmd}
RL=/root/CU_SATACCEL/rl
cd $RL || exit 1
DRV=${1:?usage: rl_nvprof.sh stock|prof_v|prof_q|quiet}
BIN=${RL_BIN:-/root/rl_board_m4}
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
grep -q "^opendla " /proc/modules && { say "CHECKS FAILED: opendla already loaded (boot the 2026-12-03 image)"; exit 1; }
insmod /opt/nvdla/opendla_$DRV.ko || { say "CHECKS FAILED: insmod $DRV"; exit 1; }
sa=$(/root/CU_SATACCEL/sataccel_run cnf "$RL/data/base.cnf" 1)
echo "$sa" | grep -q "^1/1 correct" && check || { say "CHECKS FAILED: driver $DRV"; exit 1; }
say "checks ok; driver $DRV $(md5sum /opt/nvdla/opendla_$DRV.ko | cut -c1-8); binary $(md5sum $BIN | cut -c1-8)"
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
case $DRV in
stock)  run stock_delta --mode serial --handoff delta ;;
prof_v) single prof_v_single
        run prof_v_delta --mode serial --handoff delta ;;   # only the last tasks' NVPROF lines survive the log
prof_q) single prof_q_single
        run prof_q_delta --mode serial --handoff delta ;;
quiet)  run quiet_delta --mode serial --handoff delta
        run quiet_reasonlink --mode serial --handoff reasonlink
        run quiet_faithful --mode serial --clear full --xfer allocated ;;
esac
say "BATCH DONE nvprof $DRV"
