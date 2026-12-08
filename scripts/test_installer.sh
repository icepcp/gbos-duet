#!/bin/bash
# test_installer.sh [install|update|logs|permissive]: the eMMC installer's test mode under QEMU (docs/emmc-install.md,
# "Testing"): our kernel with the installer's initramfs, the installer image as a SCSI disk (through a qcow2 overlay,
# so the built image stays as it is), and a 32 GiB QEMU sd-card on sdhci-pci standing in for the eMMC
# (build/out/installer/emmc.img: install makes a blank one; the other actions run on what the last install left).
# The guest powers off when the action is done; its console is build/out/installer/test-<action>.log.
# test_installer.sh menu: the real menu and key handling (test mode skips them), driven through QEMU's monitor with a
# virtio keyboard (arrows = volume keys, Enter = power), against a blank scratch disk (emmc-menu.img). Checks: the
# arrows move the selection; a short press on Install cancels; a 2.5 s press starts it (QEMU is stopped while the
# payload is being checked, before anything is written). Prints PASS or FAIL per step.
set -euo pipefail
G=~/gbos-duet; O=$G/build/out; W=$O/installer; A=${1:-install}
if [ "$A" = menu ]; then
  T=$W/emmc-menu.img; L=$W/test-menu.log; M=$W/menu-mon.sock; rm -f $T $L $M; truncate -s 32G $T
  rm -f $W/inst-overlay.qcow2; qemu-img create -q -f qcow2 -F raw -b $O/gbos-duet-installer.img $W/inst-overlay.qcow2
  qemu-system-aarch64 -M virt,gic-version=3 -accel tcg,thread=multi -cpu cortex-a72 -smp 4 -m 2048 -display none \
    -kernel $G/kernel/out/arch/arm64/boot/Image -initrd $W/initramfs.cpio \
    -append "console=ttyAMA0 loglevel=4 gbos.install.test=1" -serial file:$L -monitor unix:$M,server,nowait \
    -device virtio-scsi-pci -drive if=none,id=inst,file=$W/inst-overlay.qcow2,format=qcow2 -device scsi-hd,drive=inst \
    -device sdhci-pci -drive if=none,id=emmc,file=$T,format=raw -device sd-card,drive=emmc \
    -device virtio-keyboard-pci & qp=$!
  trap 'kill $qp 2>/dev/null || true' EXIT
  mon() { python3 -I -c 'import socket,sys,time; s=socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); time.sleep(0.3); s.recv(4096); s.sendall((sys.argv[2]+"\n").encode()); time.sleep(0.3); s.close()' $M "$1"; }
  waitfor() { local i=0; until tr -d '\r' < $L 2>/dev/null | grep -a -q -- "$1"; do sleep 1; i=$((i + 1)); [ $i -lt ${2:-120} ] || return 1; done; }
  n() { tr -d '\r' < $L | grep -a -c -- "$1" || true; }   # how many times the console has shown it so far (grep -c: status 1 at 0)
  ok=1; check() { if "${@:2}"; then echo "PASS: $1"; else echo "FAIL: $1"; ok=0; fi; }
  check "menu shown" waitfor "Volume keys: move" 300
  sleep 2; m=$(n "  > Update Googlebook"); mon "sendkey down"; sleep 3
  check "down selects Update" waitfor "  > Update Googlebook" 10; [ "$(n '  > Update Googlebook')" -gt "$m" ] || { echo "FAIL: down didn't redraw"; ok=0; }
  i=$(n "  > Install Googlebook"); mon "sendkey up"; sleep 3
  check "up selects Install" test "$(n '  > Install Googlebook')" -gt "$i"
  mon "sendkey ret"; check "Install asks for the long press" waitfor "Hold the power button for 2 seconds" 30
  sleep 1; mon "sendkey ret"; check "a short press cancels" waitfor "install: cancelled" 30
  check "nothing written after cancel" test -z "$(dd if=$T bs=1M count=1 status=none | tr -d '\0' | head -c 1)"
  mon "sendkey ret"; sleep 3; c=$(n "Hold the power button for 2 seconds"); mon "sendkey ret"
  more() { local i=0; until [ "$(n "$1")" -gt "$2" ]; do sleep 1; i=$((i + 1)); [ $i -lt 30 ] || return 1; done; }
  check "back in Install (asked again)" more "Hold the power button for 2 seconds" "$c"; sleep 2
  mon "sendkey ret 2500"; check "a 2.5 s press starts the install" waitfor "checking PAYLOAD-KERN" 60
  kill $qp 2>/dev/null; wait $qp 2>/dev/null || true
  check "stopped before writing (the scratch disk is still blank)" test -z "$(dd if=$T bs=1M count=1 status=none | tr -d '\0' | head -c 1)"
  rm -f $T; [ $ok = 1 ] && echo "menu test: PASS" || { echo "menu test: FAIL (console: $L)"; exit 1; }
  exit 0
fi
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
