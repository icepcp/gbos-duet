#!/system/bin/sh
# gbos-duet animation benchmark, run on the Duet over adb (notes/FINDINGS.md, "Animation speed, boot 17"):
#   adb push scripts/duet-anim-bench.sh /data/local/tmp/ && adb shell sh /data/local/tmp/duet-anim-bench.sh LABEL
# A fixed sequence of UI animations (it drives the screen: run it only while nobody is using the Duet), then
# SurfaceFlinger's frame statistics and gfxinfo for SystemUI, the launcher and Settings.
label=$1
dumpsys SurfaceFlinger --timestats -disable -clear >/dev/null 2>&1
dumpsys SurfaceFlinger --timestats -enable -clear >/dev/null 2>&1
for p in com.android.systemui com.google.android.apps.nexuslauncher com.android.settings; do dumpsys gfxinfo $p reset >/dev/null 2>&1; done
t0=$(date +%s)
for i in 1 2 3; do
  cmd statusbar expand-notifications; sleep 1.5; cmd statusbar collapse; sleep 1.5
  am start -W -n com.android.settings/.Settings >/dev/null 2>&1; sleep 2; input keyevent KEYCODE_BACK; sleep 1.5
  input keyevent KEYCODE_ALL_APPS; sleep 1.5; input keyevent KEYCODE_ESCAPE; sleep 1.5
done
t1=$(date +%s)
D=$(dumpsys SurfaceFlinger --timestats -dump)
echo "== $label ($((t1 - t0)) s), GPU governor $(cat /sys/class/devfreq/13040000.gpu/governor), blurs off: $(settings get global disable_window_blurs)"
echo "$D" | grep -m4 -E "^(totalFrames|missedFrames|clientCompositionFrames|averageRenderEngineTiming|averageFrameDuration)" 
echo "$D" | grep -m1 "^averageRenderEngineTiming"
echo "$D" | awk '/^renderEngineTiming histogram/{getline; print "RE " $0; exit}' | tr " " "\n" | awk -F= 'NR>1 && $2>0{split($1,a,"ms"); n+=$2; s[a[1]]+=$2; if (a[1]+0>16) over+=$2} END{printf "RE frames %d, over 16 ms: %d\n", n, over}'
echo "$D" | awk '/^presentToPresent histogram/{getline; print; exit}' | tr " " "\n" | awk -F= 'NF==2 && $2>0{split($1,a,"ms"); n+=$2; if (a[1]+0<=17) ok+=$2; else late+=$2} END{printf "present intervals %d: on time %d, late %d\n", n, ok, late}'
for p in com.android.systemui com.google.android.apps.nexuslauncher com.android.settings; do
  dumpsys gfxinfo $p | grep -m5 -E "Total frames rendered|Janky frames:|50th percentile|90th percentile|95th percentile" | tr -s " " | tr "\n" ";" | sed "s/^/$p: /"; echo
done
