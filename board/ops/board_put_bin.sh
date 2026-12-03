#!/bin/bash
# Copy a binary onto the board over SSH (the board has no scp/tar):
#   board_put_bin.sh <file> <board path>
# One login: base64 through the session's stdin (2026-12-03). If the md5 does not
# match, fall back to 8 KB chunks, one login each (dropbear refuses very long commands).
src=$1; dst=$2
want=$(md5sum < "$src" | cut -c1-32)
got=$(base64 "$src" | BSSH_STDIN=1 ~/m2/bssh.sh "base64 -d > $dst && chmod +x $dst && md5sum $dst" | cut -c1-32)
if [ "$got" = "$want" ]; then echo "$want  $dst (one login)"; exit 0; fi
echo "stdin copy failed (got '$got'); falling back to chunks"
set -e
tmp=$(mktemp -d)
base64 -w0 "$src" | split -b 8192 - $tmp/c.
~/m2/bssh.sh "rm -f $dst.b64"
for c in $tmp/c.*; do ~/m2/bssh.sh "echo -n $(cat $c) >> $dst.b64"; done
~/m2/bssh.sh "base64 -d $dst.b64 > $dst && rm $dst.b64 && chmod +x $dst && md5sum $dst"
md5sum "$src"
rm -rf $tmp
