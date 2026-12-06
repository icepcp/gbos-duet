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
sudo cp -a /mnt/cf/vk/lib64/hw/vulkan.pastel.so $SV/lib64/hw/vulkan.pastel.so
sudo tee -a $SV/build.prop >/dev/null <<'EOF'
# gbos-duet: guest (software) rendering under plain QEMU
ro.vendor.hwcomposer.mode=client
ro.vendor.hwcomposer.display_finder_mode=drm
ro.hardware.vulkan=pastel
ro.hardware.egl=angle
ro.hardware.gralloc=minigbm
debug.hwui.renderer=skiagl
service.adb.tcp.port=5555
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
#      while the Duet's only port holds the USB stick); adbd already listens on :5555 (step 1).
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
sudo tee $SV/etc/init/gbos.rc >/dev/null <<'RC'
# gbos-duet: hardware setup driven by the kernel command line (scripts/vendor.sh step 7)
on early-init
    setprop ro.sf.lcd_density ${ro.boot.lcd.density:-160}

# The Duet boots with loglevel=7 so that pstore's console record (and the panel) carry the whole kernel boot and
# first-stage init. Once Android proper starts, warnings only: init and SELinux (permissive) would flood the console.
on early-init && property:ro.boot.gbos.target=duet
    write /proc/sys/kernel/printk 4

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
#    a boot that hangs or is powered off leaves nothing readable. build_usb.sh adds a FAT32 partition (GPT name
#    gbos_logs, label GBOS-LOGS); gbos-logsave writes each boot's kernel log and logcat there. ChromeOS's Files app
#    shows it when the stick is in (and duet-logs.sh copies it), any computer can read it. Runs wherever the
#    partition exists (the Duet, and the USB image under QEMU); without it (QEMU's own disk) it exits at once.
sudo tee $SV/bin/gbos-logsave.sh >/dev/null <<'EOF'
#!/system/bin/sh
# gbos-duet (scripts/vendor.sh step 8): keep each boot's logs on the stick's GBOS-LOGS partition.
P=/dev/block/by-name/gbos_logs; M=/mnt/gbos_logs; KEEP=8
i=0; while [ ! -b $P ] && [ $i -lt 10 ]; do sleep 1; i=$((i + 1)); done
[ -b $P ] || exit 0
mkdir -p $M
if ! grep -q " $M " /proc/mounts; then
  # A hang or a power-off leaves lost clusters and over-long files: repair first. -f, because preen mode alone
  # trusts the FAT's clean bit, which Linux never sets (Linux keeps its own dirty flag in the boot sector, so the
  # kernel still warns "not properly unmounted" after this; harmless once fsck has run).
  fsck_msdos -p -f $P >/dev/null 2>&1 || fsck_msdos -y $P >/dev/null 2>&1
  mount -t vfat -o noatime,nosuid,nodev,noexec,dirsync,utf8 $P $M || exit 1
