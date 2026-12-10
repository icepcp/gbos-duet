#!/system/bin/sh
# gbos-duet app-switching benchmark, run on the Duet over adb (notes/FINDINGS.md, "Memory and app switching"):
#   adb push scripts/duet-switch-bench.sh /data/local/tmp/ && adb shell sh /data/local/tmp/duet-switch-bench.sh LABEL [ROUNDS]
# Opens nine apps in turn (am start -W, no force-stop: cold, warm or hot as memory allows), ROUNDS times (default 2),
# then prints the start times and what memory reclaim cost: file pages re-read (workingset_refault_file), swap-ins,
# major faults and lmkd kills. It drives the screen: run it only while nobody is using the Duet. Clock, Calendar and
# Keep are left out (closing them would cancel alarms and reminders); Docs too (it opened a Chrome custom tab). Finish with cleanup: `... duet-switch-bench.sh
# --close` force-stops the nine apps.
apps="com.android.settings/.Settings com.android.vending/.AssetBrowserActivity com.google.android.apps.photos/.home.HomeActivity
com.google.android.calculator/com.android.calculator2.Calculator com.google.android.contacts/com.android.contacts.activities.PeopleActivity
com.google.android.documentsui/com.android.documentsui.LauncherActivity com.google.android.apps.recorder/.ui.recordings.MainActivity
com.google.android.desktop.texteditor/.MainActivity com.google.android.factory.taskmanager/.MainActivity"
if [ "$1" = --close ]; then for a in $apps; do am force-stop ${a%%/*}; done; exit 0; fi
label=$1; rounds=${2:-2}
v(){ awk -v k=$1 '$1==k{print $2}' /proc/vmstat; }
kills(){ logcat -d -b events -T "$t0" 2>/dev/null | grep -c "^.* killinfo"; }  # since the start: the buffer wraps
t0=$(date "+%m-%d %H:%M:%S.000"); rf0=$(v workingset_refault_file); ra0=$(v workingset_refault_anon); si0=$(v pswpin); mf0=$(v pgmajfault)
out=/data/local/tmp/switch-$$.txt; : > $out
r=0; while [ $r -lt $rounds ]; do r=$((r + 1))
  for a in $apps; do
    am start -W -n $a 2>/dev/null | awk '/^LaunchState/{s=$2} /^TotalTime/{t=$2} END{print s, t}' >> $out; sleep 2
  done
done
pg=$(( $(getconf PAGESIZE) / 1024 ))
echo "== $label: $(wc -l < $out) starts, swappiness $(cat /proc/sys/vm/swappiness)"
sort -n -k2 $out | awk '{n++; t[n]=$2; c[$1]++} END{printf "start ms: median %d, p90 %d, max %d; ", t[int((n+1)/2)], t[int(n*0.9)], t[n]; for (s in c) printf "%s %d ", s, c[s]; print ""}'
echo "re-read file pages $(( ($(v workingset_refault_file) - rf0) * pg / 1024 )) MB, anon refaults $(( ($(v workingset_refault_anon) - ra0) * pg / 1024 )) MB, swap-ins $(( ($(v pswpin) - si0) * pg / 1024 )) MB, major faults $(( $(v pgmajfault) - mf0 )), lmkd kills $(kills)"
rm -f $out
