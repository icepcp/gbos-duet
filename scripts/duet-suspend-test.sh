#!/bin/sh
# gbos-duet: suspend tests on the Duet over the tunnel (notes/FINDINGS.md "Sleep: the first suspends"; COMPAT #7).
#   scripts/duet-suspend-test.sh stages   pm_test stages freezer -> core; each resumes by itself after ~5 s
#   scripts/duet-suspend-test.sh log      log every suspend/resume while Android drives sleep (screen off)
#   scripts/duet-suspend-test.sh show     print both logs and the kernel's suspend lines since the last start
# Announce it on Discord first (the screen goes black). The scripts run detached (setsid) in the root cgroup, so a
# dropped tunnel or adbd restart doesn't kill them; their logs stay in /data/local/tmp on the Duet.
# A forced suspend with the screen on ("echo mem > /sys/power/state") wakes within seconds: Android always has an
# alarm due, and the RTC wakes the Duet for it. Test real sleep with the screen off, on battery (plugged in,
# Googlebook holds DesktopPowerService:ScreenOff for ~26 min, and gbos-sleep.sh holds gbos-on-ac).
set -e
A="adb -s ${GBOS_ADB:-127.0.0.1:15555}"
T=/data/local/tmp
case "$1" in
stages) cat > "${TMPDIR:-/tmp}/gbos-stages.sh" <<'EOF'
#!/system/bin/sh
L=/data/local/tmp/stages.log
echo N > /sys/module/printk/parameters/console_suspend
echo 1 > /sys/power/pm_print_times; echo 1 > /sys/power/pm_debug_messages
echo "start $(cut -d" " -f1 /proc/uptime)" > $L
for s in freezer devices platform processors core; do
  echo $s > /sys/power/pm_test
  t0=$(cut -d" " -f1 /proc/uptime); echo mem > /sys/power/state; r=$?; t1=$(cut -d" " -f1 /proc/uptime)
  echo "stage $s: write returned $r, $t0 -> $t1 s; success $(cat /sys/power/suspend_stats/success) fail $(cat /sys/power/suspend_stats/fail) last_failed_dev [$(cat /sys/power/suspend_stats/last_failed_dev)]" >> $L
  sync; sleep 8
done
echo none > /sys/power/pm_test
echo "done $(cut -d" " -f1 /proc/uptime)" >> $L
dmesg > /data/local/tmp/stages-dmesg.txt; sync
EOF
  f=gbos-stages.sh ;;
log) cat > "${TMPDIR:-/tmp}/gbos-sleeplog.sh" <<'EOF'
#!/system/bin/sh
L=/data/local/tmp/sleeplog.txt
echo "start $(date +%T) success $(cat /sys/power/suspend_stats/success) fail $(cat /sys/power/suspend_stats/fail) locks [$(cat /sys/power/wake_lock)]" > $L
last=$(cat /sys/power/suspend_stats/success); lastf=$(cat /sys/power/suspend_stats/fail)
while :; do
  s=$(cat /sys/power/suspend_stats/success); f=$(cat /sys/power/suspend_stats/fail)
  if [ "$s" != "$last" ] || [ "$f" != "$lastf" ]; then
    echo "$(date +%T) success $s fail $f | $(dmesg | grep -E 'Resume caus|Abort:' | tail -1)" >> $L
    last=$s; lastf=$f; sync
  fi
  sleep 2
done
EOF
  f=gbos-sleeplog.sh ;;
show) $A shell "cat $T/stages.log $T/sleeplog.txt 2>/dev/null; dmesg | grep -E 'PM: suspend entry|Timekeeping suspended|Resume caus|Abort:|failed to suspend' | tail -30"
  exit 0 ;;
*) sed -n '2,9p' "$0"; exit 1 ;;
esac
$A push "${TMPDIR:-/tmp}/$f" $T/$f >/dev/null
# $! is the detached script itself: pgrep -f would also match this shell's own command line
$A shell "setsid sh $T/$f </dev/null >/dev/null 2>&1 & p=\$!; sleep 1; echo \$p > /sys/fs/cgroup/cgroup.procs; echo started \$p"
