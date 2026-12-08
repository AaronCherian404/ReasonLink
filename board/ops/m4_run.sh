#!/bin/bash
# torino: Milestone 4 clean repeated board runs (P3 protocol).
#   13 configurations x 3 repeats on the held-out puzzles 100-199, in a randomized
#   order (fixed seed, recorded in ~/m2/m4/order.txt).
# Flow: program top_rl.bit, boot the 2026-12-03 image (rl_board and rl_repeats.sh
# inside, NVDLA not loaded at boot), copy the run list, start the runs with the
# NVDLA driver M4_NVDLA (stock, quiet; rl_repeats.sh loads it), watch the UART only.
# Results are copied off the board in the 45 s gap after each run (never during
# one). On a hang (no progress for M4_MAXRUN s): reprogram, reboot and resume
# with the runs not fetched yet (an NVDLA hang survives a soft reset).
# Usage (RL_PW = board root password, never stored):
#   RL_PW=... nohup ~/m2/m4_run.sh > ~/m2/m4/m4_run.out 2>&1 < /dev/null &
# Progress: tail -f ~/m2/m4/m4.log      Results: ~/m2/m4/results/
# M4_NVDLA=<driver> (default stock); M4_TAG=<name> keeps a set apart (~/m2/m4_<name>/);
# M4_PUSH=1 also copies rl_board and rl_repeats.sh (when they changed after the image).
# RL_IMAGE=<dir> (default ~/m2/image_20261203; the 11-05 backup loads the stock driver at boot).
# M4_CONFIGS="<names>" replaces the 13 main configurations (e.g. the ablation set, names as in
# rl_repeats.sh's cfg); M4_REPS=<n> repeats (default 3).
set -u
M=~/m2/m4${M4_TAG:+_$M4_TAG}
mkdir -p $M/results
. ~/esp/socs/reasonlink-vcu118/fpga-script.sh || exit 1
B=${RL_IMAGE:-$HOME/m2/image_20261203}
NVDLA=${M4_NVDLA:-stock}
BIN=${M4_BIN:-$HOME/m2/rl_build/board/build/rl_board}
SEED=${M4_SEED:-20261202}
REPS=${M4_REPS:-3}
MAXRUN=${M4_MAXRUN:-1200}
U=~/m2/uart_live.log
L=$M/m4.log
log() { echo "$(date '+%F %T') $*" | tee -a $L; }
[ -n "${RL_PW:-}" ] || { echo "RL_PW (board root password) not set"; exit 1; }
exec 9> $M/.lock
flock -n 9 || { echo "another m4_run.sh is already running"; exit 1; }
CONFIGS=${M4_CONFIGS:-"serial_faithful serial_lean serial_delta serial_delta_resident serial_reasonlink serial_reasonlink_resident serial_faithful_trace double_faithful double_lean double_delta double_delta_resident double_reasonlink double_reasonlink_resident"}

if [ ! -s $M/order.txt ]; then   # randomized within each repeat; recorded once
  python3 -c '
import random, sys
r = random.Random(int(sys.argv[1])); c = sys.argv[3].split()
for k in range(1, int(sys.argv[2]) + 1):
    r.shuffle(c)
    for x in c: print(k, x)' $SEED $REPS "$CONFIGS" > $M/order.txt
  log "order (seed $SEED): $(wc -l < $M/order.txt) runs"
fi
remaining() { while read -r rep name; do [ -s $M/results/board_${name}_r$rep.csv ] || echo "$rep $name"; done < $M/order.txt; }
fetch_run() {   # $1 = rep, $2 = config; only called in the gap after a run
  local f=board_$2_r$1
  timeout 40 ~/m2/bssh.sh "cat /root/CU_SATACCEL/rl/results/m4/$f.csv" > $M/results/$f.csv.part 2>/dev/null
  if head -1 $M/results/$f.csv.part | grep -q "^# mode="; then
    mv $M/results/$f.csv.part $M/results/$f.csv
    timeout 20 ~/m2/bssh.sh "cat /root/CU_SATACCEL/rl/results/m4/$f.out" > $M/results/$f.out 2>/dev/null
    return 0
  fi
  return 1
}

tmux has-session -t rlb 2>/dev/null || tmux new-session -d -s rlb -n uart \
  "while true; do socat -u TCP:$UART_IP:$UART_PORT - >> $U; sleep 2; done"
touch $U
for attempt in 1 2 3 4; do
  remaining > $M/remaining.txt
  [ -s $M/remaining.txt ] || break
  log "attempt $attempt: $(wc -l < $M/remaining.txt) runs left; programming top_rl.bit $(md5sum < $B/top_rl.bit | cut -c1-8)"
  (cd ~/m2 && vivado -mode batch -nojournal -log ~/m2/program_m4.log -source $B/program.tcl \
     -tclargs $FPGA_HOST $XIL_HW_SERVER_PORT xcvu9p $B/top_rl.bit > /dev/null 2>&1)
  grep -q "End of startup status: HIGH" ~/m2/program_m4.log || { log "PROGRAM FAILED (~/m2/program_m4.log)"; exit 1; }
  sleep 5
  RL_BACKUP=$B ~/m2/boot_retry.sh || { log "BOOT FAILED (~/m2/boot_retry.log)"; exit 1; }
  log "Linux up"
  sleep 15
  # a refused login would otherwise look like a hang and loop through reboots
  timeout 60 ~/m2/bssh.sh "echo login-ok" 2>&1 | grep -q login-ok \
    || { log "BOARD LOGIN FAILED: check RL_PW (board root password)"; exit 1; }
  if [ "${M4_PUSH:-0}" = 1 ]; then
    timeout 300 ~/m2/board_put_bin.sh $BIN /root/rl_board_m4 >> $L 2>&1
    timeout 60 ~/m2/board_put.sh ~/m2/rl_repeats.sh /root/rl_repeats.sh >> $L 2>&1
  fi
  timeout 60 ~/m2/board_put.sh $M/remaining.txt /root/rl_order.txt >> $L 2>&1
  off=$(wc -c < $U)
  timeout 60 ~/m2/bssh.sh "chmod +x /root/rl_board_m4; RL_NVDLA=$NVDLA nohup sh /root/rl_repeats.sh > /root/rl_repeats.out 2>&1 < /dev/null & sleep 1; echo started" >> $L 2>&1
  log "runs started (NVDLA driver $NVDLA); watching the UART (no SSH to the board except in the gaps)"
  last=$(date +%s); seen=0; new=""
  while true; do
    sleep 5
    new=$(tail -c +$((off + 1)) $U | tr -d '\r' | grep -a "^RLREP")
    n=$(printf '%s\n' "$new" | grep -c "^RLREP")
    if [ "$n" -gt "$seen" ]; then
      printf '%s\n' "$new" | sed -n "$((seen + 1)),${n}p" | while read -r line; do
        log "$line"
        set -- $line   # RLREP <uptime> end <rep> <config> rc=...
        if [ "${3:-}" = end ]; then fetch_run $4 $5 && log "fetched $5 r$4" || log "FETCH FAILED $5 r$4"; fi
      done
      seen=$n; last=$(date +%s)
    fi
    printf '%s\n' "$new" | grep -q "BATCH DONE\|CHECKS FAILED" && break
    [ $(( $(date +%s) - last )) -gt $MAXRUN ] && { log "no progress for $MAXRUN s: hang; reprogramming"; break; }
  done
done
remaining > $M/remaining.txt
log "finished: $(ls $M/results/*.csv 2>/dev/null | wc -l) of $(wc -l < $M/order.txt) runs fetched; $(wc -l < $M/remaining.txt) missing"
