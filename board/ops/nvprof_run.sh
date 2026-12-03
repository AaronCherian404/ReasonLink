#!/bin/bash
# torino: NVDLA time breakdown on the board (rl_nvprof.sh). Programs top_rl.bit
# from the 11-05 backup, boots, copies rl_board (RL_NVPROF split), the three
# drivers and the script, starts it detached, watches the UART only ("RLNV"
# lines), and fetches the results in one login after "BATCH DONE".
# Usage (RL_PW = board root password, never stored):
#   RL_PW=... nohup ~/m2/nvprof_run.sh > ~/m2/nvprof/run.out 2>&1 < /dev/null &
# Log: ~/m2/nvprof/nvprof.log   Results: ~/m2/nvprof/results/
set -u
D=~/m2/nvprof; mkdir -p $D/results
L=$D/nvprof.log; U=~/m2/uart_live.log
log() { echo "$(date '+%F %T') $*" | tee -a $L; }
[ -n "${RL_PW:-}" ] || { echo "RL_PW (board root password) not set"; exit 1; }
. ~/esp/socs/reasonlink-vcu118/fpga-script.sh || exit 1
B=${RL_BACKUP:-$HOME/m2/backup_reasonlink_20261105}
BIN=${NVPROF_BIN:-$HOME/m2/rl_build/board/build/rl_board}
P=~/m2/nvdla_prof
strip_ko() { riscv64-unknown-linux-gnu-strip --strip-debug -o $D/$2 $1; }
strip_ko $P/verbose/kmd/port/linux/opendla.ko opendla_prof_v.ko
strip_ko $P/quiet/kmd/port/linux/opendla.ko opendla_prof_q.ko
strip_ko ~/m2/nvdla_quiet/kmd/port/linux/opendla.ko opendla_quiet.ko
log "files: rl_board $(md5sum < $BIN | cut -c1-8); $(cd $D && md5sum opendla_*.ko | cut -c1-8 | tr '\n' ' ')"

tmux has-session -t rlb 2>/dev/null || tmux new-session -d -s rlb -n uart \
  "while true; do socat -u TCP:$UART_IP:$UART_PORT - >> $U; sleep 2; done"
touch $U
log "programming top_rl.bit $(md5sum < $B/top_rl.bit | cut -c1-8)"
(cd ~/m2 && vivado -mode batch -nojournal -log ~/m2/program_nvprof.log -source $B/program.tcl \
   -tclargs $FPGA_HOST $XIL_HW_SERVER_PORT xcvu9p $B/top_rl.bit > /dev/null 2>&1)
grep -q "End of startup status: HIGH" ~/m2/program_nvprof.log || { log "PROGRAM FAILED"; exit 1; }
sleep 5
RL_BACKUP=$B ~/m2/boot_retry.sh || { log "BOOT FAILED (~/m2/boot_retry.log)"; exit 1; }
log "Linux up"
sleep 15
timeout 60 ~/m2/bssh.sh "echo login-ok" 2>&1 | grep -q login-ok \
  || { log "BOARD LOGIN FAILED: check RL_PW (board root password)"; exit 1; }
for f in "$BIN:/root/rl_board_nvprof" "$D/opendla_prof_v.ko:/root/opendla_prof_v.ko" \
         "$D/opendla_prof_q.ko:/root/opendla_prof_q.ko" "$D/opendla_quiet.ko:/root/opendla_quiet.ko"; do
  timeout 600 ~/m2/board_put_bin.sh "${f%%:*}" "${f##*:}" >> $L 2>&1 || { log "COPY FAILED $f"; exit 1; }
done
timeout 60 ~/m2/board_put.sh ~/m2/rl_nvprof.sh /root/rl_nvprof.sh >> $L 2>&1
off=$(wc -c < $U)
timeout 60 ~/m2/bssh.sh "nohup sh /root/rl_nvprof.sh > /root/rl_nvprof.out 2>&1 < /dev/null & sleep 1; echo started" >> $L 2>&1
log "started; watching the UART"
last=$(date +%s); seen=0
while true; do
  sleep 10
  new=$(tail -c +$((off + 1)) $U | tr -d '\r' | grep -a "^RLNV")
  n=$(printf '%s\n' "$new" | grep -c "^RLNV")
  if [ "$n" -gt "$seen" ]; then
    printf '%s\n' "$new" | sed -n "$((seen + 1)),${n}p" | while read -r line; do log "$line"; done
    seen=$n; last=$(date +%s)
  fi
  printf '%s\n' "$new" | grep -q "BATCH DONE\|CHECKS FAILED\|SWAP FAILED" && break
  [ $(( $(date +%s) - last )) -gt 900 ] && { log "no progress for 900 s: hang?"; break; }
done
sleep 5
timeout 120 ~/m2/bssh.sh 'cd /root/CU_SATACCEL/rl/results/nvprof && for f in *; do echo "=== $f"; cat "$f"; done; echo "=== /root/rl_nvprof.out"; cat /root/rl_nvprof.out; echo "=== END"' > $D/fetch.txt 2>&1
awk -v d=$D/results '/^=== /{n = $2; sub(".*/", "", n); f = d "/" n; next} f {print > f}' $D/fetch.txt
log "fetched $(ls $D/results | wc -l) files: $(ls $D/results | tr '\n' ' ')"
