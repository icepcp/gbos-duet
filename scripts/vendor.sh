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
sudo find $SV/firmware $SV/lib/modules -exec setfattr -n security.selinux -v u:object_r:vendor_file:s0 {} +
#    goldfish-logcat (init.ranchu.rc, class main) copies logcat to the emulator's /dev/hvc1 with ${ro.boot.logcat}
#    as its filter. Neither our QEMU nor the Duet command line sets androidboot.logcat, so it failed and restarted
#    every 5 s all boot long, an init error on the console each time (on the Duet: the panel). We read logcat over
#    adb/gsh.py instead. Disabled; `start goldfish-logcat` still works by hand.
sedl '/^service goldfish-logcat /a\    disabled' $SV/etc/init/hw/init.ranchu.rc
sudo grep -A1 '^service goldfish-logcat ' $SV/etc/init/hw/init.ranchu.rc | grep -q '^    disabled$'
#    gbos-net (step 4: static IP for QEMU user-net) only under QEMU; on the Duet, EthernetService does DHCP.
sedl 's/^on property:sys.usb.config=adb$/on property:sys.usb.config=adb \&\& property:ro.boot.gbos.target=qemu/' $SV/etc/init/gbos-net.rc
sudo grep -q 'gbos.target=qemu' $SV/etc/init/gbos-net.rc
unlabeled=$(sudo find $SV ! -type l ! -exec sh -c 'getfattr -n security.selinux "$1" >/dev/null 2>&1' _ {} \; -print)
[ -z "$unlabeled" ] || { echo "staged vendor files without an SELinux label:" >&2; echo "$unlabeled" >&2; exit 1; }
echo "vendor staged: $SV"
