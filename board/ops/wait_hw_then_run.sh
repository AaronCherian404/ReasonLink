#!/bin/bash
# torino: wait for the lab's hw_server (espdev:3132) to accept connections, then run
# the queued board work in order: the remaining NVDLA profile boots (nvprof_run.sh
# prof_v stock), then the M4 repeats with the logging-free driver (m4_run.sh,
# M4_NVDLA=quiet M4_TAG=quiet). RL_PW (board root password) comes from the env,
# never stored. Run it while an SSH session to torino stays open (torino kills a
# user's jobs when the last login ends).
# Usage: RL_PW=... nohup ~/m2/wait_hw_then_run.sh > ~/m2/wait_hw.out 2>&1 < /dev/null &
# Log: ~/m2/wait_hw.log   WAIT_MAX=<s> (default 8 h)
set -u
L=~/m2/wait_hw.log
log() { echo "$(date '+%F %T') $*" | tee -a $L; }
[ -n "${RL_PW:-}" ] || { echo "RL_PW (board root password) not set"; exit 1; }
. ~/esp/socs/reasonlink-vcu118/fpga-script.sh > /dev/null 2>&1 || exit 1
exec 9> ~/m2/.wait_hw.lock; flock -n 9 || { echo "another wait_hw_then_run.sh is running"; exit 1; }
start=$(date +%s); max=${WAIT_MAX:-28800}
log "waiting for hw_server $FPGA_HOST:$XIL_HW_SERVER_PORT"
until timeout 5 bash -c "</dev/tcp/$FPGA_HOST/$XIL_HW_SERVER_PORT" 2>/dev/null; do
  [ $(( $(date +%s) - start )) -gt $max ] && { log "gave up after $max s"; exit 1; }
  sleep 60
done
log "hw_server is up; waiting 60 s, then the profile boots"
sleep 60
~/m2/nvprof_run.sh prof_v stock > ~/m2/nvprof/run.out 2>&1 < /dev/null
log "nvprof_run.sh exit $? ($(tail -1 ~/m2/nvprof/nvprof.log))"
M4_NVDLA=quiet M4_TAG=quiet ~/m2/m4_run.sh > ~/m2/m4_quiet_run.out 2>&1 < /dev/null
log "m4_run.sh quiet exit $? ($(tail -1 ~/m2/m4_quiet/m4.log 2>/dev/null))"
