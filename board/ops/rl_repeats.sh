#!/bin/sh
# On the board: clean repeated runs for Milestone 4 (P3 protocol).
#   13 configurations x 3 repeats, held-out puzzles (RL_FIRST=100, RL_N=100),
#   in the randomized order of /root/rl_order.txt ("<rep> <config>" per line,
#   generated and recorded on torino by m4_run.sh).
# Nothing here needs the network: progress goes to the serial console as
# "RLREP ..." lines (read from the UART log on torino), so nobody has to SSH
# into the board while a run is being timed. Results: results/m4/.
RL=/root/CU_SATACCEL/rl
cd $RL || exit 1
BIN=${RL_BIN:-/root/rl_board_m4}
FIRST=${RL_FIRST:-100}
N=${RL_N:-100}
OUT=results/m4
mkdir -p $OUT
dmesg -n 1
kill $(pidof klogd) 2>/dev/null
say() { echo "RLREP $(cut -d' ' -f1 /proc/uptime) $*" | tee -a /root/rl_repeats.log > /dev/console; }
# NVDLA driver: the 2026-12-03 image does not load it at boot, because a reloaded
# opendla never binds the device again (rmmod + insmod, even of the stock driver,
# leaves no /dev/dri). Load the variant RL_NVDLA (stock, quiet, prof_q, prof_v) once.
NV=${RL_NVDLA:-stock}
if grep -q "^opendla " /proc/modules; then
  NV="preloaded"   # an image that loads opendla at boot (the 11-05 one): stock
elif ! insmod /opt/nvdla/opendla_$NV.ko || [ ! -e /dev/dri ]; then
  say "CHECKS FAILED: cannot load NVDLA driver $NV"; exit 1
fi
say "nvdla driver $NV $(md5sum /opt/nvdla/opendla_$NV.ko 2>/dev/null | cut -c1-12)"

# Bring-up checks (as rl_batch.sh): stop if either accelerator is unhealthy
irqs() { awk '/sataccel/ {print $2}' /proc/interrupts; }
i0=$(irqs)
sa=$(/root/CU_SATACCEL/sataccel_run cnf "$RL/data/base.cnf" 1)
nv=$(cd /root/NV_NVDLA && ./nvdla_runtime --loadable lenet_mnist.nvdla --image seven.pgm --rawdump > /dev/null && cat output.dimg)
say "checks: sataccel [$(echo "$sa" | head -1)] irq $i0->$(irqs); nvdla seven.pgm [$(echo $nv)]"
echo "$sa" | grep -q "^1/1 correct" && [ "$(echo $nv)" = "0 2 0 0 0 0 0 124 0 0" ] \
  || { say "CHECKS FAILED: reprogram the FPGA"; exit 1; }
say "binary $BIN $(md5sum $BIN | cut -c1-12) puzzles $FIRST..$((FIRST + N - 1))"

ARGS="--data $RL/data --loadable $RL/rl_lenet_ip2.nvdla --first $FIRST --n $N"
cfg() {
  case $1 in
  serial_faithful)            echo "--mode serial --clear full --xfer allocated" ;;
  serial_lean)                echo "--mode serial --clear lean --xfer used" ;;
  serial_delta)               echo "--mode serial --handoff delta" ;;
  serial_delta_resident)      echo "--mode serial --handoff delta --resident" ;;
  serial_reasonlink)          echo "--mode serial --handoff reasonlink" ;;
  serial_reasonlink_resident) echo "--mode serial --handoff reasonlink --resident" ;;
  serial_faithful_trace)      echo "--mode serial --clear full --xfer allocated --nn trace" ;;
  double_faithful)            echo "--mode double --clear full --xfer allocated" ;;
  double_lean)                echo "--mode double --clear lean --xfer used" ;;
  double_delta)               echo "--mode double --handoff delta" ;;
  double_delta_resident)      echo "--mode double --handoff delta --resident" ;;
  double_reasonlink)          echo "--mode double --handoff reasonlink" ;;
  double_reasonlink_resident) echo "--mode double --handoff reasonlink --resident" ;;
  *)  # ablations (2026-12-07): <serial|double>_<delta|reasonlink>[_resident][_cell][_trace][_w<W>]
      #   _cell: A1's matched CPU delta (--sched cell); _trace: replayed logits instead of
      #   NVDLA (A4's fastest producer); _w<W>: W rotating NVDLA output buffers (A5)
    m=${1%%_*}
    case $m in serial|double) ;; *) echo BAD; return ;; esac
    case $1 in
    *_reasonlink*) a="--mode $m --handoff reasonlink" ;;
    *_delta*)      a="--mode $m --handoff delta" ;;
    *) echo BAD; return ;;
    esac
    case $1 in *_resident*) a="$a --resident" ;; esac
    case $1 in *_cell*)     a="$a --sched cell" ;; esac
    case $1 in *_trace*)    a="$a --nn trace" ;; esac
    case $1 in *_w[0-9]*)   a="$a --window ${1##*_w}" ;; esac
    echo "$a" ;;
  esac
}
while read rep name; do
  [ -z "$name" ] && continue
  c=$(cfg $name)
  [ "$c" = BAD ] && { say "unknown config $name"; continue; }
  f=$OUT/board_${name}_r$rep
  say "start $rep $name"
  $BIN $c $ARGS --csv $f.csv > $f.out 2>&1
  rc=$?
  say "end $rep $name rc=$rc $(tail -1 $f.out | cut -c1-150)"
  # Fetch window: torino copies the results off only now, between timed runs
  # (an SSH login costs this 78 MHz CPU 1-1.5 s; it must not land in a run)
  sleep ${RL_GAP:-45}
done < /root/rl_order.txt
say "BATCH DONE"
