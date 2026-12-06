#!/bin/bash
# graft.sh: stage system/system_ext/product = emulator base + mica Googlebook layer, re-signed with AOSP test keys.
set -euo pipefail
ROOT=$HOME/gbos-duet; B=$ROOT/build; S=$B/stage; K=$ROOT/keys; MSE=/mnt/gb/system_ext_a; MP=/mnt/gb/product_a
# AOSP public test keys (platform/testkey/shared/media); networkstack is deliberately NOT re-signed
mkdir -p $K; for k in platform shared media testkey; do for e in pk8 x509.pem; do [ -s $K/$k.$e ] || \
  curl -fsSL "https://android.googlesource.com/platform/build/+/refs/heads/main/target/product/security/$k.$e?format=TEXT" | base64 -d > $K/$k.$e; done; done
cd $B; sudo rm -rf $S/system $S/system_ext $S/product
echo "== copy bases"
sudo cp -a /mnt/emu/system $S/system
sudo cp -a /mnt/emu/system_ext $S/system_ext
# The emulator's MultiDisplayProvider drives extra displays from the Android Emulator's host over a goldfish pipe,
# which neither the Duet nor our QEMU has: it retried ~12,000 times a second, with no pause, filling logcat and
# keeping a core busy (Duet boot 7: 670,000 lines in 28 s). Real displays go through DRM and the composer.
sudo rm -rf $S/system_ext/priv-app/MultiDisplayProvider $S/system_ext/lib64/libemulator_multidisplay_jni.so
sudo cp -a $MP $S/product
# product: keep emulator SELinux policy (mica's is compiled against a different plat policy)
sudo rm -rf $S/product/etc/selinux; sudo cp -a /mnt/emu/product/etc/selinux $S/product/etc/selinux
# product: let setup run without a network. Online, setup checks in with Google as a Dell "mica" on its June factory
# build, Google answers that an update is required, and setup's update step then has no way past it: the updater
# finds nothing it can install here (Duet boot 6, COMPAT #26). Offline ("Skip" at the network step), setup skips
# both the checkin and the update check; Wi-Fi and the Google account are added afterwards in Settings.
# (mica sets ro.setupwizard.require_network=any, which takes the skip away.)
sudo sed -i '/^ro\.setupwizard\.require_network=/d' $S/product/etc/build.prop   # (sed -i drops the label: put it back)
sudo setfattr -n security.selinux -v u:object_r:system_file:s0 $S/product/etc/build.prop; sudo touch -r $MP/etc/build.prop $S/product/etc/build.prop
echo "== system_ext: swap AOSP shell for Googlebook shell"
for a in SystemUI Launcher3QuickStep Settings GoogleSdkSetup; do sudo rm -rf $S/system_ext/priv-app/$a; done
for a in SystemUITitan SettingsGoogle NexusLauncherRelease SetupWizardDesktopPrebuilt_cl3b ChromePrewarm FauResetPreferences \
         RepairMode-Desktop SystemUIClocks-BigNum SystemUIClocks-Calligraphy SystemUIClocks-Growth SystemUIClocks-Inflate \
         SystemUIClocks-Metro SystemUIClocks-NumOverlap SystemUIClocks-Weather WallpaperPickerGoogleRelease YourWidgetsStub \
         com.android.desktop.serviceability dcf snapshotservice; do sudo cp -a $MSE/priv-app/$a $S/system_ext/priv-app/; done
