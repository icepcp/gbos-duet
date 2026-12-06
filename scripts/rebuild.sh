#!/bin/bash
# rebuild.sh: repack staged partitions (stage/<p> -> parts/<p>.img for each staged dir) and the disk.
set -euo pipefail
B=~/gbos-duet/build; cd $B; mkdir -p parts
# system_dlkm is not staged: reuse the emulator's image as-is (kernel modules match kernel-ranchu)
[ -s parts/system_dlkm.img ] || cp ~/gbos-duet/dl/emu/arm64-v8a/super/system_dlkm.img parts/system_dlkm.img
# A partition is repacked only when its staged tree changed: names, types, sizes, mtimes, modes, owners, links and
# xattrs (SELinux labels), fingerprinted into parts/<p>.manifest. Usually only vendor changes; product alone is
# 3.6 GB. The fingerprints also tell run_qemu.sh WARM=1 whether a saved first boot still fits the system partitions.
# FORCE=1 repacks everything.
manifest() { (cd "$1" && { sudo find . -printf '%P|%y|%s|%T@|%m|%U|%G|%l\n' | LC_ALL=C sort
  sudo getfattr -R -h -m - -d . 2>/dev/null; } | sha256sum | cut -c1-64); }
for d in stage/*/; do p=$(basename $d); m=$(manifest $d)
  if [ "${FORCE:-0}" != 1 ] && [ -s parts/$p.img ] && [ "$(cat parts/$p.manifest 2>/dev/null)" = "$m" ]; then
    echo "unchanged $p (kept parts/$p.img)"; continue; fi
  kb=$(sudo du -sk --apparent-size "$d" | cut -f1); sz=$(( kb*115/100/1024 + 48 ))
  rm -f parts/$p.img parts/$p.manifest; truncate -s ${sz}M parts/$p.img
  # reproducible: the UUID and hash seed come from the partition name, the timestamps are fixed, so the same tree
  # gives the same bytes and a small change gives a small block delta (build_usb.sh, Duet stick updates)
  u=$(printf '%s' "gbos-duet-$p" | sha256sum | sed -E 's/^(.{8})(.{4}).(.{3}).(.{3})(.{12}).*/\1-\2-4\3-a\4-\5/')
  sudo E2FSPROGS_FAKE_TIME=1767225600 mkfs.ext4 -q -F -O ^has_journal -L $p -U $u -E root_owner=0:0,hash_seed=$u \
    -d "$d" parts/$p.img; sudo chown $USER parts/$p.img
  echo "$m" > parts/$p.manifest
  echo "packed $p ${sz}M"
done
~/gbos-duet/scripts/build_qemu_disk.sh
