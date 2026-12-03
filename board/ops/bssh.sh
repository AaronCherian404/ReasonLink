#!/bin/sh
# ssh to the board root shell through the lab gateway; password from $RL_PW (never stored)
# BSSH_STDIN=1: pass this script's stdin to the remote command (a file copy in one login)
set -- -p 5508 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
  -o PreferredAuthentications=password -o NumberOfPasswordPrompts=1 root@espgate "$@"
if [ -n "${BSSH_STDIN:-}" ]; then
  DISPLAY=none SSH_ASKPASS=$HOME/m2/askpass.sh setsid -w ssh "$@"
else
  DISPLAY=none SSH_ASKPASS=$HOME/m2/askpass.sh setsid -w ssh "$@" < /dev/null
fi