fi
# (echo, not a heredoc: mksh puts heredocs in a temp file under /data/local/tmp, and /data isn't mounted yet)
[ -s $M/README.txt ] || {
  echo "Googlebook OS (gbos-duet) logs, one folder per boot: boot-<number>_<start time, UTC>. The newest 8 are kept."
  echo "  info.txt                  kernel version and command line, board"
  echo "  kernel.txt                the kernel log (dmesg) from power-on to the end of the boot"
  echo "  logcat.txt                Android's log (main, system, crash, events); older parts in logcat.txt.1 to .8"
  echo "  props-boot-completed.txt  Android's properties once it reports boot completed (missing: it never did)"
  echo "  pstore-previous-boot/     what the boot BEFORE this one left in RAM (pstore), if it ended in a warm reboot"
  echo "  gpu.txt                   GPU or CPU rendering this boot, and why; a GPU fallback's reason and logs"
  echo "gbos.cfg holds settings read at every boot. gpu-failed, if present, keeps this image on CPU rendering after"
  echo "the GPU failed once (delete it to try again)."
  echo "The last 15 seconds or so before a hang or a power-off may be missing. More: docs/duet-usb.md in the gbos-duet repo."
} > $M/README.txt
[ -s $M/gbos.cfg ] || {
  echo "# gbos-duet settings, read at every boot. Edit from ChromeOS's Files app or any computer. Lines with # are off."
  echo "#"
  echo "# gpu: how Android draws the screen. Not set: auto."
  echo "#   auto  the Mali GPU (Mesa Panfrost). If it fails, the boot falls back to the CPU by itself, and later boots of"
  echo "#         the same image stay on the CPU (file gpu-failed). A new image tries the GPU again."
  echo "#   on    the GPU at every boot, even after a failure (a failing boot still falls back)"
  echo "#   off   the CPU (SwiftShader), as before GPU support. If the screen stays black or frozen, remove the # below."
  echo "#gpu=off"
} > $M/gbos.cfg
n=$(cat $M/next-boot.txt 2>/dev/null); case "$n" in ''|*[!0-9]*) n=1;; esac
echo $((n + 1)) > $M/next-boot.txt
D=$M/$(printf 'boot-%05d' $n)_$(date -u +%Y%m%d-%H%M%S)
mkdir $D || exit 1
set -- $M/boot-*; while [ $# -gt $KEEP ]; do rm -rf "$1"; shift; done
{ echo "boot $n, started $(date -u)"; uname -a; echo; cat /proc/cmdline; echo
  tr '\0' ' ' < /proc/device-tree/compatible; echo; } > $D/info.txt 2>&1
dmesg -w > $D/kernel.txt 2>&1 &
( while :; do logcat -b main,system,crash,events -v threadtime -f $D/logcat.txt -r 8192 -n 8; sleep 2; done ) &
( i=0; while ! grep -q ' /sys/fs/pstore ' /proc/mounts && [ $i -lt 60 ]; do sleep 1; i=$((i + 1)); done
  if ls /sys/fs/pstore/* >/dev/null 2>&1; then mkdir $D/pstore-previous-boot; cp /sys/fs/pstore/* $D/pstore-previous-boot/; fi ) &
( while [ "$(getprop sys.boot_completed)" != 1 ]; do sleep 5; done; getprop > $D/props-boot-completed.txt ) &
# FAT has no journal: flush often, so a hang or a power-off loses seconds, not minutes. If the partition fills up
# anyway (logcat is capped at 72 MiB a boot, the kernel log isn't), drop the oldest other boot.
while :; do
  sleep 15; sync
  set -- $(df -k $M | tail -n 1)
  if [ "${4:-0}" -lt 65536 ]; then set -- $M/boot-*; [ $# -gt 1 ] && rm -rf "$1"; fi
done
EOF
sudo chmod 755 $SV/bin/gbos-logsave.sh; sudo setfattr -n security.selinux -v u:object_r:vendor_file:s0 $SV/bin/gbos-logsave.sh
#    Started in "on init", right after the system's init.rc has started logd and mounted pstore, so it covers a boot
#    that dies before /data is mounted. su like the other gbos services (no policy of our own yet; permissive).
sudo tee $SV/etc/init/gbos-logsave.rc >/dev/null <<'EOF'
service gbos-logsave /vendor/bin/gbos-logsave.sh
    user root
    group root log
    disabled
    oneshot
    seclabel u:r:su:s0

on init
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
#    The read-only default doesn't change (ro.hardware.egl=angle from the command line: ANGLE on SwiftShader).
#    gbos-gpu picks Mesa per boot (in post-fs-data) through persist.graphics.egl, tried before ro.hardware.egl
#    (frameworks/native Loader.cpp). That loader neither falls back nor clears the property when the driver
#    fails: every GL process aborts. So gbos-gpu-watch decides success (SurfaceFlinger's renderer line names the
#    Mali) or failure (Mesa didn't load, SurfaceFlinger restarts, a non-Mali renderer, no renderer line in 120 s,
#    GPU faults in dmesg), and on failure clears the property, restarts the framework (stop; start: no reboot,
#    which on a Duet means the developer screen and ChromeOS), and leaves gpu-failed on GBOS-LOGS so later boots
#    of the same build stay on the CPU. gbos.cfg on GBOS-LOGS overrides (gpu=off|on|auto); gpu.txt in each boot
#    folder says what happened. Default: auto (Mesa only if a render node is driven by panfrost, so never under
#    QEMU, which has no Mali; and only for androidboot.gbos.target=duet); androidboot.gbos.gpu=... on
#    the command line overrides both (QEMU tests of the fallback). With the GPU, desktop window shadows go off,
#    as in the kukui port: on the G72 that pass takes ~24 ms and halves the frame rate.
KV=/mnt/kukui/vendor/lib64
for f in egl/libEGL_mesa.so egl/libGLESv1_CM_mesa.so egl/libGLESv2_mesa.so libgallium_dri.so; do
  sudo install -m 644 -o root -g root $KV/$f $SV/lib64/$f
  sudo setfattr -n security.selinux -v u:object_r:same_process_hal_file:s0 $SV/lib64/$f
done
sudo tee $SV/bin/gbos-gpu.sh >/dev/null <<'EOF'
#!/system/bin/sh
# gbos-duet (scripts/vendor.sh step 9): GPU (Mesa Panfrost) or CPU (ANGLE on SwiftShader) rendering, per boot.
#   select: exec_start in post-fs-data, right after the persistent properties load, before zygote and
#           SurfaceFlinger (class core, started in "on boot") start
#   watch:  started by select when the GPU is on; falls back to the CPU if the GPU doesn't work
M=/mnt/gbos_logs; MODE=$1
mounted() { grep -q " $M " /proc/mounts; }
if [ "$MODE" = select ]; then
  i=0; while [ -b /dev/block/by-name/gbos_logs ] && ! mounted && [ $i -lt 30 ]; do sleep 1; i=$((i + 1)); done
fi
if mounted; then S=$M; d=$(ls -d $M/boot-* 2>/dev/null | tail -n 1); L=${d:-$M}/gpu.txt
else S=/data/vendor/gbos-gpu; mkdir -p $S; L=$S/gpu.txt; fi
ID=$(cat /proc/version /vendor/bin/gbos-gpu.sh /vendor/lib64/libgallium_dri.so 2>/dev/null | sha256sum | cut -c1-16)
log() { echo "[$(cut -d' ' -f1 /proc/uptime) s] $*" >> $L; }
cfg() { sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\([A-Za-z0-9_]*\).*/\1/p" $M/gbos.cfg 2>/dev/null | tail -n 1; }
cpu() { setprop persist.graphics.egl ""; setprop persist.wm.debug.desktop_use_window_shadows ""; }
kern() { dmesg | grep -i -E "panfrost|mali" | tail -n $1 | sed 's/^/    kernel: /' >> $L; }

if [ "$MODE" = select ]; then
  # persistent properties load asynchronously; set ours after, or last boot's stored value would win
  i=0; while [ "$(getprop ro.persistent_properties.ready)" != true ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
  mode=$(getprop ro.boot.gbos.gpu); src="kernel command line"
  [ -n "$mode" ] || { mode=$(cfg gpu); src=gbos.cfg; }
  [ -n "$mode" ] || { [ "$(getprop ro.boot.gbos.target)" = duet ] && mode=auto || mode=off; src="default for $(getprop ro.boot.gbos.target)"; }
  log "gpu=$mode ($src), build $ID"
  # auto only tries Mesa on a bound Panfrost GPU: none under QEMU, or on a Duet whose Panfrost didn't probe
  gpudev=$(for r in /sys/class/drm/renderD*; do readlink $r/device/driver; done 2>/dev/null | grep -c panfrost)
  if [ "$mode" = auto ] && [ "$gpudev" = 0 ]; then
    mode=off; log "no render node driven by panfrost ($(ls /sys/class/drm | tr '\n' ' ')): CPU rendering"
  fi
  if [ "$mode" = auto ] && [ -s $S/gpu-failed ]; then
    if [ "$(head -n 1 $S/gpu-failed)" = "$ID" ]; then
      mode=off; log "the GPU failed before with this build ($(sed -n 2p $S/gpu-failed)): CPU rendering"
      log "  to try again: gpu=on in gbos.cfg, delete gpu-failed, or a new image"
    else rm -f $S/gpu-failed; log "gpu-failed is from another build: trying the GPU again"; fi
  fi
  case "$mode" in
    auto|on) setprop persist.graphics.egl mesa; setprop persist.wm.debug.desktop_use_window_shadows false
      log "GPU: persist.graphics.egl=mesa (Mesa Panfrost); desktop window shadows off"; start vendor.gbos-gpu-watch;;
    *) cpu; log "CPU: persist.graphics.egl cleared, so ro.hardware.egl=$(getprop ro.hardware.egl) (ANGLE on SwiftShader)";;
  esac
  kern 20; exit 0
fi

# watch
fail() {
  { echo "$ID"; echo "$*"; } > $S/gpu-failed; cpu
  log "FALLBACK to CPU rendering: $*"; kern 40
  logcat -d -b main,crash -s SurfaceFlinger libEGL RenderEngine DEBUG | tail -n 80 | sed 's/^/    logcat: /' >> $L
  log "restarting the framework (stop; start), no reboot"; sync
  stop; sleep 2; start; exit 0
}
faults() { dmesg | grep -c -i -E "panfrost.*(timeout|fault|unhandled)"; }
sf=; restarts=0; up=0; ok=
while :; do
  sleep 2
  p=$(pidof surfaceflinger)
  if [ -n "$p" ] && [ "$p" != "$sf" ]; then [ -n "$sf" ] && restarts=$((restarts + 1)); sf=$p; up=0; fi
  [ -n "$p" ] && up=$((up + 2))
  if [ -z "$ok" ]; then
    e=$(logcat -d -b main,crash -s libEGL | grep -m 1 -E "couldn't find an OpenGL ES implementation|load_driver\(/vendor/lib64/egl/lib[A-Za-z0-9_]*_mesa")
    [ -n "$e" ] && fail "Mesa didn't load: ${e#*: }"
    [ $restarts -ge 2 ] && fail "SurfaceFlinger restarted $restarts times"
    r=$(logcat -d -s SurfaceFlinger | grep "renderer  :" | tail -n 1)
    case "$r" in
      *Mali*|*Panfrost*|*panfrost*) ok=1; log "GPU works: ${r#*renderer  : }"
        log "  $(logcat -d -s SurfaceFlinger | grep 'version   :' | tail -n 1 | sed 's/.*version   : //')"; kern 10;;
      *renderer*) [ -n "$p" ] && fail "SurfaceFlinger renders on ${r#*renderer  : }, not the Mali";;
      *) [ $up -ge 120 ] && fail "no renderer line from SurfaceFlinger after $up s";;
    esac
    [ "$(faults)" -ge 3 ] && fail "$(faults) GPU faults or timeouts in the kernel log before the UI came up"
  else
    # working: keep an eye on GPU hangs (a hung Mali leaves SurfaceFlinger alive on a frozen screen)
    sleep 28; [ "$(faults)" -ge 10 ] && fail "$(faults) GPU faults or timeouts in the kernel log"
  fi
