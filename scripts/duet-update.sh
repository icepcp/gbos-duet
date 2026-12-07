#!/bin/bash
# duet-update.sh <gbos-duet-usb.img.zst> [/dev/sdX]: update a gbos-duet stick in place and keep Googlebook's data
# (setup, accounts, Wi-Fi, apps). Run as root from ChromeOS's VT2 on the Duet, with the stick plugged in:
#   curl -fsSL https://raw.githubusercontent.com/icepcp/gbos-duet/master/scripts/duet-update.sh | sudo bash -s -- ~/Downloads/gbos-duet-usb.img.zst
# It takes the same image file as a full write (dd), but writes only the partitions a new build changes:
# KERN-A (kernel), vbmeta and super (system, vendor, product), which sit together at the start of the stick.
# metadata, userdata and GBOS-LOGS are left as they are. build_usb.sh keeps every build's partition table identical
# (fixed sizes and GUIDs) for this; the script checks it against the stick's and refuses on any difference, so a
# stick from an older layout needs a full write. Android then boots as after a system update (rebuild.sh tags the
# vendor fingerprint, so it rescans and recompiles apps once). Afterwards it reads the written part back and checks it.
# GBOS_UPDATE_ANY_DISK=1 drops the "USB disk" check (for testing on a QEMU disk through qemu-nbd); GBOS_UPDATE_YES=1
# skips the question.
set -uo pipefail
die() { echo "duet-update: $*" >&2; exit 1; }
IMG=${1:-}; DEV=${2:-/dev/sda}
[ -n "$IMG" ] || die "usage: duet-update.sh <gbos-duet-usb.img.zst> [/dev/sdX]"
[ "$(id -u)" = 0 ] || die "run it with sudo"
[ -f "$IMG" ] || die "no file $IMG"
# Only tools ChromeOS is known to have (duet-logs.sh and the dd steps ran there): no cmp, stat or mktemp.
for t in zstd dd od sha256sum lsblk head wc tr; do command -v $t >/dev/null || die "missing tool: $t"; done
case "$DEV" in /dev/mmcblk*|/dev/nvme*) die "refusing $DEV: that's an internal disk, never the stick";; esac
[ -b "$DEV" ] || die "$DEV is not a disk"
if [ "${GBOS_UPDATE_ANY_DISK:-0}" != 1 ]; then
  [ "$(lsblk -dno TRAN "$DEV" | tr -d ' ')" = usb ] || die "$DEV is not a USB disk (lsblk -d -o NAME,SIZE,TRAN,MODEL)"
fi
T=/tmp/gbos-update.$$; rm -rf "$T"; mkdir -m 700 "$T" || die "can't make $T"; trap 'rm -rf "$T"' EXIT

# 1. Partition tables: the image's (its first 34 sectors) against the stick's
zstd -dc "$IMG" 2>/dev/null | head -c $((34*512)) > "$T/img.gpt"
[ "$(wc -c < "$T/img.gpt" | tr -d ' ')" = $((34*512)) ] || die "can't read $IMG (a .img.zst from build_usb.sh?)"
dd if="$DEV" of="$T/dev.gpt" bs=512 count=34 status=none || die "can't read $DEV"
for f in img dev; do [ "$(dd if="$T/$f.gpt" bs=1 skip=512 count=8 status=none)" = "EFI PART" ] ||
  die "no GPT on the $( [ $f = img ] && echo image || echo stick)"; done
u64() { od -An -t u8 -j "$2" -N 8 "$1" | tr -d ' '; }
u32() { od -An -t u4 -j "$2" -N 4 "$1" | tr -d ' '; }
slice() { dd if="$1" bs=1 skip=$2 count=$3 status=none | sha256sum; }   # bytes $2.. of file $1, hashed
[ "$(u64 "$T/img.gpt" 584)" = 2 ] && [ "$(u32 "$T/img.gpt" 596)" = 128 ] || die "unexpected GPT in the image"
[ "$(u64 "$T/dev.gpt" 584)" = 2 ] && [ "$(u32 "$T/dev.gpt" 596)" = 128 ] || die "unexpected GPT on the stick"
names=(KERN-A vbmeta super metadata userdata gbos_logs)
for i in 1 2 3 4 5 6; do o=$((1024 + (i-1)*128))
  # type GUID, partition GUID, first and last sector (48 bytes), and the name (72 bytes); not the attributes, where
  # depthcharge keeps KERN-A's boot tries
  [ "$(slice "$T/img.gpt" $o 48)" = "$(slice "$T/dev.gpt" $o 48)" ] &&
  [ "$(slice "$T/img.gpt" $((o+56)) 72)" = "$(slice "$T/dev.gpt" $((o+56)) 72)" ] ||
    die "partition $i (${names[$i-1]}) differs between the image and the stick: this image needs a full write (dd), which wipes the data"
done
S=$(u64 "$T/img.gpt" $((1024 + 32))); E=$(u64 "$T/img.gpt" $((1024 + 256 + 40)))   # KERN-A's first, super's last sector
[ $((S % 2048)) = 0 ] && [ $(((E + 1) % 2048)) = 0 ] && [ "$E" -gt "$S" ] || die "partitions not on MiB boundaries"
SM=$((S / 2048)); NM=$(((E + 1) / 2048 - SM))   # in MiB

# 2. The stick must not be in use: ChromeOS mounts GBOS-LOGS by itself
for p in "$DEV"?*; do [ -b "$p" ] && umount "$p" 2>/dev/null; done
grep -q "^$DEV" /proc/mounts && die "$DEV is still mounted: eject it in the Files app, or umount ${DEV}6"

echo "Stick: $DEV, $(lsblk -dno SIZE,MODEL "$DEV" | sed 's/  */ /g')"
echo "Will write KERN-A, vbmeta and super from $(basename "$IMG") ($NM MiB at $SM MiB). Your Googlebook data and logs stay."
if [ "${GBOS_UPDATE_YES:-0}" != 1 ]; then
  read -r -p "Type yes to go on: " a < /dev/tty || die "no answer"; [ "$a" = yes ] || die "stopped, nothing written"
fi

# 3. What the region should hold, write it, read it back
echo "Checking the image..."
want=$(zstd -dc "$IMG" 2>/dev/null | { dd of=/dev/null bs=1M count=$SM iflag=fullblock status=none
  dd bs=1M count=$NM iflag=fullblock status=none; } | sha256sum | cut -c1-64)
echo "Writing $NM MiB..."
zstd -dc "$IMG" 2>/dev/null | { dd of=/dev/null bs=1M count=$SM iflag=fullblock status=none
  dd of="$DEV" bs=1M seek=$SM count=$NM iflag=fullblock conv=notrunc,fsync status=progress; }
sync; blockdev --flushbufs "$DEV" 2>/dev/null
echo "Reading it back..."
got=$(dd if="$DEV" bs=1M skip=$SM count=$NM iflag=direct status=none | sha256sum | cut -c1-64)
[ "$got" = "$want" ] || die "the stick doesn't read back what was written (bad stick or port?). Try again, or do a full write."
echo "Done: the stick is updated and checked. Reboot and pick \"Boot from external disk\"."
echo "The first boot after an update takes a few minutes longer (Android updates its apps once)."
