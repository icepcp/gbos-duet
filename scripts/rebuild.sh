#!/bin/bash
# rebuild.sh: repack staged partitions (stage/<p> -> parts/<p>.img for each staged dir) and the disk.
set -euo pipefail
B=~/gbos-duet/build; cd $B; mkdir -p parts
# graft.sh stages the emulator's system; hybrid.sh then puts mica's framework on it. Without hybrid.sh, system_server
# crashes at every start (mica's overlay names DesktopDeviceStatePolicy, which only mica's jars have): Dec 9's first
# boot 16 build, run as graft.sh + rebuild.sh. desktop-services.jar exists only in mica's framework.
[ ! -d stage/system ] || [ -e stage/system/system/framework/desktop-services.jar ] ||
  { echo "staged system has no mica framework: run scripts/hybrid.sh after graft.sh" >&2; exit 1; }
# SELinux: the shipped policy is the staged CILs compiled, and every staged file has its file_contexts label
~/gbos-duet/scripts/sepolicy.sh check
# system_dlkm is not staged: reuse the emulator's image as-is (kernel modules match kernel-ranchu)
[ -s parts/system_dlkm.img ] || cp ~/gbos-duet/dl/emu/arm64-v8a/super/system_dlkm.img parts/system_dlkm.img
# A partition is repacked only when its staged tree changed: names, types, sizes, mtimes, modes, owners, links and
# xattrs (SELinux labels), fingerprinted into parts/<p>.manifest. Usually only vendor changes; product alone is
# 3.6 GB. The fingerprints also tell run_qemu.sh WARM=1 whether a saved first boot still fits the system partitions.
# FORCE=1 repacks everything.
manifest() { (cd "$1" && { sudo find . -printf '%P|%y|%s|%T@|%m|%U|%G|%l\n' | LC_ALL=C sort
  sudo getfattr -R -h -m - -d . 2>/dev/null; } | sha256sum | cut -c1-64); }
declare -A M; for d in stage/*/; do p=$(basename $d); [ $p = vendor ] || M[$p]=$(manifest $d); done
# Android tells an updated system by a combined fingerprint of every partition's ro.<p>.build.fingerprint
# (PackagePartitions.FINGERPRINT). Ours stay the emulator's and Dell's whatever we change, so a stick update that
# keeps /data (scripts/duet-update.sh) would look like no update: the package parser cache (keyed on that combined
# fingerprint, then on file mtimes, and some changed APKs keep their 2009 mtimes) and other upgrade-time work would
# be skipped. So vendor's fingerprint carries a content tag: its incremental gets ".g" + a hash of the system,
# system_ext and product trees. When they change, Android runs its normal post-update boot (rescan, recompile).
# ro.build.fingerprint, the one Google's services see, is left alone. A vendor-only change keeps the tag, as a
# QEMU warm boot (run_qemu.sh WARM=1) expects.
if [ -d stage/vendor ]; then
  tag=$(for p in system system_ext product; do echo "$p ${M[$p]:-none}"; done | sha256sum | cut -c1-8)
  for f in stage/vendor/build.prop stage/vendor/odm/etc/build.prop; do [ -e $f ] || continue
    # rewritten in place (keeps the inode's SELinux label) and only when it changes (keeps the mtime, so the manifest)
    sudo sed -E "s#^(ro\.(vendor|odm)\.build\.fingerprint=[^:]*:[^/]*/[^/]*/[0-9]+)(\.g[0-9a-f]{8})?:#\1.g$tag:#" $f > parts/fp.tmp
    sudo cmp -s parts/fp.tmp $f || sudo sh -c "cat parts/fp.tmp > $f"; rm -f parts/fp.tmp
    sudo grep -q -E "^ro\.(vendor|odm)\.build\.fingerprint=.*/[0-9]+\.g$tag:" $f || { echo "no content tag in $f" >&2; exit 1; }
  done
  echo "vendor fingerprint tag: g$tag"; M[vendor]=$(manifest stage/vendor/)
fi
for d in stage/*/; do p=$(basename $d); m=${M[$p]}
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
