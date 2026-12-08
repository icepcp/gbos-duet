#!/bin/bash
# qemu_warm_save.sh: keep the current GUEST=usb overlay (build/out/usb-test.qcow2) as the saved first boot that
# run_qemu.sh WARM=1 starts from. Run it after a cold boot reached sys.boot_completed and the guest was shut down
# (scripts/qemu_stop.sh && scripts/qemu_warm_save.sh), so Android unmounted /data. The saved state is tied to
# build/out/usb/state.txt.
# The saved file holds only the data partitions (metadata, userdata, gbos_logs): KERN-A, vbmeta and super always
# come from the current image. A guest never writes them, but a data-keeping update through qemu-nbd
# (duet-update.sh) does, and a saved copy of those would hide every later build's system behind the old one
# (Dec 7: vendor read back as a mix of two builds, "corrupted xattr block"). So anything the overlay holds before
# the end of super is dropped. `qemu_warm_save.sh --strip` does only that, to the saved file.
set -euo pipefail
O=~/gbos-duet/build/out; OV=${OVERLAY:-$O/usb-test.qcow2}; IMG=$O/gbos-duet-usb.img; WB=$O/warm/usb-warm.qcow2
C=${QRUN:-$O}   # where qemu_stop.sh left clean-stop (QRUN: a second guest, run_qemu.sh)

# strip <qcow2 over $IMG>: rewrite it with only its own clusters from the end of super on
strip() {
  local f=$1 e ranges a b
  e=$(( ($(sgdisk -i 3 $IMG | awk '/Last sector/{print $3}') + 1) * 512 ))   # end of super, bytes
  ranges=$(qemu-img map --output=json "$f" | python3 -I -c '
import json, sys
e = int(sys.argv[1]); top = [r for r in json.load(sys.stdin) if r["depth"] == 0]
if not any(r["start"] < e for r in top): sys.exit(0)            # nothing to drop
for r in top:
    s, t = max(r["start"], e), r["start"] + r["length"]
    if t > s: print(s, t - s)
print("strip")' $e)
  [ -n "$ranges" ] || return 0
  qemu-img create -q -f qcow2 -b $IMG -F raw "$f.new"
  sudo modprobe nbd max_part=0
  sudo qemu-nbd -r -c /dev/nbd14 -f qcow2 "$f" && sudo qemu-nbd -c /dev/nbd15 -f qcow2 "$f.new" || {
    sudo qemu-nbd -d /dev/nbd14 >/dev/null 2>&1 || true; rm -f "$f.new"; echo "qemu-nbd failed" >&2; return 1; }
  echo "$ranges" | grep -v '^strip$' | while read -r a b; do
    sudo dd if=/dev/nbd14 of=/dev/nbd15 bs=1M iflag=skip_bytes,count_bytes oflag=seek_bytes skip=$a seek=$a count=$b \
      conv=notrunc status=none; done
  sync; sudo qemu-nbd -d /dev/nbd15 >/dev/null; sudo qemu-nbd -d /dev/nbd14 >/dev/null
  for _ in $(seq 30); do pgrep -f "qemu-nbd .*$f" >/dev/null || break; sleep 1; done   # -d returns before it exits
  qemu-img check -q "$f.new"; mv "$f.new" "$f"
  echo "dropped the overlay's KERN-A..super clusters (from a stick update): only the data partitions kept"
}

if [ "${1:-}" = --strip ]; then
  pgrep -x qemu-system-aar >/dev/null && { echo "QEMU is running: stop it first" >&2; exit 1; }
  [ -s $WB ] || { echo "no saved first boot ($WB)" >&2; exit 1; }
  [ "$(qemu-img info $WB | sed -n 's/^backing file: //p')" = "$IMG" ] || { echo "$WB isn't on $IMG" >&2; exit 1; }
  strip $WB; echo "now $(du -h $WB | cut -f1): $WB"; exit 0
fi

pgrep -x qemu-system-aar >/dev/null && { echo "QEMU is still running: scripts/qemu_stop.sh first" >&2; exit 1; }
[ -e $C/clean-stop ] || { echo "no clean shutdown recorded ($C/clean-stop from qemu_stop.sh): not saving" >&2; exit 1; }
[ -s $OV ] && [ -s $O/usb/state.txt ] || { echo "no overlay or no build/out/usb/state.txt" >&2; exit 1; }
qemu-img check -q $OV
mkdir -p $O/warm; rm -f $WB.tmp
cp --sparse=always $OV $WB.tmp
# A longer chain (a warm boot's overlay on the saved file, or a test chain): bring everything that differs from the
# image into this one file. Safe-mode rebase does exactly that. Not `qemu-img convert -B`: it copies only the top
# layer and silently drops the layers between (Dec 7: a save lost the first boot's metadata partition writes, and
# the next boot found "corrupted xattr block" on sda4 and rebooted to the bootloader, forever).
[ "$(qemu-img info $WB.tmp | sed -n 's/^backing file: //p')" = "$IMG" ] || qemu-img rebase -f qcow2 -b $IMG -F raw $WB.tmp
strip $WB.tmp
mv $WB.tmp $WB; cp $O/usb/state.txt $O/warm/state.txt; date -u '+%Y-%m-%d %H:%M UTC' > $O/warm/saved-at.txt
echo "saved $(du -h $WB | cut -f1) first boot as $WB"
