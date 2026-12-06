#!/bin/bash
# vendor.sh: stage the vendor partition for the QEMU test build (build/stage/vendor).
# Base = Android Studio "Google APIs Desktop" API 37.1 arm64 emulator vendor (ranchu), changed for
# plain QEMU (no Android Emulator host) + the one mica vendor HAL Googlebook system_server waits for.
# Needs mounted (read-only): /mnt/emu/vendor, /mnt/cf/vk (Cuttlefish com.google.cf.vulkan payload), /mnt/gb/vendor_a.
set -euo pipefail
B=$HOME/gbos-duet/build; SV=$B/stage/vendor; MV=/mnt/gb/vendor_a
mkdir -p $B/stage; sudo rm -rf $SV; sudo cp -a /mnt/emu/vendor $SV
# sed -i writes a new file, which loses the old one's SELinux label (security.selinux xattr). Every in-place edit
# of a staged file goes through sedl, which puts the label back. The end of this script checks that no staged
# file is unlabeled (it went unnoticed for months: permissive mode doesn't care, enforcing would).
sedl() { local f=${!#} l; l=$(sudo getfattr --absolute-names --only-values -n security.selinux "$f" | tr -d '\0')
  sudo sed -i "$@"; sudo setfattr -n security.selinux -v "$l" "$f"; }

# 1. Guest-side rendering: SwiftShader Vulkan (from Cuttlefish) under ANGLE, ranchu HWC3 in client mode on virtio-gpu.
#    ro.hardware.egl is NOT set here: init.ranchu.rc sets it in early-init from the command line's
#    androidboot.hardwareegl, which is angle under QEMU (no GPU: ANGLE on SwiftShader) and mesa on the Duet (step 9).
#    A build.prop value would win over the command line (read-only, loaded first): it did until Dec 6.
sudo cp -a /mnt/cf/vk/lib64/hw/vulkan.pastel.so $SV/lib64/hw/vulkan.pastel.so
sudo tee -a $SV/build.prop >/dev/null <<'EOF'
# gbos-duet: guest (software) rendering under plain QEMU
ro.vendor.hwcomposer.mode=client
ro.vendor.hwcomposer.display_finder_mode=drm
ro.hardware.vulkan=pastel
ro.hardware.gralloc=minigbm
debug.hwui.renderer=skiagl
debug.sf.nobootanimation=1
EOF

# 2. Single GPT disk: data/metadata by partition name (initrd fstab gets the same edit in build_qemu_disk.sh).
sedl -e 's#^/dev/block/vdc #/dev/block/by-name/userdata #' \
  -e 's#^/dev/block/platform/a003c00.virtio_mmio/by-name/metadata#/dev/block/by-name/metadata#' $SV/etc/fstab.ranchu

# 3. Ranchu HALs that abort in a loop without the emulator host -> remove service + VINTF declaration:
#    sensors multihal, and the fingerprint HAL ("Could not open the sensor service: 'fingerprintlisten'").
sudo rm -f $SV/etc/init/android.hardware.sensors-service-multihal.rc $SV/etc/vintf/manifest/android.hardware.sensors-multihal.xml \
  $SV/etc/init/android.hardware.biometrics.fingerprint-service.ranchu.rc \
  $SV/etc/vintf/manifest/android.hardware.biometrics.fingerprint-service.ranchu.xml

# 4. adb over QEMU user-net: static IP on eth0 (emulator normally drives it via virtio-wifi).
sudo tee $SV/bin/gbos-net.sh >/dev/null <<'EOF'
#!/system/bin/sh
# gbos-duet test harness: static IP on QEMU user-net so host adb can reach adbd on :5555
ip link set eth0 up
ip addr add 10.0.2.15/24 dev eth0
ip rule add from all lookup main pref 1
setprop service.adb.tcp.port 5555
EOF
sudo chmod 755 $SV/bin/gbos-net.sh; sudo setfattr -n security.selinux -v u:object_r:vendor_file:s0 $SV/bin/gbos-net.sh
sudo tee $SV/etc/init/gbos-net.rc >/dev/null <<'EOF'
service gbos-net /vendor/bin/gbos-net.sh
    user root
    group root
    oneshot
    disabled
    seclabel u:r:su:s0

on property:sys.usb.config=adb
    start gbos-net
EOF
sudo setfattr -n security.selinux -v u:object_r:vendor_configs_file:s0 $SV/etc/init/gbos-net.rc

# 5. Googlebook VPD HAL (Rust, ARMv8.0-clean). DesktopRepairModeService blocks boot phase 520 in
#    ServiceManager.waitForService("vendor.google.desktop.vpd_executor.IVpdExecutor/default").
#    Lazy HAL (disabled + interface aidl): servicemanager starts it on first lookup.
#    Mica's and the emulator's Rust dylibs export identical symbols (same toolchain; they differ only in
#    -mcpu tuning, and mica's Rust code has no unguarded LSE), so only the dylibs the emulator vendor
#    lacks are added, next to its own. Never overwrite an emulator lib. Check with scripts/symcheck.py.
for l in libvpd_executor_aidl_V1 libtokio libsignal_hook_registry libsocket2 libbytes libmio liberrno; do
  [ -e $SV/lib64/$l.dylib.so ] || sudo cp -a $MV/lib64/$l.dylib.so $SV/lib64/; done
sudo cp -a $MV/bin/hw/vendor.google.desktop.vpd_executor.vpd-executor $SV/bin/hw/
sudo cp -a $MV/etc/vintf/manifest/vendor.google.desktop.vpd_executor.vpd-executor.xml $SV/etc/vintf/manifest/
sudo cp -a $MV/etc/init/vpd-executor.rc $SV/etc/init/
#    The binary keeps mica's file label (vpd_executor_exec), which the emulator policy doesn't know: init then fails
#    ctl.interface_start with "Could not get process context" even when permissive. Run it as su until there's real policy.
sedl '/^service /a\    seclabel u:r:su:s0' $SV/etc/init/vpd-executor.rc

# 6. Display: drm_hwcomposer (Cuttlefish's com.android.hardware.graphics.composer vendor APEX, armv8-a/cortex-a53,
#    LSE only behind the outline-atomics guard) replaces ranchu HWC3, which refuses any DRM driver but virtio_gpu
#    ("Ranchu HWComposer is only expected to be used with virtio_gpu"). drm_hwcomposer is plain KMS, so the same
#    vendor drives virtio-gpu under QEMU and mediatek-drm on the Duet (buffers: minigbm, "mediatek" = dumb driver).
#    Same service name (vendor.hwcomposer-3), label and HAL version (composer3 v5) as the ranchu one it replaces.
sudo cp /mnt/cf/vendor/apex/com.android.hardware.graphics.composer.drm_hwcomposer.apex $SV/apex/
sudo setfattr -n security.selinux -v u:object_r:vendor_apex_file:s0 $SV/apex/com.android.hardware.graphics.composer.drm_hwcomposer.apex
#    The APEX carries its own VINTF entry (etc/vintf in the APEX) for the same IComposer/default: keeping the
#    ranchu one too makes the whole device manifest fail to parse ("Cannot add manifest fragment"), and then
#    servicemanager finds no HAL at all.
sudo rm -f $SV/etc/init/hwc3.rc $SV/etc/vintf/manifest/hwc3.xml
! sudo grep -rq 'service vendor.hwcomposer-3' $SV/etc/init
#    "client" backend: SurfaceFlinger composes everything (SwiftShader) into one buffer on the primary plane, as
#    ranchu's client mode did. Overlay planes on mediatek-drm come later, with real GPU composition.
echo "vendor.hwc.backend_override=client" | sudo tee -a $SV/build.prop >/dev/null
#    Rescue Party off while bringing up hardware. On a userdebug system it only stays off while a USB gadget is
#    connected, and the Duet has none (host-only port). A crash loop (a HAL that keeps dying, say) would end in
#    "reboot recovery" + wipe prompt, which on a Chromebook is just a reboot: the boot is lost, and with it the
#    adb session and logcat that would show the crash. The kukui LineageOS port hit exactly this on krane.
echo "persist.sys.disable_rescue=true" | sudo tee -a $SV/build.prop >/dev/null

# 7. Real hardware (Duet), harmless under QEMU. Kernel command line says which: androidboot.gbos.target=qemu|duet.
#    - USB Ethernet: declare the feature so EthernetService runs DHCP on eth* (a USB-C hub's NIC carries adb
#      while the Duet's only port holds the USB stick). adbd listens on :5555 only with androidboot.gbos.adbtcp=1,
#      which only run_qemu.sh passes (gbos.rc below): on the Duet, network adb is off.
#    - Wi-Fi: QCA6174 on SDIO. ath10k + cfg80211/mac80211 are modules of our kernel (kernel.sh), loaded once
#      /vendor/firmware (set as firmware path in init.ranchu.rc early-init) is mounted. Firmware and the Duet's
#      board data ("variant=LE_Krane", which the upstream krane DTS selects) come from linux-firmware (sources.sh).
#    - Bluetooth: QCA6174 on UART. Firmware only for now (the modules aren't loaded yet; see notes/HARDWARE.md).
#      The krane DTS asks for qca/nvm_00440302_i2s.bin; linux-firmware's file for it is nvm_00440302_i2s_eu.bin.
#    - Density from androidboot.lcd.density (240 on the Duet's 10.1" 1920x1200 panel).
#    - Touchscreen (Goodix I2C-HID: 27c6:0e30 on sku176, 27c6:0e31 on sku0; finger and pen nodes share the id):
#      the panel scans out portrait and SurfaceFlinger turns it by the panel's rotation (270), but touch isn't
#      turned with it. Swipes arrive 90 degrees off unless the IDC sets touch.orientation = ORIENTATION_270.
#      Found and tested on krane by the kukui LineageOS port (notes/FINDINGS.md, "Other Duet projects").
#    - Keyboard cover ("Hammer", USB 18d1:503c): the kernel reports the top row as F1-F10. Map them to what the
#      keycaps show (order checked on krane by the same port). The rest is Generic.kl.
sudo mkdir -p $SV/usr/idc $SV/usr/keylayout
for id in 27c6_Product_0e30 27c6_Product_0e31; do
  sudo tee $SV/usr/idc/Vendor_$id.idc >/dev/null <<'IDC'
# gbos-duet (scripts/vendor.sh): Duet built-in touchscreen and USI pen. Same raw axes as the portrait panel;
# the display is turned 270 degrees, so touch is too.
device.internal = 1
touch.deviceType = touchScreen
touch.orientation = ORIENTATION_270
IDC
done
GKL=/mnt/gb/system_a/system/usr/keylayout/Generic.kl
{ echo "# gbos-duet (scripts/vendor.sh): Duet keyboard cover (Hammer, 18d1:503c). Generic.kl with the top row"
  echo "# mapped to its keycaps: back, forward, refresh, fullscreen, overview, brightness -/+, mute, volume -/+."
  sudo cat $GKL | sed -E 's/^key 59 .*/key 59    BACK/; s/^key 60 .*/key 60    FORWARD/; s/^key 61 .*/key 61    REFRESH/
      s/^key 62 .*/key 62    FULLSCREEN/; s/^key 63 .*/key 63    RECENT_APPS/; s/^key 64 .*/key 64    BRIGHTNESS_DOWN/
      s/^key 65 .*/key 65    BRIGHTNESS_UP/; s/^key 66 .*/key 66    VOLUME_MUTE/; s/^key 67 .*/key 67    VOLUME_DOWN/
      s/^key 68 .*/key 68    VOLUME_UP/'; } | sudo tee $SV/usr/keylayout/Vendor_18d1_Product_503c.kl >/dev/null
[ "$(sudo grep -c -E '^key (59|6[0-8]) +(BACK|FORWARD|REFRESH|FULLSCREEN|RECENT_APPS|BRIGHTNESS_(UP|DOWN)|VOLUME_(MUTE|UP|DOWN))$' \
    $SV/usr/keylayout/Vendor_18d1_Product_503c.kl)" = 10 ] || { echo "Hammer keylayout: top-row edit failed" >&2; exit 1; }
sudo setfattr -n security.selinux -v u:object_r:vendor_idc_file:s0 $SV/usr/idc/Vendor_27c6_Product_0e3[01].idc
sudo setfattr -n security.selinux -v u:object_r:vendor_keylayout_file:s0 $SV/usr/keylayout/Vendor_18d1_Product_503c.kl
sudo tee $SV/etc/permissions/android.hardware.ethernet.xml >/dev/null <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<permissions>
    <feature name="android.hardware.ethernet" />
</permissions>
XML
sudo mkdir -p $SV/firmware/ath10k/QCA6174/hw3.0
sudo cp ~/gbos-duet/dl/fw/ath10k/QCA6174/hw3.0/{firmware-sdio-6.bin,board-2.bin} $SV/firmware/ath10k/QCA6174/hw3.0/
sudo mkdir -p $SV/firmware/qca
sudo cp ~/gbos-duet/dl/fw/qca/rampatch_00440302.bin $SV/firmware/qca/
sudo cp ~/gbos-duet/dl/fw/qca/nvm_00440302_i2s_eu.bin $SV/firmware/qca/nvm_00440302_i2s.bin
KM=$(ls -d ~/gbos-duet/kernel/out/modules/lib/modules/* 2>/dev/null | head -1)
if [ -n "$KM" ]; then   # flat copy of our kernel's modules + a modules.dep with bare names, for modprobe -d
  sudo mkdir -p $SV/lib/modules/gbos
  find $KM -name '*.ko' -exec sudo cp {} $SV/lib/modules/gbos/ \;
  sed -E 's#[^ :]*/##g' $KM/modules.dep | sudo tee $SV/lib/modules/gbos/modules.dep >/dev/null
  echo "kernel modules: $(ls $SV/lib/modules/gbos/*.ko | wc -l) from $(basename $KM)"
else echo "WARNING: kernel/out/modules missing (scripts/kernel.sh build): no Wi-Fi modules in vendor" >&2; fi
#    - WPA3 (the user's network: WPA3-Personal, SAE, on both bands; ChromeOS connects): the emulator's supplicant
#      config has only disable_scan_offload/wowlan_triggers/ap_scan. Added, as in AOSP's reference configs and
#      the kukui port: sae_pwe=2 (SAE with hunting-and-pecking or hash-to-element: some WPA3 APs accept only H2E)
#      and pmf=1 (management frame protection when the AP offers it; WPA3 networks get it required per network).
#      Both are global keys this v2.12 supplicant parses (checked in QEMU: it reads the file, then fails only on
#      the missing wiphy). Kernel side: CMAC, CCM and GCM are built in; regulatory.db ships in /vendor/firmware.
sedl -e '$a\sae_pwe=2' -e '$a\pmf=1' $SV/etc/wifi/wpa_supplicant.conf
[ "$(sudo grep -c -E '^(sae_pwe=2|pmf=1)$' $SV/etc/wifi/wpa_supplicant.conf)" = 2 ]
sudo tee $SV/etc/init/gbos.rc >/dev/null <<'RC'
# gbos-duet: hardware setup driven by the kernel command line (scripts/vendor.sh step 7)
on early-init
    setprop ro.sf.lcd_density ${ro.boot.lcd.density:-160}

# The Duet boots with loglevel=7 so that pstore's console record (and the panel) carry the whole kernel boot and
# first-stage init. Once Android proper starts, warnings only: init and SELinux (permissive) would flood the console.
# adb over TCP (:5555, no keys) only where run_qemu.sh asks for it (QEMU forwards it to the build host's loopback).
# On the Duet it was a root shell for anyone on the same Wi-Fi (COMPAT.md #1); the build host can't reach it anyway.
on early-init && property:ro.boot.gbos.adbtcp=1
    setprop service.adb.tcp.port 5555

on early-init && property:ro.boot.gbos.target=duet
    write /proc/sys/kernel/printk 4
    # Desktop window shadows are a GPU pass of ~24 ms on the Mali-G72: the 60 Hz panel would get every other frame
    # (the kukui port's measurement; it turns them off the same way).
    setprop persist.wm.debug.desktop_use_window_shadows false

on early-boot && property:ro.boot.gbos.target=duet
    exec u:r:su:s0 -- /system/bin/modprobe -a -d /vendor/lib/modules/gbos cfg80211 mac80211 ath10k_sdio

# Live USB: never enter system suspend. Suspend/resume can power-cycle USB, and the stick holds every partition.
# (The screen still turns off.) Lift this once the system runs from eMMC and resume is proven.
on boot && property:ro.boot.gbos.target=duet
    write /sys/power/wake_lock gbos-no-suspend
RC
sudo setfattr -n security.selinux -v u:object_r:vendor_configs_file:s0 $SV/etc/init/gbos.rc
sudo setfattr -n security.selinux -v u:object_r:vendor_configs_file:s0 $SV/etc/permissions/android.hardware.ethernet.xml

# 8. Logs on the stick. Everything Android writes to /data is metadata-encrypted, and dmesg/logcat live in RAM, so
#    a boot that hangs or is powered off leaves nothing readable. build_usb.sh adds an ext4 partition (GPT name
#    gbos_logs, label GBOS-LOGS); gbos-logsave writes each boot's kernel log and logcat there. ChromeOS's Files app
#    shows it when the stick is in (and duet-logs.sh copies it). Runs wherever the partition exists (the Duet, and
#    the USB image under QEMU); without it (QEMU's own disk) it exits at once.
#    It was FAT32 until boot 7: on the Duet's boots 5 and 6 nothing Android wrote to it through the mounted FAT
#    reached the stick (boot 6: byte for byte as built, apart from fsck_msdos's own write), while Android's ext4
#    /metadata on the same stick kept everything (notes/FINDINGS.md). So now ext4, a small copy of each boot on
#    /metadata as the control, and probes that read the stick back.
sudo tee $SV/bin/gbos-logsave.sh >/dev/null <<'EOF'
#!/system/bin/sh
# gbos-duet (scripts/vendor.sh step 8): keep each boot's logs on the stick's GBOS-LOGS partition (ext4).
# init starts this at on init, post-fs-data and boot completed. A start while it runs does nothing, so the later
# ones only act if an earlier one died. Each step goes to the kernel log at level 3 (the panel, and pstore's
# console record after a warm reboot), and /dev/.gbos-logsave keeps the last step for a later start to report.
#
# Boots 5 and 6 on the Duet lost everything written to the old FAT32 GBOS-LOGS, although the logger ran all
# session, while /metadata (ext4) on the same stick kept Android's writes. Until that is understood:
#  - a small copy of each boot goes to /metadata/gbos-logs (steps, probes, kernel log, logcat warnings and errors;
#    about 2.5 MiB, newest boot only): the place known to keep writes, as the control;
#  - probes: write a fresh line, sync, drop the page cache, read it back, so the data comes from the stick itself.
#    "ok" means the stick returned it then; if it's gone in ChromeOS afterwards, the stick lost it at the reboot.
#    Results at level 3 and in probes.txt on both partitions. Probes run after mounting, at boot completed,
#    every 10 minutes and when init stops this service at shutdown.
P=/dev/block/by-name/gbos_logs; M=/mnt/gbos_logs; KEEP=8; ST=/dev/.gbos-logsave; X=/metadata/gbos-logs
umask 022   # files 644, folders 755: ChromeOS's Files app reads them as chronos
K() { echo "<$1>gbos-logsave: $2" > /dev/kmsg; }
step() { echo "$*" > $ST; K 3 "$*"; [ -d $X ] && echo "$(cut -d' ' -f1 /proc/uptime) $*" >> $X/steps.txt; }
up() { cut -d' ' -f1 /proc/uptime; }
probe() { # $1 directory, $2 its name, $3 when
  [ -d "$1" ] || return
  s="probe $3, $(date -u +%H:%M:%S) UTC, uptime $(up) s, $$-$RANDOM"
  echo "$s" > $1/probe.txt; sync; echo 1 > /proc/sys/vm/drop_caches   # page cache only: quick (init allows 3 s at shutdown)
  r=$(cat $1/probe.txt 2>&1)
  if [ "$r" = "$s" ]; then r=ok; else r="LOST: read back \"$(echo "$r" | head -c 80)\""; fi
  K 3 "probe $2 ($3): $r"; echo "$(date -u +%T) up $(up) s, $3: $r" >> $1/probes.txt; sync
}
run=$(( $(cat $ST.runs 2>/dev/null || echo 0) + 1 )); echo $run > $ST.runs
# The copy on /metadata (mounted by first-stage init, so already there): this boot only, plus the previous
# boot's steps and probes. Only with 5 MiB free, so vold's keys there never run short.
if [ $run = 1 ] && grep -q ' /metadata ' /proc/mounts; then
  rm -rf $X.prev; [ -d $X ] && { mkdir $X.prev; mv $X/steps.txt $X/probes.txt $X.prev/ 2>/dev/null; rm -rf $X; }
  set -- $(df -k /metadata | tail -n 1); [ "${4:-0}" -gt 5120 ] && mkdir -m 755 $X
fi
[ $run = 1 ] || step "start $run at $(up) s: the previous start died after: $(cat $ST 2>/dev/null)"
i=0; while [ ! -b $P ] && [ $i -lt 10 ]; do sleep 1; i=$((i + 1)); done
[ -b $P ] || { step "no $P: no logs on the stick this boot"; exit 0; }
mkdir -p $M
if ! grep -q " $M " /proc/mounts; then
  # A hang or a power-off can leave the journal to replay or worse: check first, preen, then fix whatever it
  # finds. Only before this boot's first mount: an earlier start may still have it mounted.
  [ -e $ST.mounted ] || { e2fsck -p $P >/dev/null 2>&1; [ $? -le 1 ] || e2fsck -y $P >/dev/null 2>&1; }
  err=$(mount -t ext4 -o noatime,nosuid,nodev,noexec $P $M 2>&1) || { step "mount $P failed: $err"; exit 1; }
  touch $ST.mounted
fi
step "mounted $(readlink -f $P) on $M"
[ -s $M/README.txt ] || {
  echo "Googlebook OS (gbos-duet) logs, one folder per boot: boot-<number>_<start time, UTC>. The newest 8 are kept."
  echo "  info.txt                  kernel version and command line, board; once booted, the GPU Android draws with"
  echo "  kernel.txt                the kernel log (dmesg) from power-on to the end of the boot"
  echo "  logcat.txt                Android's log (main, system, crash, events); older parts in logcat.txt.1 to .8"
  echo "  props-boot-completed.txt  Android's properties once it reports boot completed (missing: it never did)"
  echo "  pstore-previous-boot/     what the boot BEFORE this one left in RAM (pstore), if it ended in a warm reboot"
  echo "  probes.txt                whether the stick returned what was just written: after mounting, at boot completed, every 10 min, at shutdown"
  echo "A copy of the newest boot's essentials is on the stick's metadata partition, gbos-logs/."
  echo "The last 15 seconds or so before a hang or a power-off may be missing. More: docs/duet-usb.md in the gbos-duet repo."
} > $M/README.txt
n=$(cat $M/next-boot.txt 2>/dev/null); case "$n" in ''|*[!0-9]*) n=1;; esac
echo $((n + 1)) > $M/next-boot.txt
step "boot $n (next-boot.txt now $(cat $M/next-boot.txt))"
D=$M/$(printf 'boot-%05d' $n)_$(date -u +%Y%m%d-%H%M%S)
t=0; until err=$(mkdir $D 2>&1); do
  t=$((t + 1)); step "mkdir $D failed (try $t): $err"; [ $t -lt 5 ] || exit 1; sleep 2
done
step "logging to $D"
set -- $M/boot-*; while [ $# -gt $KEEP ]; do rm -rf "$1"; shift; done
{ echo "boot $n, started $(date -u)"; [ $run = 1 ] || echo "(logger start $run: the earlier one died; see gbos-logsave in kernel.txt)"
  uname -a; echo; cat /proc/cmdline; echo
  tr '\0' ' ' < /proc/device-tree/compatible; echo; } > $D/info.txt 2>&1
[ -d $X ] && cp $D/info.txt $X/
dmesg -w > $D/kernel.txt 2>&1 &
( while :; do logcat -b main,system,crash,events -v threadtime -f $D/logcat.txt -r 8192 -n 8 2>/dev/null; sleep 2; done ) &
# (plus setup's and GmsCore checkin's decisions, logged at info: "Requesting checkin", "Check required OTA",
# "Skip checkin since NETWORK_SKIPPED"; setup finishing is boot 7's goal)
[ -d $X ] && ( while :; do logcat -b main,system,crash -v threadtime '*:W' SetupWizard:I DesktopSetupWizard:I \
  PixelSetupWizard:I Checkin:I -f $X/logcat-w.txt -r 256 -n 3 2>/dev/null; sleep 2; done ) &
( i=0; while ! grep -q ' /sys/fs/pstore ' /proc/mounts && [ $i -lt 60 ]; do sleep 1; i=$((i + 1)); done
  if ls /sys/fs/pstore/* >/dev/null 2>&1; then mkdir $D/pstore-previous-boot; cp /sys/fs/pstore/* $D/pstore-previous-boot/; fi ) &
probe $D GBOS-LOGS start; probe $X metadata start
( while [ "$(getprop sys.boot_completed)" != 1 ]; do sleep 5; done; getprop > $D/props-boot-completed.txt
  { echo; echo "Booted after $(up) s. SurfaceFlinger draws with (ro.hardware.egl=$(getprop ro.hardware.egl)):"
    dumpsys SurfaceFlinger 2>/dev/null | grep -E '^GLES: |EGL implementation'; } >> $D/info.txt
  [ -d $X ] && cp $D/info.txt $X/
  probe $D GBOS-LOGS "boot completed"; probe $X metadata "boot completed" ) &
# The kernel log's copy on /metadata: the whole ring buffer (log_buf_len=2M on the Duet's command line), capped.
snap() { [ -d $X ] && dmesg 2>/dev/null | tail -c 1500000 > $X/kernel.txt; }
# Shutdown: init stops services with SIGTERM before it unmounts. Save, flush, and check one last time.
# init SIGKILLs a service still running 3 s after the SIGTERM (QEMU: the old order, snapshot first, got cut off).
bye() { step "stopping at $(up) s (shutdown or reboot)"; probe $D GBOS-LOGS shutdown; probe $X metadata shutdown; snap; exit 0; }
trap bye TERM
# Flush often, so a hang or a power-off loses seconds, not minutes. If the partition fills up anyway (logcat is
# capped at 72 MiB a boot, the kernel log isn't), drop the oldest other boot.
k=0
while :; do
  sleep 15 & wait $!   # (wait, so a SIGTERM runs bye at once)
  k=$((k + 1)); sync; chmod -R a+rX $D $X 2>/dev/null   # logcat makes its files 640
  [ $((k % 4)) = 0 ] && snap
  [ $((k % 40)) = 0 ] && { probe $D GBOS-LOGS "every 10 min"; probe $X metadata "every 10 min"; }
  set -- $(df -k $M | tail -n 1)
  if [ "${4:-0}" -lt 65536 ]; then set -- $M/boot-*; [ $# -gt 1 ] && rm -rf "$1"; fi
done
EOF
sudo chmod 755 $SV/bin/gbos-logsave.sh; sudo setfattr -n security.selinux -v u:object_r:vendor_file:s0 $SV/bin/gbos-logsave.sh
#    Started in "on init", right after the system's init.rc has started logd and mounted pstore, so it covers a boot
#    that dies before /data is mounted; started again at post-fs-data and boot completed in case it died (boot 5). su like the other gbos services (no policy of our own yet; permissive).
sudo tee $SV/etc/init/gbos-logsave.rc >/dev/null <<'EOF'
service gbos-logsave /vendor/bin/gbos-logsave.sh
    user root
    group root log
    disabled
    oneshot
    stdio_to_kmsg
    seclabel u:r:su:s0

# A start while it runs is a no-op: the later two only matter if an earlier start died.
on init
    start gbos-logsave

on post-fs-data
    start gbos-logsave

on property:sys.boot_completed=1
    start gbos-logsave
EOF
sudo setfattr -n security.selinux -v u:object_r:vendor_configs_file:s0 $SV/etc/init/gbos-logsave.rc
sudo find $SV/firmware $SV/lib/modules -exec setfattr -n security.selinux -v u:object_r:vendor_file:s0 {} +
#    goldfish-logcat (init.ranchu.rc, class main) copies logcat to the emulator's /dev/hvc1 with ${ro.boot.logcat}
#    as its filter. Neither our QEMU nor the Duet command line sets androidboot.logcat, so it failed and restarted
#    every 5 s all boot long, an init error on the console each time (on the Duet: the panel). We read logcat over
#    adb/gsh.py instead. Disabled; `start goldfish-logcat` still works by hand.
sedl '/^service goldfish-logcat /a\    disabled' $SV/etc/init/hw/init.ranchu.rc
sudo grep -A1 '^service goldfish-logcat ' $SV/etc/init/hw/init.ranchu.rc | grep -q '^    disabled$'
#    dlkm_loader and the zram modprobe load the emulator kernel's modules (/vendor/lib/modules, /system/lib/modules).
#    Only the default QEMU guest runs that kernel. Under ours (the Duet, GUEST=usb) every module fails ("Exec format
#    error", struct module size) and dlkm_loader aborts with a backtrace on the console; zram is built in anyway.
#    So both move to an early-init action for androidboot.gbos.target=qemu.
sedl -e '/^    start vendor.dlkm_loader$/d' -e '\#^    exec u:r:modprobe:s0 -- /system/bin/modprobe -a -d /system/lib/modules zram.ko$#d' \
  $SV/etc/init/hw/init.ranchu.rc
sudo tee -a $SV/etc/init/hw/init.ranchu.rc >/dev/null <<'EOF'

# gbos-duet (scripts/vendor.sh): the emulator kernel's modules, only where that kernel runs (default QEMU guest)
on early-init && property:ro.boot.gbos.target=qemu
    start vendor.dlkm_loader
    exec u:r:modprobe:s0 -- /system/bin/modprobe -a -d /system/lib/modules zram.ko
EOF
[ "$(sudo grep -c -E '^    (start vendor.dlkm_loader|exec u:r:modprobe:s0 -- /system/bin/modprobe -a -d /system/lib/modules zram.ko)$' \
    $SV/etc/init/hw/init.ranchu.rc)" = 2 ] && sudo grep -q '^on early-init && property:ro.boot.gbos.target=qemu$' $SV/etc/init/hw/init.ranchu.rc
#    gbos-net (step 4: static IP for QEMU user-net) only under QEMU; on the Duet, EthernetService does DHCP.
sedl 's/^on property:sys.usb.config=adb$/on property:sys.usb.config=adb \&\& property:ro.boot.gbos.target=qemu/' $SV/etc/init/gbos-net.rc
sudo grep -q 'gbos.target=qemu' $SV/etc/init/gbos-net.rc
# 9. GPU (Duet): Mesa 25.3 Panfrost (GLES 3.1) for the Mali-G72, the GLES driver from the kukui LineageOS port's v7
#    vendor (sources.sh; Apache-2.0 port, MIT Mesa). Checked on the host: armv8-a generic, every LSE atomic behind
#    the outline-atomics check (unguarded.sh: none), every symbol resolves against our vendor + the LLNDK
#    (symcheck.py), our own libdrm and libui included. Mesa reads buffer layouts through libui's
#    GraphicBufferMapper, i.e. our minigbm mapper, as on their krane. Only GLES: Vulkan stays SwiftShader (pastel),
#    the compositor stays on GLES (skiaglthreaded, as theirs), drm_hwcomposer stays on the client backend.
#    Selected by the Duet's command line (kernel/cmdline-duet.txt: androidboot.hardwareegl=mesa -> ro.hardware.egl,
#    step 1). Boot 5 (Dec 6) had a per-boot selector with a CPU fallback and a watchdog; the GPU worked ("much
#    smoother"), so they were removed: the Duet always draws with the Mali. QEMU has no Mali and keeps ANGLE on
#    SwiftShader (run_qemu.sh puts hardwareegl=angle in the Duet command line; EGL=mesa keeps Mesa, which makes
#    SurfaceFlinger abort there: "no suitable EGLConfig"). Each boot's info.txt on GBOS-LOGS names the renderer.
KV=/mnt/kukui/vendor/lib64
for f in egl/libEGL_mesa.so egl/libGLESv1_CM_mesa.so egl/libGLESv2_mesa.so libgallium_dri.so; do
  sudo install -m 644 -o root -g root $KV/$f $SV/lib64/$f
  sudo setfattr -n security.selinux -v u:object_r:same_process_hal_file:s0 $SV/lib64/$f
done
unlabeled=$(sudo find $SV ! -type l ! -exec sh -c 'getfattr -n security.selinux "$1" >/dev/null 2>&1' _ {} \; -print)
[ -z "$unlabeled" ] || { echo "staged vendor files without an SELinux label:" >&2; echo "$unlabeled" >&2; exit 1; }
echo "vendor staged: $SV"