for a in DesktopRepairModeResources DisplayCaptureService PersistentBackgroundServices-desktop PowerOffAlarm; do sudo cp -a $MSE/app/$a $S/system_ext/app/; done
sudo mkdir -p $S/system_ext/overlay; sudo cp -a $MSE/overlay/. $S/system_ext/overlay/
for d in permissions sysconfig default-permissions; do
  [ -d $MSE/etc/$d ] || continue; sudo mkdir -p $S/system_ext/etc/$d
  for f in $MSE/etc/$d/*; do case $(basename $f) in *qti*|*qualcomm*|*qcom*|*ims*|*cne*) continue;; esac; sudo cp -a $f $S/system_ext/etc/$d/; done
done
echo "== system_ext: super-partition-utils lazy HAL"
# DesktopRepairModeService.removePartition (boot phase 520) blocks in
# ServiceManager.waitForService("com.google.android.desktop.ISuperPartitionUtils/default"). Rust, ARMv8.0-clean.
sudo cp -a $MSE/bin/hw/com.google.android.desktop.super-partition-utils $S/system_ext/bin/hw/
sudo cp -a $MSE/etc/init/super-partition-utils.rc $S/system_ext/etc/init/
# mica's file label super_partition_utils_exec has no domain transition in the emulator policy (see vendor.sh step 5)
sudo sed -i '/^service /a\    seclabel u:r:su:s0' $S/system_ext/etc/init/super-partition-utils.rc
sudo cp -a $MSE/etc/vintf/manifest/com.google.android.desktop.super-partition-utils.xml $S/system_ext/etc/vintf/manifest/
sudo cp -a /mnt/gb/system_a/system/lib64/libsuper_partition_utils_aidl_V1.dylib.so $S/system/system/lib64/
echo "== re-sign build-key APKs with AOSP test keys"
declare -A MAP=([301aa3cb08113450]=platform [a4ed98934a2e64a7]=platform [6cecc50e34ae31bf]=testkey [d7756fd7771f570a]=testkey
                [6e433e476ed0789c]=shared [781d7764dd7b9d35]=media)
sudo find $S/system $S/system_ext $S/product -name '*.apk' > $B/apks.txt
export K; for c in "${!MAP[@]}"; do echo "$c ${MAP[$c]}"; done > $B/keymap.txt
cat > $B/resign1.sh <<'EOS'
#!/bin/bash
f="$1"; c=$(apksigner verify --print-certs "$f" 2>/dev/null | grep -m1 'SHA-256' | awk '{print substr($NF,1,16)}')
k=$(awk -v c="$c" '$1==c{print $2}' @ROOT@/build/keymap.txt); [ -n "$k" ] || exit 0
t=$(mktemp); apksigner sign --key @ROOT@/keys/$k.pk8 --cert @ROOT@/keys/$k.x509.pem --in "$f" --out "$t" \
  && cat "$t" > "$f" && echo "$k $(basename $f)" || echo "FAIL $f"; rm -f "$t" "$t.idsig"
EOS
sed -i "s#@ROOT@#$ROOT#g" $B/resign1.sh; chmod +x $B/resign1.sh; sudo xargs -P8 -I{} $B/resign1.sh {} < $B/apks.txt > $B/resign.log
awk '{print $1}' $B/resign.log | sort | uniq -c
echo "== SystemUITitan: TensorFlow Lite 2.11.0 built for ARMv8.0"
# Mica's SystemUI bundles TFLite 2.11.0 built for ARMv8.2 (164 LSE/LDAPR instructions). SystemUI loads it for the
# back-gesture model once Google's servers set DeviceConfig systemui/use_back_gesture_ml_model, i.e. after the
# device goes online: SIGILL in createInterpreter, SystemUI crash loop (boot 7). Maven's build of the same version is
# plain armv8-a, exports the same 56 JNI functions with the same signatures, and calls back no Java SystemUI lacks.
# Check under QEMU with scripts/tflite_check/run.sh (runs SystemUI's model on the ARMv8.0 CPU, from the APK).
A=$S/system_ext/priv-app/SystemUITitan/SystemUITitan.apk; L=lib/arm64-v8a/libtensorflowlite_jni.so; T=$(mktemp -d)
mkdir -p $T/lib/arm64-v8a; unzip -p $ROOT/dl/tflite/tensorflow-lite-2.11.0.aar jni/arm64-v8a/libtensorflowlite_jni.so > $T/$L
[ -z "$($ROOT/scripts/unguarded.sh $T/$L)" ] || { echo "Maven TFLite has unguarded instructions"; exit 1; }
sudo cat $A > $T/in.apk; zip -q -d $T/in.apk $L; (cd $T && zip -q -0 -X in.apk $L)   # stored: mapped straight from the APK
zipalign -f -p 4 $T/in.apk $T/al.apk
apksigner sign --key $K/platform.pk8 --cert $K/platform.x509.pem --in $T/al.apk --out $T/out.apk
unzip -p $T/out.apk $L | cmp - $T/$L && zipalign -c -p 4 $T/out.apk && apksigner verify $T/out.apk \
  || { echo "SystemUITitan TFLite swap failed"; exit 1; }
sudo sh -c "cat $T/out.apk > $A"; rm -rf $T   # cat into the file keeps its owner, mode and SELinux label
echo "swapped $(unzip -l $A $L | awk 'NR==4{print $1}') bytes"
echo "== SELinux mac_permissions: emulator platform cert -> AOSP test platform cert"
NEW=$(openssl x509 -in $K/platform.x509.pem -outform DER | xxd -p | tr -d '\n')
for f in $(sudo grep -rl 'signer signature' $S/system/system/etc/selinux $S/system_ext/etc/selinux $S/product/etc/selinux /dev/null 2>/dev/null); do
  sudo python3 -I - "$f" "$NEW" <<'EOP'
import re,sys
p,new=sys.argv[1],sys.argv[2]; x=open(p).read()
# the @PLATFORM signer is the one with seinfo value="platform"
m=re.search(r'<signer signature="([0-9a-fA-F]+)"\s*>\s*<seinfo value="platform"',x)
if m: x=x.replace(m.group(1),new); open(p,'w').write(x); print('patched',p)
EOP
done