done
EOF
sudo chmod 755 $SV/bin/gbos-gpu.sh; sudo setfattr -n security.selinux -v u:object_r:vendor_file:s0 $SV/bin/gbos-gpu.sh
sudo tee $SV/etc/init/gbos-gpu.rc >/dev/null <<'EOF'
service vendor.gbos-gpu /vendor/bin/gbos-gpu.sh select
    user root
    group root log graphics
    disabled
    oneshot
    seclabel u:r:su:s0

service vendor.gbos-gpu-watch /vendor/bin/gbos-gpu.sh watch
    user root
    group root log graphics
    disabled
    oneshot
    seclabel u:r:su:s0

# init.rc's post-fs-data runs load_persist_props itself (its load_persist_props_action is only queued, and runs
# after "boot", i.e. after SurfaceFlinger has started). Vendor .rc files are parsed after init.rc, so this runs
# after that load and before zygote-start and boot.
on post-fs-data
    exec_start vendor.gbos-gpu
EOF
sudo setfattr -n security.selinux -v u:object_r:vendor_configs_file:s0 $SV/etc/init/gbos-gpu.rc
unlabeled=$(sudo find $SV ! -type l ! -exec sh -c 'getfattr -n security.selinux "$1" >/dev/null 2>&1' _ {} \; -print)
[ -z "$unlabeled" ] || { echo "staged vendor files without an SELinux label:" >&2; echo "$unlabeled" >&2; exit 1; }
echo "vendor staged: $SV"
