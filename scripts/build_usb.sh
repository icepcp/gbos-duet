#!/bin/bash
# build_usb.sh: the Duet live-USB image, build/out/gbos-duet-usb.img (+ .img.zst to download).
# GPT disk, 14 GiB by default so it fits any "16 GB" stick (SIZE_MB to change):
#   1 KERN-A   ChromeOS kernel partition: vboot-signed (developer keys) FIT = lz4 Image + krane DTBs + Android ramdisk
#   2 vbmeta   3 super   4 metadata   5 userdata (the rest; an empty ext4 that Android reformats, metadata-encrypted,
#   on first boot)   6 gbos_logs (ext4 "GBOS-LOGS", LOGS_MB, default 1 GiB, at the end: every boot's kernel log and
#   logcat, written by vendor's gbos-logsave and readable from ChromeOS's Files app or any Linux)
# depthcharge (developer mode, USB boot enabled) loads KERN-A, picks the DTB whose compatible matches the board
# (google,krane-sku176 / -sku0), and replaces %U in the command line with KERN-A's partition UUID; init then
# uses androidboot.boot_part_uuid to find this disk and make /dev/block/by-name/* for its partitions only, so
# the ChromeOS eMMC is never touched.
# Inputs: build/parts/*.img (as for build_qemu_disk.sh), build/out/initrd-gbos.img (build_qemu_disk.sh),
# kernel/out (kernel.sh build), kernel/cmdline-duet.txt.
set -euo pipefail
G=~/gbos-duet; B=$G/build; O=$B/out; K=$G/kernel/out; E=$G/dl/emu/arm64-v8a; DK=/usr/share/vboot/devkeys
IMG=${IMG:-$O/gbos-duet-usb.img}; SIZE_MB=${SIZE_MB:-14336}; LOGS_MB=${LOGS_MB:-1024}; SUPER_MB=${SUPER_MB:-7168}; W=$O/usb
# Reproducible layout and filesystems: super has a fixed size (SUPER_MB), so metadata, userdata and gbos_logs keep
# their offsets when system or vendor grow, and every mkfs gets fixed ids, hash seed and timestamps. Two builds
# then differ only inside super and KERN-A. That keeps a QEMU first boot reusable across rebuilds (run_qemu.sh
# WARM=1), and later lets the Duet's stick be updated partition by partition.
# The GPT GUIDs and the FIT timestamp are fixed too, so the whole image is reproducible: an update for a stick that
# already has an older build only needs the MiB blocks that differ (KERN-A and parts of super).
FIXED_TIME=1767225600; export SOURCE_DATE_EPOCH=$FIXED_TIME   # 2026-01-01 00:00 UTC; mkimage honours it
U_META=8a6b0c2e-1d4f-4c8a-9e21-6b7d3f0a5c11; U_DATA=3f9e2d71-5b8c-4a06-b3d4-0c1e7f9a2b55
U_LOGS=5c2e8f14-7a3b-4d69-8e05-2b9c6d1f4a73
U_DISK=6b0d5c3e-0f4a-4e7b-9c21-7a6e1d2b3c01; U_PART=6b0d5c3e-0f4a-4e7b-9c21-7a6e1d2b3c1   # partition N: ${U_PART}N
rm -rf $W; mkdir -p $W
DTB=$K/arch/arm64/boot/dts/mediatek
for f in $K/arch/arm64/boot/Image $DTB/mt8183-kukui-krane-sku176.dtb $DTB/mt8183-kukui-krane-sku0.dtb $O/initrd-gbos.img; do
  [ -s $f ] || { echo "missing $f" >&2; exit 1; }; done

# 0. every enabled device in the Duet's DTBs needs a driver in this build, or a reviewed entry in
#    kernel/dtcheck-known.txt (QEMU can't test this; a missing MTK_IRQ killed the first hardware boot)
for sku in sku176 sku0; do
  unknown=$(python3 -I $G/scripts/dtcheck.py $DTB/mt8183-kukui-krane-$sku.dtb $K/arch/arm64/boot/Image $K/modules |
    awk 'NR>1{print $1}' | grep -v -x -F -f <(grep -v '^#' $G/kernel/dtcheck-known.txt | awk 'NF{print $1}') || true)
  [ -z "$unknown" ] || { echo "krane-$sku: enabled DT nodes with no driver in this build (see dtcheck-known.txt):" >&2
    echo "$unknown" | sed 's/^/  /' >&2; exit 1; }
done
echo "dtcheck: every enabled krane node has a driver or a reviewed reason"

# 1. kernel partition
lz4 -q -12 -f $K/arch/arm64/boot/Image $W/Image.lz4
# depthcharge (libpayload lz4_wrapper) takes only the lz4 frame format (magic 184d2204) with independent blocks
# (FLG bit 5); the kernel's own Image.lz4 target uses the legacy format, which it rejects
[ "$(xxd -p -l 5 $W/Image.lz4)" = 04224d18$(xxd -p -s 4 -l 1 $W/Image.lz4) ] && (( 0x$(xxd -p -s 4 -l 1 $W/Image.lz4) & 0x20 )) \
  || { echo "Image.lz4 is not an independent-block lz4 frame" >&2; exit 1; }
