#!/bin/bash
# qemu_stop.sh: shut the QEMU guest down from inside (reboot -p over the serial shell), so the overlay is consistent,
# and wait for QEMU to exit; kill it after TIMEOUT seconds (default 180).
# Writes build/out/clean-stop only when Android shut down by itself and the kernel logged "reboot: Power down":
# qemu_warm_save.sh refuses to save a first boot without it (a killed guest can leave /data inconsistent).
cd ~/gbos-duet; O=${QRUN:-$HOME/gbos-duet/build/out}; rm -f $O/clean-stop   # QRUN: a second guest (run_qemu.sh)
pat="^qemu-system-aarch64 .*path=$O/serial.sock"; alive() { pgrep -f "$pat" >/dev/null; }
alive || { echo "QEMU isn't running"; exit 1; }
timeout 30 python3 scripts/gsh.py 'reboot -p' 20 >/dev/null 2>&1
for _ in $(seq ${TIMEOUT:-180}); do
  if ! alive; then
    if grep -a -q 'reboot: Power down' $O/serial.log; then date -u > $O/clean-stop; echo "QEMU shut down cleanly"; exit 0; fi
    echo "QEMU exited without the kernel's power-down line: not a clean shutdown" >&2; exit 1
  fi; sleep 1; done
echo "QEMU still running after ${TIMEOUT:-180} s: killing it (not a clean shutdown)" >&2
pkill -f "$pat"; sleep 3; pkill -9 -f "$pat"; exit 1
