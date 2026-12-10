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
# product: mica's Qualcomm display script (init.qti.display.rc starts it at post-fs-data). Its domain doesn't exist
# in this policy, and the Duet has no Qualcomm display.
sudo rm -f $S/product/etc/init/init.qti.display.rc $S/product/bin/init.qti.display.sh
# Cell Broadcast (emergency alerts from the cell network): the Duet has no modem, so its two apps never get a message.
# Its service runs in the network stack's process, and when it hung once (an ANR under QEMU's CPU load) Android
# killed that process, and system_server restarted with it ("Lost network stack"; notes/FINDINGS.md). The APEX holds
# only the two apps, their permission lists and their feature flags: no classpath jars. Its resource overlay goes too,
# and AOSP's CellBroadcastLegacyApp (system priv-app), which only hands old settings over to the module (QEMU, Dec 7:
# it was the one Cell Broadcast package left). Telephony then logs "no cell broadcast service found" twice at boot.
for f in system/system/apex/com.google.android.cellbroadcast.apex product/overlay/CellBroadcastReceiverResCommon_Sys.apk \
         system/system/priv-app/CellBroadcastLegacyApp; do
  [ -e $S/$f ] || { echo "graft: $f is gone: recheck the Cell Broadcast removal" >&2; exit 1; }; sudo rm -rf $S/$f; done
echo "== system_ext: swap AOSP shell for Googlebook shell"
for a in SystemUI Launcher3QuickStep Settings GoogleSdkSetup; do sudo rm -rf $S/system_ext/priv-app/$a; done
for a in SystemUITitan SettingsGoogle NexusLauncherRelease SetupWizardDesktopPrebuilt_cl3b ChromePrewarm FauResetPreferences \
         SystemUIClocks-BigNum SystemUIClocks-Calligraphy SystemUIClocks-Growth SystemUIClocks-Inflate \
         SystemUIClocks-Metro SystemUIClocks-NumOverlap SystemUIClocks-Weather WallpaperPickerGoogleRelease YourWidgetsStub \
         com.android.desktop.serviceability dcf snapshotservice; do sudo cp -a $MSE/priv-app/$a $S/system_ext/priv-app/; done
