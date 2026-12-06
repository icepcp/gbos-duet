#!/bin/bash
# qemu_warm_save.sh: keep the current GUEST=usb overlay (build/out/usb-test.qcow2) as the saved first boot that
# run_qemu.sh WARM=1 starts from. Run it after a cold boot reached sys.boot_completed and the guest was shut down
# (scripts/qemu_stop.sh && scripts/qemu_warm_save.sh), so Android unmounted /data. The saved state is tied to
# build/out/usb/state.txt.
set -euo pipefail
O=~/gbos-duet/build/out; OV=$O/usb-test.qcow2; IMG=$O/gbos-duet-usb.img; WB=$O/warm/usb-warm.qcow2
pgrep -x qemu-system-aar >/dev/null && { echo "QEMU is still running: scripts/qemu_stop.sh first" >&2; exit 1; }
[ -e $O/clean-stop ] || { echo "no clean shutdown recorded (build/out/clean-stop from qemu_stop.sh): not saving" >&2; exit 1; }
[ -s $OV ] && [ -s $O/usb/state.txt ] || { echo "no overlay or no build/out/usb/state.txt" >&2; exit 1; }
qemu-img check -q $OV
mkdir -p $O/warm; rm -f $WB.tmp
if [ "$(qemu-img info $OV | sed -n 's/^backing file: //p')" = "$IMG" ]; then cp --sparse=always $OV $WB.tmp
else qemu-img convert -O qcow2 -B $IMG -o backing_fmt=raw $OV $WB.tmp; fi   # flatten a warm-on-warm chain
mv $WB.tmp $WB; cp $O/usb/state.txt $O/warm/state.txt; date -u '+%Y-%m-%d %H:%M UTC' > $O/warm/saved-at.txt
echo "saved $(du -h $WB | cut -f1) first boot as $WB"
