#!/bin/bash
# torino: the board run queue for the final evaluation (2026-12-08). Waits for the
# lab's hw_server (espdev:3132) to accept connections, then runs, each a
# program + boot + clean runs pass of m4_run.sh (binary cff4a474+ and
# rl_repeats.sh pushed at the start, M4_PUSH=1):
#   1. main:  the 13 M4 configurations x 3, logging-free NVDLA driver   (~2 h)
#   2. abl:   the ablation set (A1, A2, A3, A4, A5; ABL below) x 3, same driver (~1.2 h)
#   3. stock: 6 key configurations x 1 with ESP's stock driver (A4's slow producer, ~0.5 h)
# and stops at the first step that fails. RL_PW (board root password) comes from
# the env, never stored. Keep an SSH session to torino open for the whole queue
# (torino kills a user's jobs when the last login ends).
# Usage: RL_PW=... nohup ~/m2/wait_hw_then_run.sh [steps] > ~/m2/wait_hw.out 2>&1 < /dev/null &
#   steps: default "main abl stock"     Log: ~/m2/wait_hw.log   WAIT_MAX=<s> (default 12 h)
# Starts only when hw_server answers AND ~/m2/BOARD_OK exists (touch it once the lab
# confirms the FPGA is assigned to us).
set -u
L=~/m2/wait_hw.log
log() { echo "$(date '+%F %T') $*" | tee -a $L; }
[ -n "${RL_PW:-}" ] || { echo "RL_PW (board root password) not set"; exit 1; }
. ~/esp/socs/reasonlink-vcu118/fpga-script.sh > /dev/null 2>&1 || exit 1
exec 9> ~/m2/.wait_hw.lock; flock -n 9 || { echo "another wait_hw_then_run.sh is running"; exit 1; }
STEPS=${*:-main abl stock}
ABL="serial_delta_cell double_delta_cell
     serial_delta_trace serial_delta_cell_trace
     serial_reasonlink_trace_w1 serial_reasonlink_trace_w4 serial_reasonlink_trace_w16 serial_reasonlink_trace_w81
     serial_reasonlink_w1 serial_reasonlink_w4 serial_reasonlink_w16 serial_reasonlink_w81
     serial_delta_resident_trace serial_reasonlink_resident_trace_w16
     double_delta_trace double_reasonlink_trace_w16"
STOCK="serial_faithful serial_lean serial_delta serial_reasonlink double_faithful double_reasonlink"

start=$(date +%s); max=${WAIT_MAX:-43200}
log "queue: $STEPS; waiting for hw_server $FPGA_HOST:$XIL_HW_SERVER_PORT"
until timeout 5 bash -c "</dev/tcp/$FPGA_HOST/$XIL_HW_SERVER_PORT" 2>/dev/null; do
  [ $(( $(date +%s) - start )) -gt $max ] && { log "gave up after $max s"; exit 1; }
  sleep 60
done
# hw_server coming back does not mean the FPGA is ours (the lab may have given it to
# someone else): programming it then would wipe their session. Start only once
# ~/m2/BOARD_OK exists (created after the user confirms the assignment).
log "hw_server is up; waiting for ~/m2/BOARD_OK (board assignment confirmed)"
until [ -e ~/m2/BOARD_OK ]; do
  [ $(( $(date +%s) - start )) -gt $max ] && { log "gave up after $max s"; exit 1; }
  sleep 60
done
log "BOARD_OK found; starting in 60 s"
sleep 60
for step in $STEPS; do
  case $step in
  main)  env M4_TAG=quiet M4_NVDLA=quiet M4_PUSH=1 ~/m2/m4_run.sh ;;
  abl)   env M4_TAG=abl M4_NVDLA=quiet M4_PUSH=1 M4_CONFIGS="$(echo $ABL)" ~/m2/m4_run.sh ;;
  stock) env M4_TAG=stock M4_NVDLA=stock M4_PUSH=1 M4_REPS=1 M4_CONFIGS="$STOCK" ~/m2/m4_run.sh ;;
  *) log "unknown step $step"; exit 1 ;;
  esac > ~/m2/m4_$step.out 2>&1 < /dev/null
  rc=$?
  d=~/m2/m4_$([ $step = main ] && echo quiet || echo $step)
  log "$step: exit $rc; $(tail -1 $d/m4.log 2>/dev/null)"
  [ $rc = 0 ] && grep -q " 0 missing" <(tail -1 $d/m4.log) || { log "stopping the queue after $step"; exit 1; }
done
log "queue done"