for a in DisplayCaptureService PersistentBackgroundServices-desktop PowerOffAlarm; do sudo cp -a $MSE/app/$a $S/system_ext/app/; done
# Not mica's repair-mode app (RepairMode-Desktop, its resources and their overlay; COMPAT #29): at every boot, for each
# user, its boot receiver asks Dell's serviceability service (a mica vendor app) for the VPD and crashes when that
# isn't there (boots 8, 11). Repair mode is for sending a Googlebook in for service; it has no meaning on the Duet's
# stick. system_server's own DesktopRepairModeService stays: it handles the missing VPD with a warning.
[ -e $S/product/overlay/RepairModeDesktopOverlay-Common.apk ] || { echo "graft: repair mode's overlay moved" >&2; exit 1; }
sudo rm -f $S/product/overlay/RepairModeDesktopOverlay-Common.apk
sudo mkdir -p $S/system_ext/overlay; sudo cp -a $MSE/overlay/. $S/system_ext/overlay/
for d in permissions sysconfig default-permissions; do
  [ -d $MSE/etc/$d ] || continue
  [ -d $S/system_ext/etc/$d ] || { sudo mkdir $S/system_ext/etc/$d; sudo setfattr -n security.selinux -v u:object_r:system_file:s0 $S/system_ext/etc/$d; }
  for f in $MSE/etc/$d/*; do case $(basename $f) in *qti*|*qualcomm*|*qcom*|*ims*|*cne*) continue;; esac; sudo cp -a $f $S/system_ext/etc/$d/; done
done
echo "== system_ext: super-partition-utils lazy HAL"
# DesktopRepairModeService.removePartition (boot phase 520) blocks in
# ServiceManager.waitForService("com.google.android.desktop.ISuperPartitionUtils/default"). Rust, ARMv8.0-clean.
sudo cp -a $MSE/bin/hw/com.google.android.desktop.super-partition-utils $S/system_ext/bin/hw/
sudo cp -a $MSE/etc/init/super-partition-utils.rc $S/system_ext/etc/init/
# It runs as su. Our policy has no super_partition_utils_exec (mica's file label): that would leave the file unlabeled
# to the kernel, which init may not execute when enforcing. system_file is what our file_contexts give it.
sudo sed -i '/^service /a\    seclabel u:r:su:s0' $S/system_ext/etc/init/super-partition-utils.rc
for f in etc/init/super-partition-utils.rc bin/hw/com.google.android.desktop.super-partition-utils; do   # (sed -i drops the label)
  sudo setfattr -n security.selinux -v u:object_r:system_file:s0 $S/system_ext/$f; done
sudo cp -a $MSE/etc/vintf/manifest/com.google.android.desktop.super-partition-utils.xml $S/system_ext/etc/vintf/manifest/
sudo cp -a /mnt/gb/system_a/system/lib64/libsuper_partition_utils_aidl_V1.dylib.so $S/system/system/lib64/
echo "== system_ext: procfs reader (Task Manager's running apps)"
# Task Manager lists running apps through com.google.android.desktop.procfs_reader.IProcfsReader/default, a lazy
# Rust service of mica's (boot 13b: it asked 164 times; nothing could start it, and it showed no apps). ARMv8.0-clean,
# and every symbol resolves against our system's Rust dylibs (Dec 9). Unlike super-partition-utils it keeps mica's
# own domain and labels (sepolicy/gbos.cil): Task Manager has to call it when enforcing. A system service, not a
# VINTF one: its .rc's interface line is all servicemanager needs to have init start it.
sudo cp -a $MSE/bin/com.google.android.desktop.procfs-reader $S/system_ext/bin/
sudo cp -a $MSE/etc/init/procfs-reader.rc $S/system_ext/etc/init/
sudo cp -a $MSE/lib64/libprocfs_reader.dylib.so $S/system_ext/lib64/
sudo cp -a /mnt/gb/system_a/system/lib64/libprocfs_reader_aidl.dylib.so $S/system/system/lib64/
echo "== system: VINTF entries for mica's system_server services"
# servicemanager refuses to register a VINTF-stable interface that no manifest declares ("Could not find ... in
# the VINTF manifest"). mica's system_server registers three: IDrmNetworkService, IVideoChatManager and ISnapshot
# (+ IAqueduct, in the same file). The emulator's system manifest lacks them, so every boot so far failed to add
# them, hidden behind an SELinux denial until sepolicy/gbos.cil gave them types (QEMU enforcing, Dec 7).
# mica's fourth fragment, manifest_gscd.xml, is for its security-chip daemon, which this system doesn't have.
for f in com.android.desktop.drm_network com.android.desktop.video_chat com.google.android.snapshot; do
  sudo cp -a /mnt/gb/system_a/system/etc/vintf/manifest/$f.xml $S/system/system/etc/vintf/manifest/; done
# adb checks keys (remote access, docs/remote-access.md; COMPAT #1). The emulator's system_ext build.prop has the
# GSI's ro.adb.secure=0 (no key asked for, with root: fine for a QEMU guest on the host's loopback, not for a device
# reachable from a network). With 1, adbd accepts only keys in /adb_keys (the system root's link to product's
# etc/security/adb_keys) and /data/misc/adb/adb_keys, and asks on screen for any other ("Allow USB debugging?").
# The one built in is the build host's adb key, as the QEMU disk's initrd already carries (build_qemu_disk.sh), so
# QEMU's adb and the Duet's tunnel both work without a prompt. Only its key part: the comment names the host.
sudo sed -i 's/^ro\.adb\.secure=0$/ro.adb.secure=1/' $S/system_ext/etc/build.prop
sudo grep -qx 'ro.adb.secure=1' $S/system_ext/etc/build.prop || { echo "system_ext build.prop: no ro.adb.secure=1" >&2; exit 1; }
sudo setfattr -n security.selinux -v u:object_r:system_file:s0 $S/system_ext/etc/build.prop
sudo touch -r /mnt/emu/system_ext/etc/build.prop $S/system_ext/etc/build.prop
[ -s ~/.android/adbkey.pub ] || { echo "no build-host adb key (~/.android/adbkey.pub): run 'adb start-server' once" >&2; exit 1; }
awk '{print $1, "gbos-build-host"}' ~/.android/adbkey.pub | sudo tee $S/product/etc/security/adb_keys >/dev/null
sudo chmod 644 $S/product/etc/security/adb_keys
sudo setfattr -n security.selinux -v u:object_r:adb_keys_file:s0 $S/product/etc/security/adb_keys
sudo touch -r $MP/etc/build.prop $S/product/etc/security/adb_keys
echo "== system_ext: gbos-system.rc (settings only the system side's init may make)"
# SELinux keeps vendor_init (vendor's .rc files, vendor build.prop) from setting system properties or holding wake
# locks. In permissive mode it only logged that (Duet boot 10); enforcing, these would silently not happen.
sudo tee $S/system_ext/etc/init/gbos-system.rc >/dev/null <<'RC'
# gbos-duet: settings made by init itself, because vendor_init may not make them (SELinux). From graft.sh.
on early-init && property:ro.boot.gbos.target=duet
    # Desktop window shadows are a GPU pass of ~24 ms on the Mali-G72: the 60 Hz panel would get every other frame
    # (the kukui port's measurement; it turns them off the same way).
    setprop persist.wm.debug.desktop_use_window_shadows false
    # The QCA6174A (ROME) answers the APCF vendor command (LE_ADV_FILTER, 0xfd57) with a truncated opcode (0x0157),
    # and the Bluetooth stack aborts ("Waiting for LE_ADV_FILTER(0xfd57), got Unknown OpCode(0x0157)": 7 of boot 11's
    # 8 stack crashes). The older stacks' switch, bluetooth.le.disable_apcf_extended_features, no longer exists in
    # this one (not in its libbluetooth_jni.so). This one skips the Android vendor capabilities query, so the stack
    # sends no vendor LE commands: no APCF, batch scan or multi-advertising offload. It filters scans itself.
    setprop bluetooth.core.le.vendor_capabilities.enabled false
    # And no Microsoft HCI extension: mica's product build.prop (Google's desktop Bluetooth settings, made for Intel
    # controllers) sets bluetooth.hci.msft_vendor_opcode=0xfc1e, so the stack sent MSFT commands the QCA6174 doesn't
    # know and aborted on each timeout (boot 12: 15 of 22 stack starts). 0 makes the HAL report no MSFT opcode, and
    # the stack skips the extension (AOSP msft.cc, hci_hal_android.cc).
    setprop bluetooth.hci.msft_vendor_opcode 0

# adb (COMPAT.md #1): until boot 17 it asked for no key (the emulator's ro.adb.secure=0; now 1, above), and it gives
# root, so it stays off the network unless run_qemu.sh passes androidboot.gbos.adbtcp=1 (QEMU forwards :5555 to the
# build host's loopback only), or remote access is on (below).
# On boots 6-9 the Duet's adbd listened on tcp:5555 over Wi-Fi and advertised itself by mDNS: the emulator's
# defaults switch adb on (persist.sys.usb.config=adb, ranchu-adb-start's adb_enabled=1), and with no USB gadget
# (the Duet's port is host-only) adbd falls back to tcp:5555 by itself, whatever service.adb.tcp.port says.
# So, without adbtcp=1: adb stays off (the default USB config "none"; ranchu-adb-start runs only with adbtcp=1, vendor.sh step 3),
# and if someone switches USB debugging on, adbd listens on vsock only, never on a network. (The kernel has vsock
# loopback, so apps could still reach that; real keys are the later fix, handoff.md.)
on early-init
    setprop service.adb.listen_addrs vsock:5555

# Remote access (docs/remote-access.md): androidboot.gbos.remote=1, on the Duet's command line (kernel/cmdline-duet.txt).
# adbd listens on the Duet's own loopback only (no vsock either: apps can reach that), and vendor's gbos-tunnel, an
# SSH client, carries the build host to it: the host's 127.0.0.1:15555 is the Duet's 127.0.0.1:5555. Keys are checked.
on early-init && property:ro.boot.gbos.remote=1
    setprop service.adb.listen_addrs tcp:localhost:5555

# Last, so it wins in a QEMU guest of the Duet's image (GUEST=usb/emmc: remote=1 too): QEMU's port forward reaches the
# guest's network address, not its loopback. tcp:5555 covers the loopback, so the guest's tunnel works as well.
on early-init && property:ro.boot.gbos.adbtcp=1
    setprop service.adb.listen_addrs tcp:5555,vsock:5555

# After load_persist_props (post-fs-data), before system_server's AdbService reads it. Without remote access it
# overrides a value persisted by an earlier build on the same disk (data-keeping updates).
on zygote-start && property:ro.boot.gbos.remote=
    setprop persist.sys.usb.config none

on zygote-start && property:ro.boot.gbos.adbtcp=1
    setprop persist.sys.usb.config adb

# With remote access, Settings decides: Developer options > USB debugging. That switch starts or stops adbd, and the
# tunnel follows adbd (below). UsbDeviceManager also stores it in persist.sys.usb.config ("adb" on, "" off), but
# that value isn't one to rely on: on a debuggable build AOSP's init turns an empty or "none" USB config into "adb"
# when it loads the defaults (update_sys_usb_config), and the zygote-start rules here rewrite it. So the switch's
# state is kept in persist.gbos.remote.adb (on/off): recorded when the USB config changes after boot has completed,
# applied at the next start before AdbService reads it. Unset (the first start of a build with remote access, where
# an earlier build stored "none") means on. QEMU with the data kept (Dec 10): off stayed off across a restart; on
# again brought adbd and the tunnel back in 10 s and was recorded.
on zygote-start && property:ro.boot.gbos.remote=1 && property:persist.gbos.remote.adb=
    setprop persist.sys.usb.config adb
    setprop persist.gbos.remote.adb on

on zygote-start && property:ro.boot.gbos.remote=1 && property:persist.gbos.remote.adb=on
    setprop persist.sys.usb.config adb

on zygote-start && property:ro.boot.gbos.remote=1 && property:persist.gbos.remote.adb=off
    setprop persist.sys.usb.config none

on property:persist.sys.usb.config=adb && property:sys.boot_completed=1 && property:ro.boot.gbos.remote=1
    setprop persist.gbos.remote.adb on

on property:persist.sys.usb.config= && property:sys.boot_completed=1 && property:ro.boot.gbos.remote=1
    setprop persist.gbos.remote.adb off

on property:persist.sys.usb.config=none && property:sys.boot_completed=1 && property:ro.boot.gbos.remote=1
    setprop persist.gbos.remote.adb off

# Once boot has completed: before, the network usually isn't up yet, and the tries would only fail.
on property:init.svc.adbd=running && property:sys.boot_completed=1 && property:ro.boot.gbos.remote=1
    start gbos-tunnel

on property:init.svc.adbd=stopped && property:ro.boot.gbos.remote=1
    stop gbos-tunnel

# adb's mDNS announcements dropped once netd runs (vendor's gbos-mdnsguard.sh, vendor.sh step 9d). Here, not in
# vendor's .rc: init.svc.netd is a property vendor_init may not read.
on property:init.svc.netd=running && property:ro.boot.gbos.remote=1
    exec_background u:r:su:s0 -- /vendor/bin/gbos-mdnsguard.sh

# Chrome's own flags (COMPAT.md #28): Chrome 159 from the Play Store (Dec 10) killed its browser at every start,
# "[FATAL:content/browser/gpu/gpu_data_manager_impl_private.cc] GPU process isn't usable. Goodbye.", while its GPU
# process was running fine on GLES (the Mali, Mesa) after ANGLE's Vulkan failed: the Duet has no Vulkan. 150 (the
# image's) keeps HARDWARE_GL on Android's GPU fallback stack unconditionally; 159 keeps it only while
# kSkipVulkanBlocklist is off, so with that on (a field trial, likely for mica's model) the stack held Vulkan alone
# and the first feature update, Vulkan disabled, emptied it. Off here, and Vulkan with it, so Chrome starts on GL
# straight away; DefaultANGLEVulkan and VulkanFromANGLE off skip ANGLE's failing Vulkan display too. All four names
# are string literals in the image's Chrome 150 (libmonochrome_64.so), SkipVulkanBlocklist included.
# Chrome reads /data/local/chrome-command-line at every start, whatever the build type (CommandLineInitUtil: the
# root-only default path). Init writes it here, not vendor_init: /data/local is core data. Enforcing (#12) will need
# apps allowed to read it.
on post-fs-data && property:ro.boot.gbos.target=duet
    write /data/local/chrome-command-line "_ --disable-features=SkipVulkanBlocklist,Vulkan,DefaultANGLEVulkan,VulkanFromANGLE"
    chmod 0644 /data/local/chrome-command-line

# Live USB: never enter system suspend. Suspend/resume can power-cycle USB, and the stick holds every partition.
# (The screen still turns off.) Lift this once the system runs from eMMC and resume is proven.
on boot && property:ro.boot.gbos.target=duet
    write /sys/power/wake_lock gbos-no-suspend

# Permissive boots: let every SELinux denial through to logd (vendor/bin/gbos-audit, tools/gbos-audit.c). Once at
# logd.ready, for the boot's backlog. Again each time logd.rc's logd-auditctl has run: it sets a 5-a-second rate limit
# at sys.boot_completed. Here rather than in vendor's gbos.rc: init rejects a vendor .rc trigger on a property
# vendor_init may not read ("unexported property trigger"), and init.svc.logd-auditctl is one.
on property:logd.ready=true && property:ro.boot.selinux=permissive
    exec_background u:r:su:s0 -- /vendor/bin/gbos-audit

on property:init.svc.logd-auditctl=stopped && property:ro.boot.selinux=permissive
    exec_background u:r:su:s0 -- /vendor/bin/gbos-audit
RC
sudo setfattr -n security.selinux -v u:object_r:system_file:s0 $S/system_ext/etc/init/gbos-system.rc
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
