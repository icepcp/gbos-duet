#!/bin/bash
# test_installer.sh [install|update|logs|permissive]: the eMMC installer's test mode under QEMU (docs/emmc-install.md,
# "Testing"): our kernel with the installer's initramfs, the installer image as a SCSI disk (through a qcow2 overlay,
# so the built image stays as it is), and a 32 GiB QEMU sd-card on sdhci-pci standing in for the eMMC
# (build/out/installer/emmc.img: install makes a blank one; the other actions run on what the last install left).
# The guest powers off when the action is done; its console is build/out/installer/test-<action>.log.
set -euo pipefail
G=~/gbos-duet; O=$G/build/out; W=$O/installer; A=${1:-install}
[ "$A" = install ] && { rm -f $W/emmc.img; truncate -s 32G $W/emmc.img; }
[ -s $W/emmc.img ] || { echo "no $W/emmc.img: run install first" >&2; exit 1; }
rm -f $W/inst-overlay.qcow2; qemu-img create -q -f qcow2 -F raw -b $O/gbos-duet-installer.img $W/inst-overlay.qcow2
start=$(date +%s)
timeout 7200 qemu-system-aarch64 -M virt,gic-version=3 -accel tcg,thread=multi -cpu cortex-a72 -smp 4 -m 2048 \
  -nographic -kernel $G/kernel/out/arch/arm64/boot/Image -initrd $W/initramfs.cpio \
  -append "console=ttyAMA0 loglevel=4 gbos.install=$A gbos.install.test=1" \
  -device virtio-scsi-pci -drive if=none,id=inst,file=$W/inst-overlay.qcow2,format=qcow2 -device scsi-hd,drive=inst \
  -device sdhci-pci -drive if=none,id=emmc,file=$W/emmc.img,format=raw -device sd-card,drive=emmc \
  > $W/test-$A.log 2>&1 || echo "qemu exit $?"
echo "test $A: $(( ($(date +%s) - start) / 60 )) min"; grep -E 'test mode|STOPPED|doesn.t match|reads back|failed|done' $W/test-$A.log | tail -5
