#!/bin/bash
# qemu_wait.sh '<guest shell condition>' [timeout s, default 1800] [poll s, default 15]: wait until the condition
# succeeds in the QEMU guest (as root, over the serial shell). Prints the guest uptime when it does. Exit 1 on
# timeout or if QEMU exits. Example: scripts/qemu_wait.sh '[ "$(getprop sys.boot_completed)" = 1 ]'
cd ~/gbos-duet; c=$1; t=${2:-1800}; p=${3:-15}; s=$(date +%s)
R=${QRUN:-$HOME/gbos-duet/build/out}   # this guest: the QEMU whose serial socket is in R (run_qemu.sh)
alive() { pgrep -f "^qemu-system-aarch64 .*path=$R/serial.sock" >/dev/null; }
while [ $(( $(date +%s) - s )) -lt $t ]; do
  alive || { echo "QEMU exited" >&2; exit 1; }
  r=$(timeout 60 python3 scripts/gsh.py "if $c; then echo GSH_OK \$(cut -d. -f1 /proc/uptime); fi" 45 2>/dev/null | grep -m1 '^GSH_OK')
  [ -n "$r" ] && { echo "condition met at guest uptime ${r#GSH_OK } s ($(( $(date +%s) - s )) s of waiting)"; exit 0; }
  sleep $p
done
echo "timeout after $t s" >&2; exit 1