# FIT as ChromeOS builds it: every node's compression spelled out (depthcharge can't take a compressed
# ramdisk), and each config carrying its DTB's board compatibles (google,krane-skuN, google,krane, ...), which
# depthcharge ranks against google,<board>[-revN][-skuN] from coreboot
cp $O/initrd-gbos.img $W/initrd.cpio
{ echo '/dts-v1/;'; echo '/ { description = "gbos-duet"; #address-cells = <1>; images {'
  echo '  kernel-1 { description = "Linux (gbos-duet)"; data = /incbin/("Image.lz4"); type = "kernel"; arch = "arm64";'
  echo '    os = "linux"; compression = "lz4"; load = <0>; entry = <0>; };'
  echo '  ramdisk-1 { description = "Android ramdisk"; data = /incbin/("initrd.cpio"); type = "ramdisk"; arch = "arm64";'
  echo '    os = "linux"; compression = "none"; };'
  n=0; for sku in sku176 sku0; do n=$((n+1)); cp $DTB/mt8183-kukui-krane-$sku.dtb $W/$sku.dtb
    echo "  fdt-$n { description = \"krane-$sku\"; data = /incbin/(\"$sku.dtb\"); type = \"flat_dt\"; arch = \"arm64\"; compression = \"none\"; };"; done
  echo '}; configurations { default = "conf-1";'
  n=0; for sku in sku176 sku0; do n=$((n+1))
    c=$(fdtget -t s $W/$sku.dtb / compatible | sed 's/ /", "/g')
    echo "  conf-$n { description = \"krane-$sku\"; compatible = \"$c\"; kernel = \"kernel-1\"; fdt = \"fdt-$n\"; ramdisk = \"ramdisk-1\"; };"; done
  echo '}; };'; } > $W/kernel.its
(cd $W && mkimage -q -D "-I dts -O dtb -p 2048" -f kernel.its kernel.itb)
tr -d '\n' < $G/kernel/cmdline-duet.txt > $W/cmdline
dd if=/dev/zero of=$W/bootloader.bin bs=512 count=1 status=none   # unused on ARM, but vbutil_kernel wants one
futility vbutil_kernel --pack $W/kpart --version 1 --arch arm --vmlinuz $W/kernel.itb --config $W/cmdline \
  --bootloader $W/bootloader.bin --keyblock $DK/kernel.keyblock --signprivate $DK/kernel_data_key.vbprivk
futility vbutil_kernel --verify $W/kpart --signpubkey $DK/kernel_subkey.vbpubk >/dev/null
KP=$(( ($(stat -c %s $W/kpart) >> 20) + 1 )); echo "kpart ${KP} MiB (FIT $(( $(stat -c %s $W/kernel.itb) >> 20 )) MiB)"
[ $KP -le 64 ] || { echo "kpart too big for the 64 MiB KERN-A" >&2; exit 1; }
# The way back from enforcing SELinux without a download of the whole image: the same kernel partition with
# androidboot.selinux=permissive, as its own small file (build/out/kern-a-permissive.bin). Written over the stick's
# KERN-A from ChromeOS (dd onto the stick's first partition), it boots this same build permissive and keeps the data;
# duet-update.sh with the image puts the enforcing one back. Only built when the command line isn't permissive already.
rm -f $O/kern-a-permissive.bin $O/kern-a-permissive.bin.sha256
if ! grep -q 'androidboot.selinux=permissive' $W/cmdline; then
  sed -E 's/ ?androidboot\.selinux=[a-z]+//; s/$/ androidboot.selinux=permissive/' $W/cmdline > $W/cmdline-permissive
  [ "$(grep -o 'androidboot.selinux=[a-z]*' $W/cmdline-permissive)" = androidboot.selinux=permissive ] || exit 1
  futility vbutil_kernel --pack $O/kern-a-permissive.bin --version 1 --arch arm --vmlinuz $W/kernel.itb \
    --config $W/cmdline-permissive --bootloader $W/bootloader.bin --keyblock $DK/kernel.keyblock \
    --signprivate $DK/kernel_data_key.vbprivk
  futility vbutil_kernel --verify $O/kern-a-permissive.bin --signpubkey $DK/kernel_subkey.vbpubk >/dev/null
  (cd $O && sha256sum kern-a-permissive.bin > kern-a-permissive.bin.sha256); echo "permissive KERN-A: $O/kern-a-permissive.bin"
fi

# 2. super, metadata
args=(); for p in system system_ext product vendor system_dlkm; do args+=("$p=$B/parts/$p.img"); done
SUPER_SIZE=$((SUPER_MB << 20)) python3 -I $G/scripts/lpmake.py $W/super.img "${args[@]}"
SS=$SUPER_MB
E2FSPROGS_FAKE_TIME=$FIXED_TIME mkfs.ext4 -q -F -L metadata -U $U_META -E hash_seed=$U_META $W/metadata.img 16M

