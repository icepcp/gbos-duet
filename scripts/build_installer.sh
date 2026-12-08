#!/bin/bash
# build_installer.sh [initramfs|image]: the eMMC installer stick (docs/emmc-install.md).
#   initramfs  build/out/installer/initramfs.cpio: installer/init, static busybox (busybox-static), static cgpt
#              (sources.sh tools), gbos-keys (tools/gbos-keys.c). Uncompressed: depthcharge can't take a compressed
#              ramdisk (build_usb.sh).
#   image      (default: both) build/out/gbos-duet-installer.img (+ .img.zst, which Rufus 4.7+ writes as is):
#     1 KERN-A          the installer: our kernel + that initramfs, vboot-signed with the developer keys
#     2 PAYLOAD-KERN    Googlebook's KERN-A (from build/out/gbos-duet-usb.img: the same kernel and command line;
#                       depthcharge puts the booted partition's GUID in androidboot.boot_part_uuid)
#     3 PAYLOAD-PERM    the same with SELinux permissive (kern-a-permissive.bin; or KERN-A itself if that's permissive)
#     4 PAYLOAD-VBMETA  5 PAYLOAD-SUPER  (from the live image)
#     6 PAYLOAD-META    metadata: a fresh 16 MiB ext4 with the eMMC's own UUID
#     7 PAYLOAD-DATA    the start of userdata: 8 MiB of zeros, so Android formats userdata at its full size on first
#                       boot (the vendor fstab marks /data formattable: vendor.sh). Not an ext4: fs_mgr encrypts a
#                       mountable filesystem in place at its own size (the first QEMU test got an 8 MiB /data).
#     8 PAYLOAD-LOGS    gbos_logs: a 2 GiB ext4 "GBOS-LOGS" with the eMMC's UUID
#     9 GBOS-INSTALL    exFAT (volume label "GBOS-DUET": exFAT allows 11 characters), Microsoft basic data, so Windows opens it: README.txt, payload.txt (each payload's
#                       label, bytes and sha256: the installer checks them before writing, as Rufus doesn't read back),
#                       and later install-log.txt and copied logs
# Payload partitions have the ChromeOS "reserved" type: depthcharge never boots them and Windows leaves them alone.
set -euo pipefail
G=~/gbos-duet; B=$G/build; O=$B/out; K=$G/kernel/out; W=$O/installer; DK=/usr/share/vboot/devkeys
LIVE=${LIVE:-$O/gbos-duet-usb.img}; IMG=${IMG:-$O/gbos-duet-installer.img}
CGPT=$B/host/vboot/build/cgpt/cgpt; RESERVED=2E0A753D-9E48-43B0-8337-B15192CB1B5E
FIXED_TIME=1767225600; export SOURCE_DATE_EPOCH=$FIXED_TIME
# The installer stick's IDs, and the filesystem UUIDs the eMMC's metadata and logs get (the live stick has its own)
U_DISK=6b0d5c3e-0f4a-4e7b-9c21-7a6e1d2b5c01; U_PART=6b0d5c3e-0f4a-4e7b-9c21-7a6e1d2b5c1   # partition N: ${U_PART}N
E_META=8a6b0c2e-1d4f-4c8a-9e21-6b7d3f0a5d11
E_LOGS=5c2e8f14-7a3b-4d69-8e05-2b9c6d1f4b73

initramfs() {
  local R=$W/rootfs
  [ -x $CGPT ] || { echo "no static cgpt: scripts/sources.sh tools" >&2; exit 1; }
  file -L /bin/busybox | grep -q 'statically linked' || { echo "busybox isn't static: apt install busybox-static" >&2; exit 1; }
  sudo rm -rf $R; mkdir -p $R/bin $R/dev $R/proc $R/sys $R/tmp $R/inst $R/emlogs $W
  cp /bin/busybox $R/bin/busybox; cp $CGPT $R/bin/cgpt
  gcc -static -Os -Wall -Werror -o $R/bin/gbos-keys $G/tools/gbos-keys.c
  for a in $(busybox --list); do [ -e $R/bin/$a ] || ln -s busybox $R/bin/$a; done
  install -m 755 $G/installer/init $R/init
  for f in busybox cgpt gbos-keys; do   # the Duet's cores are ARMv8.0: no unguarded LSE atomics
    [ "$(bash $G/scripts/isa_realhits.sh $R/bin/$f | awk '{print $1}')" = 0 ] || { echo "$f: ARMv8.1 instructions" >&2; exit 1; }; done
  sudo mknod -m 600 $R/dev/console c 5 1; sudo mknod -m 666 $R/dev/null c 1 3
  (cd $R && sudo find . -mindepth 1 | sort | sudo cpio -o -H newc -R 0:0 --reproducible --quiet) > $W/initramfs.cpio
  echo "initramfs: $(( $(stat -c %s $W/initramfs.cpio) >> 10 )) KiB"
}

