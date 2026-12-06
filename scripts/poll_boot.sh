#!/bin/bash
# poll_boot.sh [max_iter]: poll guest until SystemUI runs, boot completes, or system_server crashes.
# Each line also shows the Googlebook lazy HALs that DesktopRepairModeService waits for at boot phase 520
# (vpd = vendor.google.desktop.vpd_executor, spu = super-partition-utils; "" = never started, stopped = ran
# and exited, which is normal for a oneshot lazy HAL), the watchdog kill count, and system_server's pid.
for i in $(seq 1 ${1:-40}); do
  r=$(python3 ~/gbos-duet/scripts/gsh.py 'echo "sui=$(pidof com.android.systemui || echo none) fatal=$(logcat -b crash -d | grep -c "FATAL EXCEPTION IN SYSTEM") wdog=$(logcat -b system -d -s Watchdog | grep -c "WATCHDOG KILLING") bc=$(getprop sys.boot_completed) ss=$(pidof system_server) vpd=$(getprop init.svc.vendor.google.desktop.vpd_executor.vpd-executor) spu=$(getprop init.svc.com.google.android.desktop.super-partition-utils)"' 110 2>/dev/null | tr '\n' ' ')
  echo "$(date +%T) $r"
  case "$r" in *sui=[0-9]*|*fatal=[1-9]*|*bc=1*) exit 0;; esac
  sleep ${INT:-30}
done
