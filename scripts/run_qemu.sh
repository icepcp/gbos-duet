#!/bin/bash
# run_qemu.sh: boot out/disk.raw on TCG, Cortex-A72 (ARMv8.0, no LSE) like the Duet's A73/A53, 4GB RAM.
# GUEST=usb boots the Duet live-USB image instead (see below). GUEST=emmc boots what the eMMC installer wrote
# (scripts/test_installer.sh install) the same way, from a QEMU sd-card standing in for the eMMC.
# Serial: out/serial.sock (log: out/serial.log). Monitor: out/mon.sock. VNC: localhost:5901.
# A second guest at the same time: QRUN=<dir> puts its sockets, serial log and clean-stop marker there (gsh.py,
# qemu_wait.sh and qemu_stop.sh take the same QRUN), with ADBPORT and VNC (display number) of its own, and, for
# GUEST=usb, OVERLAY=<file> for its overlay. Warm saves (qemu_warm_save.sh) are for the default guest only.
B=~/gbos-duet/build; O=$B/out; E=~/gbos-duet/dl/emu/arm64-v8a
# SELINUX=enforcing boots SELinux enforcing (both guests); the default, as on the Duet so far, is permissive.
# ADBTCP=0 boots without androidboot.gbos.adbtcp=1, as the Duet does: adb then stays off (COMPAT.md #1), so use the
# serial shell (scripts/gsh.py). The default, 1, gives adb on 127.0.0.1:5555.
[ "${ADBTCP:-1}" = 1 ] && ADBTCP_ARG=androidboot.gbos.adbtcp=1 || ADBTCP_ARG=
# Remote access (docs/remote-access.md): a guest's tunnel takes the Duet's path, to the host's public address (the
# host reaches itself there), but holds the test port, 15556, never the Duet's 15555 (the host's gbos-tunnel account
# allows both). Not QEMU's 10.0.2.2: Android 17 lets only holders of ACCESS_LOCAL_NETWORK reach private addresses,
# and the tunnel's uid (nobody) isn't one (boot 17's first test). The Duet's command line turns it on (GUEST=usb/emmc);
# REMOTE=1 turns it on for the default disk too, and REMOTE=1 ADBTCP=0 is the Duet's setup: then
# `adb connect 127.0.0.1:15556` reaches the guest only through the tunnel.
TUNNEL_ARG="androidboot.gbos.tunnel_port=15556"
[ "${REMOTE:-0}" = 1 ] && TUNNEL_ARG="androidboot.gbos.remote=1 $TUNNEL_ARG"
KERNEL=${KERNEL:-$E/kernel-ranchu}
CMD="console=ttyAMA0 earlycon printk.devkmsg=on loglevel=1 androidboot.console=ttyAMA0 androidboot.hardware=ranchu \
androidboot.boot_devices=a003e00.virtio_mmio androidboot.selinux=${SELINUX:-permissive} androidboot.serialno=GBOSDUET01 \
androidboot.verifiedbootstate=orange androidboot.gbos.target=qemu androidboot.qemu=1 qemu=1 androidboot.lcd.density=160 \
androidboot.hardware.gralloc=minigbm androidboot.hardwareegl=angle androidboot.hardware.vulkan=pastel \
androidboot.debug.hwui.renderer=skiagl androidboot.opengles.version=196610 ${ADBTCP_ARG} ${TUNNEL_ARG} ${EXTRA_CMDLINE:-}"
INITRD=${INITRD:-$O/initrd.img}
DRIVE="-drive if=none,id=d0,file=$O/disk.raw,format=raw,cache=unsafe -device virtio-blk-device,drive=d0"
if [ "${GUEST:-}" = usb ] || [ "${GUEST:-}" = emmc ]; then
  # The Duet live-USB image as the Duet would boot it: our kernel (kernel.sh), the Duet's command line
  # (kernel/cmdline-duet.txt, only the console moved to the PL011, %U filled in as depthcharge would, and ANGLE),
  # and the disk on SCSI like a USB stick, found by init through KERN-A's partition UUID.
  [ "$GUEST" = emmc ] && IMG=${EMMC:-$O/installer/emmc.img}
  IMG=${IMG:-$O/gbos-duet-usb.img}; KERNEL=${KERNEL_USB:-$HOME/gbos-duet/kernel/out/arch/arm64/boot/Image}
  INITRD=$O/initrd-gbos.img; U=$(sgdisk -i 1 $IMG | awk '/unique GUID/{print tolower($4)}')
  # QEMU has no Mali: ANGLE on SwiftShader instead of the Duet's Mesa (EGL=mesa keeps Mesa, to check the Duet's
  # selection: SurfaceFlinger then aborts, "no suitable EGLConfig"), so the SwiftShader Vulkan driver (pastel)
  # ANGLE runs on, which the Duet doesn't have. adb over TCP, forwarded to the host's loopback.
  CMD="$(sed -e 's/console=tty0/console=ttyAMA0 earlycon/' -e 's/androidboot.console=ttyS0/androidboot.console=ttyAMA0/' \
    -e "s/%U/$U/" -e "s/androidboot.hardwareegl=mesa/androidboot.hardwareegl=${EGL:-angle}/" \
    -e "s/androidboot.selinux=permissive/androidboot.selinux=${SELINUX:-permissive}/" \
    $HOME/gbos-duet/kernel/cmdline-duet.txt) androidboot.hardware.vulkan=pastel ${ADBTCP_ARG} ${TUNNEL_ARG} ${EXTRA_CMDLINE:-}"
  # Boot a throwaway copy-on-write overlay, never the image itself: a boot formats userdata and stores a metadata
  # key, and the image must stay pristine for the stick. (OVERLAY_KEEP=1 resumes the previous overlay.)
  # WARM=1: put the overlay on top of a saved, completed first boot (scripts/qemu_warm_save.sh) instead of the bare
  # image, which skips the ~18 minutes of first-boot compilation (boot image + app verification). Only when
  # build/out/usb/state.txt (build_usb.sh) matches the saved one: same layout, same metadata/gbos_logs filesystems,
  # same system, system_ext and product content. vendor, system_dlkm and the kernel may differ.
  OV=${OVERLAY:-$O/usb-test.qcow2}; WB=$O/warm/usb-warm.qcow2
  # GUEST=emmc writes to the installed image itself, as the Duet writes to its eMMC: the installer's Update and Copy
  # logs tests run on what Android left there. On an SD host the disk is mmcblk0, as on the Duet.
  # OVERLAY_KEEP=1 resumes the previous overlay: the guest's data stays, as a restart (or, after a rebuild, a
  # data-keeping update) on the Duet. (Lost in the GUEST=emmc rework, Dec 8, comment kept: until Dec 10 every
  # GUEST=usb boot was a first boot, OVERLAY_KEEP=1 or not.)
  if [ "$GUEST" = emmc ]; then :
  elif [ "${OVERLAY_KEEP:-0}" = 1 ] && [ -s $OV ]; then echo "run_qemu: resuming $OV" >&2
  elif [ "${WARM:-0}" = 1 ] && [ -s $WB ] && cmp -s $O/warm/state.txt $O/usb/state.txt; then
    rm -f $OV; qemu-img create -q -f qcow2 -b $WB -F qcow2 $OV; echo "run_qemu: warm boot (saved first boot of $(cat $O/warm/saved-at.txt 2>/dev/null))" >&2
  else
    [ "${WARM:-0}" = 1 ] && { echo "run_qemu: WARM=1 but the saved first boot doesn't fit this image, cold boot:" >&2
      diff $O/warm/state.txt $O/usb/state.txt >&2 || true; }
    rm -f $OV; qemu-img create -q -f qcow2 -b $IMG -F raw $OV
  fi
  DRIVE="-drive if=none,id=d0,file=$OV,format=qcow2,cache=unsafe -device virtio-scsi-device,id=scsi0 -device scsi-hd,drive=d0,bus=scsi0.0"
  # EMMC_OVERLAY=1: boot the installed image through a throwaway overlay instead (the two-disk tests below).
  EF="file=$IMG,format=raw"
  if [ "$GUEST" = emmc ] && [ "${EMMC_OVERLAY:-0}" = 1 ]; then
    rm -f $O/emmc-test.qcow2; qemu-img create -q -f qcow2 -b $IMG -F raw $O/emmc-test.qcow2; EF="file=$O/emmc-test.qcow2,format=qcow2"; fi
  [ "$GUEST" = emmc ] && DRIVE="-device sdhci-pci -drive if=none,id=d0,$EF,cache=unsafe -device sd-card,drive=d0"
  # EMMC_BUS=scsi: the same disk on virtio-scsi. QEMU's SD card moves ~5 MB/s (the install took 55 minutes), too
  # slow for Android's first boot to finish (Dec 8: system_server not up after 58 minutes). The sd-card run shows
  # what's eMMC-specific (mmcblk0, the format); this one shows the installed system boots. init finds it by GUID.
  [ "$GUEST" = emmc ] && [ "${EMMC_BUS:-sd}" = scsi ] && DRIVE="-drive if=none,id=d0,$EF,cache=unsafe -device virtio-scsi-device,id=scsi0 -device scsi-hd,drive=d0,bus=scsi0.0"
  # DISK2=<raw image>: a second disk, behind a throwaway overlay, on DISK2_BUS (sd: QEMU's SD card, mmcblk0 like the
  # Duet's eMMC; scsi, the default: like a USB stick). After the install both disks carry super, userdata, metadata
  # and gbos_logs, so: a test stick booted with the installed eMMC inside (GUEST=usb DISK2=<eMMC> DISK2_BUS=sd), and
  # the eMMC booted with a stick attached (GUEST=emmc DISK2=<stick>). init must take every partition from the disk
  # it booted, the one holding KERN-A's GUID (androidboot.boot_part_uuid), whichever disk Linux finds first.
  if [ -n "${DISK2:-}" ]; then
    rm -f $O/disk2-test.qcow2; qemu-img create -q -f qcow2 -b "$(realpath "$DISK2")" -F raw $O/disk2-test.qcow2
    D2="-drive if=none,id=d1,file=$O/disk2-test.qcow2,format=qcow2,cache=unsafe"
    if [ "${DISK2_BUS:-scsi}" = sd ]; then DRIVE="$DRIVE -device sdhci-pci $D2 -device sd-card,drive=d1"
    else DRIVE="$DRIVE $D2 -device virtio-scsi-device,id=scsi1 -device scsi-hd,drive=d1,bus=scsi1.0"; fi
  fi
fi
R=${QRUN:-$O}; mkdir -p $R; rm -f $R/serial.sock $R/mon.sock $R/clean-stop
exec qemu-system-aarch64 -M virt,gic-version=3 -accel tcg,thread=multi -cpu ${CPU:-cortex-a72} -smp ${SMP:-$(nproc)} -m ${MEM:-4096} \
  -kernel $KERNEL -initrd $INITRD -append "$CMD" $DRIVE \
  -device virtio-gpu-pci,xres=1280,yres=800,edid=on -device virtio-keyboard-pci -device virtio-tablet-pci \
  -device virtio-rng-pci -netdev user,id=n0,hostfwd=tcp:127.0.0.1:${ADBPORT:-5555}-:5555 -device virtio-net-pci,netdev=n0 \
  -chardev socket,id=s0,path=$R/serial.sock,server=on,wait=off,logfile=$R/serial.log -serial chardev:s0 \
  -monitor unix:$R/mon.sock,server,nowait -display none -vnc 127.0.0.1:${VNC:-1}
