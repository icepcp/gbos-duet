#!/bin/bash
# tflite_check/run.sh [lib.so]: run SystemUI's back-gesture model under QEMU (TCG cortex-a72 = the Duet's ARMv8.0)
# with SystemUI's own TFLite Java classes. Default: through a class loader for the installed SystemUITitan.apk, so
# TFLite maps its library out of the APK as SystemUI does. With a .so: that library instead (mica's dies with
# "Illegal instruction", exit 132). Needs a running GUEST=usb QEMU (adb on 127.0.0.1:5555), javac, dalvik-exchange.
# dexnat.py / jarnat.py list native method signatures (dex in an APK / classes in a jar) to compare two TFLite builds.
set -eu
D=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd $D/../.. && pwd); W=$(mktemp -d); trap 'rm -rf $W' EXIT
A="adb -s 127.0.0.1:5555"; APK=/system_ext/priv-app/SystemUITitan/SystemUITitan.apk
javac --release 8 -d $W $D/TfTest.java 2>&1 | grep -v '^warning' || true
dalvik-exchange --dex --output=$W/tftest.dex $W/TfTest.class
sudo unzip -p $ROOT/build/stage/system_ext/priv-app/SystemUITitan/SystemUITitan.apk assets/backgesture.tflite > $W/backgesture.tflite
adb connect 127.0.0.1:5555 >/dev/null; $A push $W/tftest.dex $W/backgesture.tflite /data/local/tmp/ >/dev/null
if [ $# -gt 0 ]; then $A push "$1" /data/local/tmp/libtensorflowlite_jni.so >/dev/null; L=/data/local/tmp/libtensorflowlite_jni.so; CP=":$APK"
else L=apk=$APK; CP=; fi
$A shell "CLASSPATH=/data/local/tmp/tftest.dex$CP app_process /system/bin TfTest $L /data/local/tmp/backgesture.tflite 2>&1; echo exit \$?"