image() {
  [ -s $W/initramfs.cpio ] || initramfs
  [ -s $LIVE ] || { echo "missing $LIVE (build_usb.sh)" >&2; exit 1; }
  # the live image's vendor must have /data formattable (PAYLOAD-DATA is zeros): build_usb.sh's state.txt hashes the
  # fstab lines it was built with; they must be the staged ones, and those must say formattable
  local fs; fs=$(sudo grep -hE '[[:space:]]/(data|metadata)[[:space:]]' $B/stage/vendor/etc/fstab.* $B/rd/first_stage_ramdisk/fstab.* | sha256sum | cut -c1-64)
  sudo grep -q '^/dev/block/by-name/userdata .*formattable' $B/stage/vendor/etc/fstab.ranchu && grep -qx "fstab $fs" $O/usb/state.txt ||
    { echo "$LIVE wasn't built with a formattable /data: vendor.sh, rebuild.sh, build_usb.sh" >&2; exit 1; }
  local DTB=$K/arch/arm64/boot/dts/mediatek P=$W/payload; rm -rf $P; mkdir -p $P
  # 1. the installer's kernel partition: as build_usb.sh's, with this initramfs and its own command line
  lz4 -q -12 -f $K/arch/arm64/boot/Image $W/Image.lz4; cp $W/initramfs.cpio $W/initrd.cpio
  for sku in sku176 sku0; do cp $DTB/mt8183-kukui-krane-$sku.dtb $W/$sku.dtb; done
  sed 's/Android ramdisk/gbos-duet installer/; s/"gbos-duet"/"gbos-duet installer"/' $O/usb/kernel.its > $W/kernel.its
  (cd $W && mkimage -q -D "-I dts -O dtb -p 2048" -f kernel.its kernel.itb)
  printf 'console=tty0 loglevel=4 gbos.installer=1' > $W/cmdline
  dd if=/dev/zero of=$W/bootloader.bin bs=512 count=1 status=none
  futility vbutil_kernel --pack $W/kpart --version 1 --arch arm --vmlinuz $W/kernel.itb --config $W/cmdline \
    --bootloader $W/bootloader.bin --keyblock $DK/kernel.keyblock --signprivate $DK/kernel_data_key.vbprivk
  futility vbutil_kernel --verify $W/kpart --signpubkey $DK/kernel_subkey.vbpubk >/dev/null
  # 2. the payload, each a whole number of MiB (the installer copies MiB blocks)
  st() { sgdisk -i $1 $LIVE | awk '/First sector/{print $3}'; }; ns() { sgdisk -i $1 $LIVE | awk '/Partition size/{print $3}'; }
  dd if=$LIVE of=$P/PAYLOAD-KERN bs=512 skip=$(st 1) count=$(ns 1) status=none
  if [ -s $O/kern-a-permissive.bin ] && ! grep -q 'androidboot.selinux=permissive' $O/usb/cmdline; then
    cp $O/kern-a-permissive.bin $P/PAYLOAD-PERM; truncate -s $(( $(ns 1) * 512 )) $P/PAYLOAD-PERM
  else cp $P/PAYLOAD-KERN $P/PAYLOAD-PERM; fi   # the live image is permissive already
  dd if=$LIVE of=$P/PAYLOAD-VBMETA bs=512 skip=$(st 2) count=$(ns 2) status=none
  dd if=$LIVE of=$P/PAYLOAD-SUPER bs=1M skip=$(( $(st 3) / 2048 )) count=$(( $(ns 3) / 2048 )) conv=sparse status=none
  E2FSPROGS_FAKE_TIME=$FIXED_TIME mkfs.ext4 -q -F -L metadata -U $E_META -E hash_seed=$E_META $P/PAYLOAD-META 16M
  head -c 8M /dev/zero > $P/PAYLOAD-DATA
  truncate -s 2G $P/PAYLOAD-LOGS
  E2FSPROGS_FAKE_TIME=$FIXED_TIME mkfs.ext4 -q -F -L GBOS-LOGS -U $E_LOGS -b 4096 -m 0 \
    -E hash_seed=$E_LOGS,root_owner=1000:1000,nodiscard $P/PAYLOAD-LOGS
  local L="PAYLOAD-KERN PAYLOAD-PERM PAYLOAD-VBMETA PAYLOAD-SUPER PAYLOAD-META PAYLOAD-DATA PAYLOAD-LOGS"
  : > $W/payload.txt
  for l in $L; do n=$(stat -c %s $P/$l); [ $(( n % 1048576 )) = 0 ] || { echo "$l: $n bytes, not whole MiB" >&2; exit 1; }
    echo "$l $n $(sha256sum < $P/$l | cut -c1-64)" >> $W/payload.txt; done
  # 3. GBOS-INSTALL
  truncate -s 0 $W/install.img; truncate -s 256M $W/install.img; mkfs.exfat -L GBOS-DUET $W/install.img >/dev/null
  local M=$W/mnt; mkdir -p $M
  local LD; LD=$(sudo losetup -f --show $W/install.img)   # (exfat-fuse wants a block device)
  if grep -qw exfat /proc/filesystems; then sudo mount $LD $M; else sudo mount.exfat-fuse $LD $M; fi
  sudo cp $W/payload.txt $M/payload.txt
  printf '%s\r\n' "gbos-duet installer (docs/emmc-install.md in the repository)." "" \
    "Boot it on the Duet: developer screen, Boot from external disk. Volume keys move, power chooses." \
    "install-log.txt here records what it did; Copy logs puts the eMMC's newest boots in logs-<date> folders." \
    "If Windows offers to format another partition of this stick: Cancel." | sudo tee $M/README.txt >/dev/null
  sudo umount $M; sudo losetup -d $LD
  # 4. the stick: 1 MiB, then each partition at a MiB boundary
  local mib=$(( 1 + 32 )); for l in $L; do mib=$(( mib + $(stat -c %s $P/$l) / 1048576 )); done; mib=$(( mib + 256 + 2 ))
  rm -f $IMG; truncate -s ${mib}M $IMG; sgdisk -Z $IMG >/dev/null
  local args=(-n1:1M:+32M -t1:7f00 -c1:KERN-A) i=1
  for l in $L; do i=$((i + 1)); args+=(-n$i:0:+$(( $(stat -c %s $P/$l) / 1048576 ))M -t$i:$RESERVED -c$i:$l); done
  args+=(-n9:0:+256M -t9:0700 -c9:GBOS-INSTALL)
  sgdisk "${args[@]}" -U $U_DISK $(for i in 1 2 3 4 5 6 7 8 9; do printf -- '-u%s:%s%s ' $i $U_PART $i; done) $IMG >/dev/null
  cgpt add -i 1 -P 15 -T 15 -S 1 $IMG
  ist() { sgdisk -i $1 $IMG | awk '/First sector/{print $3}'; }
  dd if=$W/kpart of=$IMG bs=512 seek=$(ist 1) conv=notrunc status=none
  i=1; for l in $L; do i=$((i + 1)); dd if=$P/$l of=$IMG bs=1M seek=$(( $(ist $i) / 2048 )) conv=notrunc,sparse status=none; done
  dd if=$W/install.img of=$IMG bs=1M seek=$(( $(ist 9) / 2048 )) conv=notrunc status=none
  sgdisk -v $IMG | grep -q 'No problems found' || { echo "installer image: bad partition table" >&2; exit 1; }
  rm -rf $P $W/install.img
  zstd -q -T0 -10 -f $IMG -o $IMG.zst
  (cd $O && sha256sum $(basename $IMG.zst) > $(basename $IMG.zst).sha256)
  echo "installer: $IMG.zst ($(( $(stat -c %s $IMG.zst) >> 20 )) MiB), payload:"; sed 's/^/  /' $W/payload.txt
}

case ${1:-all} in initramfs) initramfs;; image) image;; all) initramfs; image;; *) echo "usage: $0 [initramfs|image]" >&2; exit 2;; esac
