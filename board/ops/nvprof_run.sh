#!/bin/bash
# torino: NVDLA time breakdown on the board (rl_nvprof.sh), one boot per driver
# (a reloaded opendla never binds the device again). Boots the 2026-12-03 image
# (board/ops/build_image.sh: NVDLA not loaded at boot; drivers, rl_board and the
# script inside), starts `rl_nvprof.sh <driver>` detached, watches the UART only
# ("RLNV" lines) and fetches that boot's results in one login.
# Usage (RL_PW = board root password, never stored):
#   RL_PW=... nohup ~/m2/nvprof_run.sh [drivers...] > ~/m2/nvprof/run.out 2>&1 < /dev/null &
#   drivers: default prof_q quiet prof_v stock
# Log: ~/m2/nvprof/nvprof.log   Results: ~/m2/nvprof/results/
set -u
D=~/m2/nvprof; mkdir -p $D/results
L=$D/nvprof.log; U=~/m2/uart_live.log
log() { echo "$(date '+%F %T') $*" | tee -a $L; }
[ -n "${RL_PW:-}" ] || { echo "RL_PW (board root password) not set"; exit 1; }
. ~/esp/socs/reasonlink-vcu118/fpga-script.sh || exit 1
B=${RL_IMAGE:-$HOME/m2/image_20261203}
DRIVERS=${*:-prof_q quiet prof_v stock}
tmux has-session -t rlb 2>/dev/null || tmux new-session -d -s rlb -n uart \
  "while true; do socat -u TCP:$UART_IP:$UART_PORT - >> $U; sleep 2; done"
touch $U
for drv in $DRIVERS; do
  log "== $drv: programming top_rl.bit $(md5sum < $B/top_rl.bit | cut -c1-8), image $(md5sum < $B/linux.bin | cut -c1-8)"
  (cd ~/m2 && vivado -mode batch -nojournal -log ~/m2/program_nvprof.log -source $B/program.tcl \
     -tclargs $FPGA_HOST $XIL_HW_SERVER_PORT xcvu9p $B/top_rl.bit > /dev/null 2>&1)
  grep -q "End of startup status: HIGH" ~/m2/program_nvprof.log || { log "PROGRAM FAILED"; exit 1; }
  sleep 5
  RL_BACKUP=$B ~/m2/boot_retry.sh || { log "BOOT FAILED (~/m2/boot_retry.log)"; exit 1; }
  log "Linux up"
  sleep 15
  off=$(wc -c < $U)
  timeout 60 ~/m2/bssh.sh "cat /etc/rl_image.txt | head -1; nohup sh /root/rl_nvprof.sh $drv > /root/rl_nvprof.out 2>&1 < /dev/null & sleep 1; echo started" > $D/start.txt 2>&1
  grep -q started $D/start.txt || { log "BOARD LOGIN FAILED: $(head -2 $D/start.txt)"; exit 1; }
  log "started ($(head -1 $D/start.txt)); watching the UART"
  last=$(date +%s); seen=0
  while true; do
    sleep 10
    new=$(tail -c +$((off + 1)) $U | tr -d '\r' | grep -a "^RLNV")
    n=$(printf '%s\n' "$new" | grep -c "^RLNV")
    if [ "$n" -gt "$seen" ]; then
      printf '%s\n' "$new" | sed -n "$((seen + 1)),${n}p" | while read -r line; do log "$line"; done
      seen=$n; last=$(date +%s)
    fi
    printf '%s\n' "$new" | grep -q "BATCH DONE\|CHECKS FAILED" && break
    [ $(( $(date +%s) - last )) -gt 900 ] && { log "no progress for 900 s: hang?"; break; }
  done
  sleep 5
  timeout 120 ~/m2/bssh.sh 'cd /root/CU_SATACCEL/rl/results/nvprof && for f in *; do echo "=== $f"; cat "$f"; done; echo "=== rl_nvprof_'$drv'.out"; cat /root/rl_nvprof.out; echo "=== END"' > $D/fetch_$drv.txt 2>&1
  awk -v d=$D/results '/^=== /{n = $2; sub(".*/", "", n); f = d "/" n; next} f {print > f}' $D/fetch_$drv.txt
  log "fetched: $(grep -c '^=== ' $D/fetch_$drv.txt) files"
done
log "all done: $DRIVERS"
