#!/bin/bash
# qemu_stop.sh: shut the QEMU guest down from inside (reboot -p over the serial shell), so the overlay is consistent,
# and wait for QEMU to exit; kill it after TIMEOUT seconds (default 180).
cd ~/gbos-duet
pgrep -x qemu-system-aar >/dev/null || { echo "QEMU isn't running"; exit 0; }
timeout 30 python3 scripts/gsh.py 'reboot -p' 20 >/dev/null 2>&1
for _ in $(seq ${TIMEOUT:-180}); do pgrep -x qemu-system-aar >/dev/null || { echo "QEMU shut down cleanly"; exit 0; }; sleep 1; done
echo "QEMU still running after ${TIMEOUT:-180} s: killing it" >&2; pkill -x qemu-system-aar; sleep 3; pkill -9 -x qemu-system-aar; exit 1