# 3. disk
rm -f $IMG; truncate -s ${SIZE_MB}M $IMG
sgdisk -Z $IMG >/dev/null
sgdisk -n1:1M:+64M -t1:7f00 -c1:KERN-A -n2:0:+1M -c2:vbmeta -n3:0:+${SS}M -c3:super -n4:0:+16M -c4:metadata \
  -n5:0:-${LOGS_MB}M -c5:userdata -n6:0:0 -t6:8300 -c6:gbos_logs \
  -U $U_DISK $(for i in 1 2 3 4 5 6; do printf -- '-u%s:%s%s ' $i $U_PART $i; done) $IMG >/dev/null
cgpt add -i 1 -P 15 -T 15 -S 1 $IMG          # bootable: priority 15, marked successful
st(){ sgdisk -i $1 $IMG | awk '/First sector/{print $3}'; }
dd if=$W/kpart of=$IMG bs=512 seek=$(st 1) conv=notrunc status=none
dd if=$E/system.img of=$IMG bs=512 skip=2048 seek=$(st 2) count=2048 conv=notrunc status=none
dd if=$W/super.img of=$IMG bs=1M seek=$(( $(st 3)/2048 )) conv=notrunc,sparse status=none
dd if=$W/metadata.img of=$IMG bs=1M seek=$(( $(st 4)/2048 )) conv=notrunc status=none
# gbos_logs: ext4 sized to the partition ("Linux filesystem"; ChromeOS's Files app mounts it). FAT32 until boot 7,
# but on the Duet's stick nothing Android wrote through the mounted FAT survived (boots 5 and 6), while ext4
# /metadata kept everything (notes/FINDINGS.md). Root folder owned by uid 1000, chronos in ChromeOS, so the Files
# app can zip a boot folder in place; on Android, 1000 is system, and the logger writes as root anyway.
[ $(( $(st 6) % 2048 )) = 0 ] || { echo "gbos_logs doesn't start on a MiB boundary" >&2; exit 1; }
n6=$(sgdisk -i 6 $IMG | awk '/Partition size/{print $3}'); rm -f $W/logs.img; truncate -s $((n6*512)) $W/logs.img
E2FSPROGS_FAKE_TIME=$FIXED_TIME mkfs.ext4 -q -F -L GBOS-LOGS -U $U_LOGS -b 4096 -m 0 \
  -E hash_seed=$U_LOGS,root_owner=1000:1000,nodiscard $W/logs.img
dd if=$W/logs.img of=$IMG bs=1M seek=$(( $(st 6)/2048 )) conv=notrunc,sparse status=none
# What a saved QEMU first boot depends on (run_qemu.sh WARM=1): the layout, the filesystems the guest uses in
# place (metadata, gbos_logs) and the system partitions' content. vendor, system_dlkm and the kernel may change.
{ sgdisk -p $IMG | sed -n '/^Number/,$p'
  echo "metadata $(sha256sum < $W/metadata.img | cut -c1-64)"; echo "gbos_logs $(sha256sum < $W/logs.img | cut -c1-64)"
  for p in system system_ext product; do echo "$p $(cat $B/parts/$p.manifest 2>/dev/null || echo unknown)"; done
  # how /data and /metadata are mounted and encrypted (vendor fstab and the first-stage one in the ramdisk)
  echo "fstab $(sudo grep -hE '[[:space:]]/(data|metadata)[[:space:]]' $B/stage/vendor/etc/fstab.* $B/rd/first_stage_ramdisk/fstab.* |
    sha256sum | cut -c1-64)"
} > $W/state.txt
rm -f $W/super.img $W/metadata.img $W/logs.img
# userdata must carry an ext4 superblock, as on the QEMU disk. Android then formats it inside dm-default-key on first
# boot. All zeros sends fs_mgr down the "mount existing" path instead ("No magic", "read_key failed in mountFstab"),
# init can't mount /data and reboots to the bootloader, forever. Made in place (offset, no discard) so the image stays sparse.
s5=$(st 5); n5=$(sgdisk -i 5 $IMG | awk '/Partition size/{print $3}')
E2FSPROGS_FAKE_TIME=$FIXED_TIME mkfs.ext4 -q -F -O encrypt,verity,quota -L userdata -b 4096 -U $U_DATA \
  -E offset=$((s5*512)),nodiscard,hash_seed=$U_DATA $IMG $((n5/8))
[ "$(xxd -p -s $((s5*512 + 1080)) -l 2 $IMG)" = 53ef ] || { echo "no ext4 superblock on userdata" >&2; exit 1; }
cgpt show $IMG | sed -n '1,40p'
echo "KERN-A partition UUID: $(sgdisk -i 1 $IMG | awk '/unique GUID/{print tolower($4)}')"
if [ "${ZST:-1}" = 1 ]; then zstd -q -T0 -9 -f $IMG -o $IMG.zst; ls -lh $IMG.zst; fi
