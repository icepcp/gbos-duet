#!/bin/bash
# qemu_harvest_art.sh [outdir]: copy what ART compiled during a QEMU first boot out of the running guest over adb:
# odrefresh's boot image and system_server code, the app vdex/odex from first-boot dexopt, the APEX list and the
# dexopt state. Material for an ARMv8.0 preopt in /system (mica's own preopt is Cortex-A55/LSE code, so hybrid.sh
# drops it). The guest's /data is encrypted, so this only works while the guest runs; run it before qemu_stop.sh.
set -euo pipefail
cd ~/gbos-duet; D=${1:-build/art-harvest/$(date -u +%Y%m%d-%H%M)}; mkdir -p $D; S=127.0.0.1:5555; A="adb -s $S"
adb connect $S >/dev/null; $A root >/dev/null 2>&1 || true; sleep 3; adb connect $S >/dev/null; $A wait-for-device
[ "$($A shell id -u | tr -d '\r')" = 0 ] || { echo "adb isn't root" >&2; exit 1; }
$A pull /data/misc/apexdata/com.android.art/dalvik-cache $D/apexdata-dalvik-cache >/dev/null
$A pull /data/dalvik-cache/arm64 $D/dalvik-cache-arm64 >/dev/null
$A pull /apex/apex-info-list.xml $D/ >/dev/null
$A shell getprop > $D/getprop.txt
$A shell pm art dump > $D/pm-art-dump.txt 2>&1 || true
$A shell dumpsys package dexopt > $D/dumpsys-dexopt.txt 2>&1 || true
cp build/out/usb/state.txt $D/
echo "harvested $(find $D -type f | wc -l) files, $(du -sh $D | cut -f1), into $D"
