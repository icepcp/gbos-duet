#!/bin/bash
# save_data.sh [tag]: after a clean guest shutdown, copy the metadata + userdata partitions out of out/disk.raw
# as out/keep-meta[-tag].img and out/keep-data[-tag].img, for
#   KEEP_META=$PWD/build/out/keep-meta.img KEEP_DATA=$PWD/build/out/keep-data.img scripts/rebuild.sh
# which skips the ~25 min first boot (dexopt) as long as the framework jars don't change.
# Shut the guest down first: adb shell su 0 setprop sys.powerctl shutdown
# userdata is metadata-encrypted (its key lives in metadata), so only the metadata image can be fsck'd on the
# host, and the two images must always be used as a pair.
set -euo pipefail
O=~/gbos-duet/build/out; D=$O/disk.raw; t=${1:+-$1}
pgrep -x qemu-system-aar >/dev/null && { echo "QEMU is still running: shut the guest down first" >&2; exit 1; }
part() { # part <gpt name> <out>: copy one partition, offsets in 512-byte sectors
  local n s e
  n=$(sgdisk -p $D | awk -v w="$1" '$NF==w{print $1}'); [ -n "$n" ] || { echo "no partition $1" >&2; exit 1; }
  s=$(sgdisk -i $n $D | awk '/First sector/{print $3}'); e=$(sgdisk -i $n $D | awk '/Last sector/{print $3}')
  dd if=$D of=$2 bs=512 skip=$s count=$((e - s + 1)) conv=sparse status=none
  echo "$1: sectors $s-$e -> $2 ($(du -h $2 | cut -f1) used)"
}
part metadata $O/keep-meta$t.img
part userdata $O/keep-data$t.img
e2fsck -fn $O/keep-meta$t.img >/dev/null 2>&1 || { echo "metadata image does not fsck: extraction is wrong" >&2; exit 1; }
echo "metadata fsck clean"
