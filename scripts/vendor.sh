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
#    ro.hardware.vulkan the same way (init.ranchu.rc, from androidboot.hardware.vulkan): pastel (SwiftShader) only
#    under QEMU, where ANGLE needs it (run_qemu.sh adds it). The Duet has no Vulkan driver (boot 8: Chrome chose
#    ANGLE on SwiftShader Vulkan, and its GPU process crashed every ~2 s, "Bad file descriptor" exporting a sync fd
#    SwiftShader can't export; pages flickered and never showed). Without Vulkan, Chrome draws with GLES on the
#    Mali (Mesa, step 9). Its features are withdrawn in step 3b. The Mali's own Vulkan (PanVK) refuses Bifrost
#    v6 unless forced (PAN_I_WANT_A_BROKEN_VULKAN_DRIVER, the kukui port) and reports Vulkan 1.0 only.
sudo cp -a /mnt/cf/vk/lib64/hw/vulkan.pastel.so $SV/lib64/hw/vulkan.pastel.so
sudo tee -a $SV/build.prop >/dev/null <<'EOF'
# gbos-duet: guest (software) rendering under plain QEMU
ro.vendor.hwcomposer.mode=client
ro.vendor.hwcomposer.display_finder_mode=drm
ro.hardware.gralloc=minigbm
debug.hwui.renderer=skiagl
debug.sf.nobootanimation=1
EOF

# 2. Single GPT disk: data/metadata by partition name (initrd fstab gets the same edit in build_qemu_disk.sh).
sedl -e 's#^/dev/block/vdc #/dev/block/by-name/userdata #' \
  -e 's#^/dev/block/platform/a003c00.virtio_mmio/by-name/metadata#/dev/block/by-name/metadata#' \
  -e '/^\/dev\/block\/by-name\/userdata[[:space:]]/s#[[:space:]]wait,check,#&formattable,#' $SV/etc/fstab.ranchu
# /data is formattable: a userdata whose first 4 KiB are zeros (libcutils partition_wiped) is formatted on first
# boot, at the partition's full size, inside metadata encryption. The eMMC installer relies on it (its userdata is
# zeros, as the eMMC's size isn't known at build time). Without it, a zeroed userdata goes down fs_mgr's "mount the
# existing encrypted /data" path and init reboots forever; and the installer's first try, a small ext4, was
# encrypted in place at its own 8 MiB (fs_mgr keeps a mountable filesystem's size). The live stick is unaffected: its
# userdata carries a full-size ext4 (build_usb.sh), which is mountable, so never "wiped".
[ "$(sudo grep -c '^/dev/block/by-name/userdata .*wait,check,formattable,' $SV/etc/fstab.ranchu)" = 1 ] ||
  { echo "fstab.ranchu: /data isn't formattable" >&2; exit 1; }

# 3. Ranchu HALs that abort in a loop without the emulator host -> remove service + VINTF declaration:
#    the fingerprint HAL ("Could not open the sensor service: 'fingerprintlisten'"). The sensors multihal stays, with
#    the Duet's sub-HAL in place of ranchu's (step 7b).
sudo rm -f $SV/etc/init/android.hardware.biometrics.fingerprint-service.ranchu.rc \
  $SV/etc/vintf/manifest/android.hardware.biometrics.fingerprint-service.ranchu.xml
#    And bt_vhci_forwarder, the bridge to the emulator host's virtual Bluetooth controller (/dev/vhci, virtio
#    console): it ran on the Duet too (boot 8), and with hci_vhci loaded it would add a fake controller.
sudo rm -f $SV/bin/bt_vhci_forwarder
sedl '/^service bt_vhci_forwarder /,/^$/d' $SV/etc/init/hw/init.ranchu.rc
if sudo grep -q bt_vhci_forwarder $SV/etc/init/hw/init.ranchu.rc; then echo "bt_vhci_forwarder still in init.ranchu.rc" >&2; exit 1; fi
# ranchu-adb-start (at boot completed) sets adb_enabled=1 ("enables Adb-over-USB which is wrong but this is all we
# have", its own comment): only where adb is wanted, androidboot.gbos.adbtcp=1 (gbos-system.rc, graft.sh; COMPAT.md #1).
sedl 's/^on sys-boot-completed-set$/on sys-boot-completed-set \&\& property:ro.boot.gbos.adbtcp=1/' $SV/etc/init/hw/init.ranchu.rc
sudo grep -q '^on sys-boot-completed-set && property:ro.boot.gbos.adbtcp=1$' $SV/etc/init/hw/init.ranchu.rc

# 3b. Only the Duet's hardware. The emulator's vendor describes a phone (handheld_core_hardware.xml) and simulates its
#    parts, so Android believed in a fingerprint reader (setup offered to enroll one: boot 7), three cameras (a
#    rendered scene), UWB, Thread, a context hub, a vibrator, and a compass, barometer, thermometer, humidity and
#    proximity sensor. Remove the simulations, and take every missing feature off the list in one Duet file
#    (unavailable-feature wins whichever file declared it). Kept: the accelerometer, gyroscope and light sensor the
#    Duet has behind its EC (no sensors HAL yet: COMPAT #8). Its two cameras (COMPAT #20) are declared by step 9f
#    (camera, camera.any, camera.front); not autofocus (fixed focus for now), flash, external or the capabilities. No Vulkan either (step 1): the four
#    Vulkan features go too, so apps take their GLES path. Under QEMU, ANGLE still uses SwiftShader Vulkan inside
#    the GLES driver, which needs no feature.
sudo rm -f $SV/bin/hw/android.hardware.biometrics.fingerprint-service.ranchu $SV/etc/permissions/android.hardware.fingerprint.prebuilt.xml \
  $SV/bin/hw/android.hardware.camera.provider.ranchu $SV/bin/hw/android.hardware.camera.provider.ranchu_minigbm \
  $SV/bin/hw/android.hardware.camera.provider@2.7-service-google $SV/etc/init/android.hardware.camera.provider.ranchu.rc \
  $SV/etc/init/android.hardware.camera.provider.ranchu_minigbm.rc $SV/etc/init/android.hardware.camera.provider@2.7-service-google.rc \
  $SV/etc/vintf/manifest/android.hardware.camera.provider.ranchu.xml $SV/etc/vintf/manifest/android.hardware.camera.provider@2.7-service-google.xml \
  $SV/etc/config/emu_camera_*.json $SV/etc/permissions/android.hardware.camera.*.prebuilt.xml $SV/etc/permissions/android.hardware.uwb.xml \
  $SV/apex/com.android.hardware.uwb.apex $SV/apex/com.android.hardware.threadnetwork-simulation-rcp.apex \
  $SV/apex/com.android.hardware.contexthub.apex $SV/apex/com.android.hardware.vibrator.apex \
  $SV/etc/permissions/android.hardware.vulkan.compute.xml $SV/etc/permissions/android.hardware.vulkan.level.xml \
  $SV/etc/permissions/android.hardware.vulkan.version.xml $SV/etc/permissions/android.software.vulkan.deqp.level.xml
{ echo '<?xml version="1.0" encoding="utf-8"?>'
  echo '<!-- gbos-duet (scripts/vendor.sh step 3b): hardware the Lenovo Duet does not have, or has without a driver yet. -->'
  echo '<permissions>'
  for f in fingerprint camera.autofocus camera.flash camera.external camera.level.full \
           camera.capability.manual_post_processing camera.capability.manual_sensor camera.capability.raw camera.concurrent \
           sensor.compass sensor.barometer sensor.ambient_temperature sensor.relative_humidity sensor.proximity \
           uwb thread_network context_hub vulkan.level vulkan.version vulkan.compute; do echo "    <unavailable-feature name=\"android.hardware.$f\" />"; done
  echo '    <unavailable-feature name="android.software.vulkan.deqp.level" />'
  echo '</permissions>'; } | sudo tee $SV/etc/permissions/gbos-duet-hardware.xml >/dev/null
sudo setfattr -n security.selinux -v u:object_r:vendor_configs_file:s0 $SV/etc/permissions/gbos-duet-hardware.xml
#    And one the Duet has that the emulator doesn't declare: USB host (its USB-C port, the hub, sticks, keyboards).
#    SystemServer starts Android's USB service only when usb.host or usb.accessory is declared, or on an emulator
#    (ro.boot.qemu=1). Without it, getSystemService(UsbManager) is null, and Settings' battery page crashed on it
#    (boot 12, COMPAT #29: the reverse-charging check calls UsbManager.getDeviceList()). QEMU starts the service
#    regardless, so only `pm list features` can show this there. mica declares usb.accessory too; the Duet has no
#    USB gadget configured, so not that one.
sudo tee $SV/etc/permissions/android.hardware.usb.host.xml >/dev/null <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<!-- gbos-duet (scripts/vendor.sh step 3b): the Duet is a USB host. -->
<permissions>
    <feature name="android.hardware.usb.host" />
</permissions>
XML
sudo setfattr -n security.selinux -v u:object_r:vendor_configs_file:s0 $SV/etc/permissions/android.hardware.usb.host.xml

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

# 5b. Googlebook's serviceability service (COMPAT #29). Tips and Task Manager bind
#    vendor.google.desktop.serviceability.VendorServiceabilityService and crash when it isn't there (boot 8: "Failed to
#    bind to ..."; the user, Dec 8: Tips and Task Manager still crash). It's a mica vendor priv-app: Java only (261 KB,
#    no native code), requests no permissions, runs as system (sharedUserId android.uid.system), and reads /sys and
#    /proc for CPU, storage, battery, thermal and wireless details (`dev_config Audio soundcard` too; it handles that
#    binary's absence). Mica signs it with its platform key, so it's re-signed with ours (as graft.sh does for the
#    system side), or its system uid wouldn't match the framework's. Not its oat/ (cortex-a55 code: ART compiles it).
#    On mica it runs in a domain of its own (vendor_seapp_contexts: serviceability); here it's system_app.
d=$SV/priv-app/vendor.google.desktop.serviceability; a=vendor.google.desktop.serviceability.apk; t=$(mktemp -d)
apksigner sign --key $HOME/gbos-duet/keys/platform.pk8 --cert $HOME/gbos-duet/keys/platform.x509.pem \
  --in $MV/priv-app/vendor.google.desktop.serviceability/$a --out $t/$a
sudo mkdir -p $d; sudo install -m 644 -o root -g root $t/$a $d/$a; rm -rf $t
sudo setfattr -n security.selinux -v u:object_r:vendor_app_file:s0 $SV/priv-app $d $d/$a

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
#    Overlay planes (COMPAT #13, boot 15): the "generic" backend puts layers on the display controller's planes
#    (MT8183: OVL0's 4 and OVL_2L0's 2), so the display hardware composes them instead of SurfaceFlinger drawing
#    every pixel with the GPU each frame; what a plane can't show goes to one GPU-composed client layer. As the
#    kukui port runs krane: layers that need scaling (the OVLs can't scale) go to the GPU (scale_with_gpu), and the
#    kernel accepts framebuffers below 64x64 (kernel/patches/0006: the 42 px status bar). Until boot 14 this was the
#    "client" backend (everything GPU-composed into one buffer on the primary plane, as ranchu's client mode).
#    Under QEMU, virtio-gpu has a primary and a cursor plane only, so nearly everything stays client there.
#    Boots 15 and 16 on the Duet: no refused framebuffers, no failed commits, nothing wrong on screen; boot 15's
#    Bluetooth overruns didn't come back in 16 with the planes on. So the old client backend's build switch
#    (GBOS_HWC=client, boot 14's image) is gone (Dec 10).
printf 'vendor.hwc.backend_override=generic\nvendor.hwc.drm.scale_with_gpu=true\n' | sudo tee -a $SV/build.prop >/dev/null
#    Rescue Party stays off (persist.sys.disable_rescue=true): the emulator's system_ext build.prop sets it.
#    Without it, a crash loop (a HAL that keeps dying, say) would end in "reboot recovery" + wipe prompt, which on
#    a Chromebook is just a reboot, and the logs that would show the crash would be lost. The kukui LineageOS
#    port hit exactly this on krane. (We set it here too until Dec 7, but vendor's build.prop may not set
#    system properties: SELinux denied it, harmlessly.)

# 7. Real hardware (Duet), harmless under QEMU. Kernel command line says which: androidboot.gbos.target=qemu|duet.
#    - USB Ethernet: declare the feature so EthernetService runs DHCP on eth* (a USB-C hub's NIC carries adb
#      while the Duet's only port holds the USB stick). service.adb.tcp.port is set only with
#      androidboot.gbos.adbtcp=1, which only run_qemu.sh passes (gbos-system.rc, graft.sh). That alone does NOT keep network
#      adb off on the Duet: with no USB gadget, adbd falls back to tcp:5555 by itself (boot 8). Fix: boot 10.
#    - Wi-Fi: QCA6174 on SDIO. ath10k + cfg80211/mac80211 are modules of our kernel (kernel.sh), loaded once
#      /vendor/firmware (set as firmware path in init.ranchu.rc early-init) is mounted. Firmware and the Duet's
#      board data ("variant=LE_Krane", which the upstream krane DTS selects) come from linux-firmware (sources.sh).
#    - Bluetooth: QCA6174 on UART1. btqca loads qca/rampatch_00440302.bin and the NVM the device tree names:
#      mt8183-kukui-krane.dtsi overrides the base kukui name to qca/nvm_00440302_i2s_eu.bin, linux-firmware's own
#      name, so it goes in unrenamed (boots 8b and 9 had it renamed to the base name: "QCA Failed to request file",
#      no NVM, setup timed out and the controller never came up). gbos.rc loads hci_uart; the UART itself needs 8250.nr_uarts on the command line
#      (kernel/cmdline-duet.txt: GKI's 8250 has no ports, so neither UART probed until boot 9: -EINVAL).
#      Boot 10: setup completed, then the first long reply (Read Local Supported Commands) never arrived whole and
#      the controller never came up. gbos-bt.sh (below) watches that first power-on and retries at lower speeds.
#      The emulator's HAL (user bluetooth) unblocks through /dev/rfkill, root-only until this rule, and finds hci0
#      over the mgmt socket. The QCA6174A (ROME) answers the LE_ADV_FILTER (APCF) vendor query with a truncated
#      opcode and the stack aborts: the kukui LineageOS port's fix, the same property as trogdor's LineageOS.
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
sudo cp ~/gbos-duet/dl/fw/qca/nvm_00440302_i2s_eu.bin $SV/firmware/qca/
echo "/dev/rfkill               0660   bluetooth  bluetooth" | sudo tee -a $SV/etc/ueventd.rc >/dev/null
#    (bluetooth.core.le.vendor_capabilities.enabled=false, on the system side: graft.sh, gbos-system.rc)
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
# adb (COMPAT.md #1) is kept off the network by system_ext's gbos-system.rc (graft.sh): vendor_init may not set
# its properties (SELinux).

on early-init && property:ro.boot.gbos.target=duet
    write /proc/sys/kernel/printk 4

on early-boot && property:ro.boot.gbos.target=duet
    exec u:r:su:s0 -- /system/bin/modprobe -a -d /vendor/lib/modules/gbos cfg80211 mac80211 ath10k_sdio
    # Bluetooth: QCA6174 on UART1 (serdev; needs 8250.nr_uarts on the command line). hci_uart brings bluetooth,
    # btqca and rfkill; btqca loads the rampatch and NVM from /vendor/firmware/qca when hci0 registers.
    # First, the UART interrupt's CPU out of deep idle (gbos-bt.sh qos, below), so the boot's own setup has it too
    exec u:r:su:s0 -- /vendor/bin/gbos-bt.sh qos
    exec u:r:su:s0 -- /system/bin/modprobe -a -d /vendor/lib/modules/gbos hci_uart
    # Cameras (COMPAT #20; kernel patches 0009-0011, step 9f): load the drivers and, on a real Duet, wait for both
    # sensors to bind, before class hal starts the camera provider: libcamera looks for cameras once, when it starts.
    exec u:r:su:s0 -- /vendor/bin/gbos-camera.sh
    # Watch the controller's first power-on; retry it at lower speeds if it fails; give it the VPD's address if
    # btqca leaves it unconfigured (gbos-bt.sh, below)
    start gbos-bt
    # Brightness: drm_hwcomposer (user system, group graphics) writes the backlight itself. Root-owned, every write
    # failed (EACCES, boot 8) and took the frame with it: a black flash per slider step, brightness unchanged.
    # The backlight is built in, and the composer (class hal) starts at boot, after this.
    chown system graphics /sys/class/backlight/backlight_lcd0/brightness
    chown system graphics /sys/class/backlight/backlight_lcd0/bl_power
    chmod 0664 /sys/class/backlight/backlight_lcd0/brightness
    chmod 0664 /sys/class/backlight/backlight_lcd0/bl_power

# Speaker and microphone (COMPAT.md #3): gbos-audio.sh, below. The audio HAL opens its streams on demand, later.
# Background work on the four Cortex-A53s (0-3), as the kukui port does and as on other big.LITTLE Android devices
# (the emulator's vendor leaves every cpuset at 0-7, COMPAT #34). The Duet (boot 17, live): with four busy
# background loops, Settings started cold in 1.90 s on average with background on 0-7, 1.61 s on 0-3, 1.46 s
# without the load. A lower cpu.shares for background on top made no clear difference (1.60 against 1.69 s).
on boot && property:ro.boot.gbos.target=duet
    start gbos-audio
    write /dev/cpuset/background/cpus 0-3
    write /dev/cpuset/system-background/cpus 0-3
    write /dev/cpuset/restricted/cpus 0-3

service gbos-bt /vendor/bin/gbos-bt.sh
    user root
    group root bluetooth net_admin
    oneshot
    disabled
    seclabel u:r:su:s0

# Apps compiled ahead of time (COMPAT #34): the built-in apps are never compiled on this system (mica's precompiled
# code is ARMv8.2, so it was dropped; background dexopt needs idle + charging and each update discards its work).
# gbos-dexopt.sh (below) runs Android's background dexopt once, 20 minutes after boot, on the Duet only.
on property:sys.boot_completed=1 && property:ro.boot.gbos.target=duet
    start gbos-dexopt

# Sleep (COMPAT #7). graft.sh's gbos.rc holds the wake lock gbos-no-suspend from boot: on a USB stick, deep suspend
# cuts the stick's power and every partition with it. gbos-sleep.sh (below) releases it when the system runs from the
# eMMC (super on mmcblk) of a real Duet (device tree "google,krane"). The emulator's own lock (emulator_wake_lock,
# init.setup.ranchu.sh, the only reader of the flag) is released by androidboot.qemu.allowsuspend=1 on the Duet's
# command line, which QEMU boots too: there gbos-no-suspend alone keeps the guest awake, whatever its disk.
on property:sys.boot_completed=1 && property:ro.boot.gbos.target=duet
    start gbos-sleep

service gbos-sleep /vendor/bin/gbos-sleep.sh
    user root
    group root
    oneshot
    disabled
    seclabel u:r:su:s0

service gbos-dexopt /vendor/bin/gbos-dexopt.sh
    user root
    group root
    oneshot
    disabled
    seclabel u:r:su:s0

service gbos-audio /vendor/bin/gbos-audio.sh
    user root
    group root audio
    oneshot
    disabled
    seclabel u:r:su:s0
RC
sudo setfattr -n security.selinux -v u:object_r:vendor_configs_file:s0 $SV/etc/init/gbos.rc
# tools/gbos-audit.c: lifts the kernel's audit rate limit on permissive boots, so the logs list every denial the
# policy would enforce (Duet boot 10 lost 814 of them). Static, like gbos-btaddr below. Its triggers are in
# system_ext's gbos-system.rc (graft.sh): one is on a property vendor_init may not read.
gcc -static -Os -Wall -Wextra -Werror -o $B/gbos-audit $HOME/gbos-duet/tools/gbos-audit.c
sudo install -m 755 -o root -g root $B/gbos-audit $SV/bin/gbos-audit; rm -f $B/gbos-audit
# Speaker and microphone. The audio HAL is the emulator's (android.hardware.audio@7.1-impl.ranchu), which opens card 0,
# device 0 for playback and for recording; nothing in it is configurable. On the Duet (mt8183_mt6358_ts3a227_max98357,
# built in, card 0) device 0 is DL1 ("Playback_1"), so playback reaches the card, but the switches from DL1 to the
# speaker amp (MAX98357A on I2S3) start off, and device 0 has no capture side: boot 8's one recording failed,
# "cannot open device (0) for card (0)". The built-in mic is a DMIC through the MT6358's ADDA uplink into UL3,
# "Capture_3", device 5 (the FE order of sound/soc/mediatek/mt8183/mt8183-mt6358-ts3a227-max98357.c). So, once the
# card is up: the routes alsa-ucm-conf's mt8183_mt6358_ts3a227_max98357 uses (via the kukui port's notes; control
# names checked in our kernel's mt8183-afe-pcm.c, mt8183-dai-i2s.c, mt8183-dai-adda.c and mt6358.c), and
# /dev/snd/pcmC0D0c as a link to pcmC0D5c, so the HAL's recording opens the mic (tinyalsa doesn't check the device
# number the kernel reports). And the mic level: the DMIC path has no codec gain (only the analog mics have a PGA),
# so speech recorded far below full scale (boot 10, "too soft"); the kukui port's HAL multiplies by 16, ChromeOS's
# CRAS applies a gain too, the emulator HAL has none. Our kernel's MediaTek PCM driver multiplies captured 16-bit
# samples by snd_soc_mtk_common.capture_gain (kernel/patches/0005; 1 by default), set to 16 here.
# Results in logcat (tag gbos-audio) and vendor.gbos.audio (info.txt).
sudo tee $SV/bin/gbos-audio.sh >/dev/null <<'EOF'
#!/system/bin/sh
# gbos-duet: the Duet's speaker and built-in mic routes (scripts/vendor.sh step 7)
log() { /system/bin/log -t gbos-audio -p i "$*"; }
i=0; while [ ! -e /dev/snd/controlC0 ] && [ $i -lt 30 ]; do sleep 1; i=$((i+1)); done
card=$(sed -n 's/^ *0 \[\([^ ]*\) *\].*/\1/p' /proc/asound/cards 2>/dev/null)
case "$card" in
  mt8183*) ;;
  *) log "card 0 is [${card:-none}], not the Duet's MT8183: no routes"; setprop vendor.gbos.audio "no MT8183 card 0 [${card:-none}]"; exit 0;;
esac
ok=0; bad=""
set_ctl() { if /system/bin/tinymix -D 0 "$1" "$2" >/dev/null 2>&1; then ok=$((ok+1)); else bad="$bad [$1]"; fi; }
set_ctl "I2S3_CH1 DL1_CH1" 1
set_ctl "I2S3_CH2 DL1_CH2" 1
set_ctl "MTKAIF_DMIC" On
set_ctl "Mic Type Mux" DMIC
set_ctl "UL3_CH1 ADDA_UL_CH1" 1
set_ctl "UL3_CH2 ADDA_UL_CH2" 1
mic=none
if [ -e /dev/snd/pcmC0D5c ] && [ ! -e /dev/snd/pcmC0D0c ]; then ln -s pcmC0D5c /dev/snd/pcmC0D0c && mic=pcmC0D5c; fi
# The DMIC has no codec gain: the kernel's capture gain (kernel/patches/0005), x16 like the kukui port's HAL
g=/sys/module/snd_soc_mtk_common/parameters/capture_gain; gain=none
[ -e $g ] && echo 16 > $g && gain=x$(cat $g)
log "card [$card] after ${i}s: $ok of 6 routes set${bad:+, failed:$bad}; recording device 0 -> $mic; mic gain $gain"
setprop vendor.gbos.audio "card $card, routes $ok/6${bad:+ failed$bad}, mic $mic, gain $gain"
EOF
sudo chmod 755 $SV/bin/gbos-audio.sh; sudo setfattr -n security.selinux -v u:object_r:vendor_file:s0 $SV/bin/gbos-audio.sh
# Audio inputs that don't exist (COMPAT #30), and the mic's real format. The emulator's primary audio policy declares an FM tuner and telephony
# RX/TX as attached devices; apps offered them as an "external microphone", and the emulator HAL answers any input
# but the built-in mic with a generated tone ("unsupported device ..., creating a tone source"): the loud noise of
# boot 10. Neither exists on the Duet (or under QEMU): their devices, mix ports and routes go. Fails the build if the
# emulator's file changes.
sudo python3 -I - $SV/etc/primary_audio_policy_configuration.xml <<'PY'
import re, sys
p = sys.argv[1]; s = open(p).read()
gone = ['        <item>Telephony Tx</item>\n', '        <item>Telephony Rx</item>\n', '        <item>FM Tuner</item>\n',
        '        <devicePort tagName="Telephony Tx" type="AUDIO_DEVICE_OUT_TELEPHONY_TX" role="sink">\n        </devicePort>\n',
        '        <devicePort tagName="Telephony Rx" type="AUDIO_DEVICE_IN_TELEPHONY_RX" role="source">\n        </devicePort>\n',
        '        <devicePort tagName="FM Tuner" type="AUDIO_DEVICE_IN_FM_TUNER" role="source">\n        </devicePort>\n',
        '        <route type="mix" sink="telephony_rx"\n               sources="Telephony Rx"/>\n',
        '        <route type="mix" sink="Telephony Tx"\n               sources="telephony_tx"/>\n',
        '        <route type="mix" sink="fm_tuner"\n               sources="FM Tuner"/>\n']
for g in gone:
    assert s.count(g) == 1, g; s = s.replace(g, '')
for port in ('telephony_tx', 'telephony_rx', 'fm_tuner'):
    s, n = re.subn(r'\n *<mixPort name="%s" role="(source|sink)">.*?</mixPort>\n' % port, '\n', s, flags=re.S)
    assert n == 1, port
for word in ('Telephony', 'telephony', 'FM Tuner', 'fm_tuner'):
    assert word not in s, word
# The mic's PCM (pcmC0D5c, Capture_3) opens in stereo only. The emulator's HAL opens the device with the stream's
# own channel count and has no conversion, so a mono stream (Google Recorder: 1 channel, 48 kHz) failed
# ("pcm_open failed for nChannels=1 ... cannot set hw params: Invalid argument") and recorded silence (boots 10, 11).
# Chrome records in stereo and worked. Declaring only what the device takes makes AudioFlinger open it that way
# and convert for each app.
old = 'samplingRates="8000 11025 16000 32000 44100 48000"\n                     channelMasks="AUDIO_CHANNEL_IN_MONO AUDIO_CHANNEL_IN_STEREO"/>'
assert s.count(old) == 1, 'primary input profile'
s = s.replace(old, 'samplingRates="48000"\n                     channelMasks="AUDIO_CHANNEL_IN_STEREO"/>')
open(p, 'w').write(s)
PY
# Bluetooth (COMPAT #5): gbos-bt.sh, started once hci_uart is loaded, while the kernel's first power-on of the
# QCA6174 is under way. Boot 10: setup completed, then bytes went missing from the first reply longer than the
# UART's FIFO (32 bytes as the 8250 core sees it; Read Local Supported Commands), the command timed out, and the controller never came up.
# A try is one power-on (firmware download, then the kernel's first HCI commands). It worked once the controller is
# listed over mgmt; it failed once the driver injects its hardware error (after the controller dump times out, ~35 s
# after the timeout; by then the closed device ignores it) or after 90 s. Then: unbind (hci_qca powers the chip off:
# kernel/patches/0004), the next speed in hci_uart's qca_oper_speed (same patch), bind. Tries: 3 Mbaud twice (if
# the second works, the failure is intermittent), 3 Mbaud with the CPUs' deep idle states off (if that works, it's
# interrupt latency), then 2 M, 1 M (exact on the 26 MHz clock; 3 M is 0.38% slow) and 115200 baud. The first that
# works stays for the session. Each try records the Bluetooth UART's counters from /proc/tty/driver/serial (oe:
# FIFO overruns, fe: framing errors, brk: breaks; only non-zero ones are shown): lost bytes vs a wrong speed.
# tools/gbos-btaddr.c (built static here: the host is arm64; ARMv8.0-clean, checked with unguarded.sh and
# isa_realhits.sh) does the mgmt part: waits for a listed controller, and if btqca left it unconfigured for want of
# an address (its address equals the NVM default and the device tree has no local-bd-address, as upstream krane),
# sets the VPD's (bluetooth_mac0) as `btmgmt public-addr` would; a configured controller is left alone. Nothing
# here records an address. Results: logcat and the kernel log (tag gbos-bt), /dev/gbos-bt.txt (appended to
# info.txt), vendor.gbos.bt, and a notification when it's done, so the user knows when to try Bluetooth.
gcc -static -Os -Wall -Werror -o $B/gbos-btaddr $HOME/gbos-duet/tools/gbos-btaddr.c
sudo install -m 755 -o root -g root $B/gbos-btaddr $SV/bin/gbos-btaddr; rm -f $B/gbos-btaddr
sudo tee $SV/bin/gbos-bt.sh >/dev/null <<'EOF'
#!/system/bin/sh
# gbos-duet: bring up the Duet's Bluetooth, retrying at lower speeds (scripts/vendor.sh step 7; COMPAT #5)
P=/sys/module/hci_uart/parameters/qca_oper_speed
DRV=/sys/bus/serial/drivers/hci_uart_qca
OUT=/dev/gbos-bt.txt
log() { /system/bin/log -t gbos-bt -p i "$*"; echo "gbos-bt: $*" > /dev/kmsg; echo "$*" >> $OUT; }
uart() { grep -i 'mmio:0x11003000' /proc/tty/driver/serial 2>/dev/null | grep -oE '(tx|rx|fe|pe|brk|oe|bo):[0-9]+' | tr '\n' ' '; }
idle() { for f in /sys/devices/system/cpu/cpu*/cpuidle/state[1-9]/disable; do [ -e $f ] && echo $1 > $f; done; }
hal() { pgrep -f bluetooth-service >/dev/null && echo running || echo "not running"; }   # (its comm is cut to 15 chars)
# The notification: posted by the shell user (Android drops a root caller's `cmd notification post` without a word;
# QEMU, boot 11) for the user at the screen (-u). Googlebook keeps user 0 in the background and runs the desktop as
# user 10, so boot 11's notification, posted for user 0, was never seen. Waits up to 10 minutes for that user (boot 11
# switched to it 2 s before gbos-bt finished; a first boot, with setup, takes longer). gbos-bt is a service of its
# own, so the wait holds up nothing else; its result is in the properties above already.
finish() { setprop vendor.gbos.bt "$1"; setprop vendor.gbos.bt.done 1
  u=0; i=0; while [ $i -lt 300 ]; do u=$(am get-current-user 2>/dev/null); [ -n "$u" ] && [ "$u" != 0 ] && break; i=$((i + 1)); sleep 2; done
  su 2000 cmd notification post -u ${u:-0} -S bigtext -t "Bluetooth (gbos-duet)" gbos-bt "$2" >/dev/null 2>&1 || log "(notification failed)"; }

# `gbos-bt.sh qos`, run by gbos.rc before hci_uart loads: CPU 0, which takes the Bluetooth UART's interrupt, may not use
# an idle state that takes over 100 us to wake from (its cpu-sleep takes 200, cluster-sleep 400; WFI stays). Boot 12:
# the first long reply after a setup lost bytes in 7 of 22 setups (a frame error 0.12 s after "setup completed", then
# the Read Local Supported Commands timeout), and in boots 10-12 the boot's own setup did too. The RX FIFO (32 bytes,
# interrupt at 16: ~53 us at 3 Mbaud) overflows if the CPU is still waking when a burst starts. This tests that idea:
# info.txt shows whether CPU 0 really stopped entering those states (CPU 1, unlimited, for comparison). The GIC sends
# the interrupt to CPU 0 by default; the main run pins it there too, once /proc/irq has it (the UART's first open, at
# hci_uart's probe). The other CPUs keep their deep idle states. Results: vendor.gbos.bt.qos and info.txt.
pin() { irq=$(grep -i 'mmio:0x11003000' /proc/tty/driver/serial 2>/dev/null | grep -o 'irq:[0-9]*' | cut -d: -f2)
  a="not yet requested"; [ -n "$irq" ] && [ -e /proc/irq/$irq ] && { echo 0 > /proc/irq/$irq/smp_affinity_list 2>/dev/null; a=$(cat /proc/irq/$irq/smp_affinity_list); }
  echo "irq ${irq:-none} on CPUs [$a]"; }
if [ "$1" = qos ]; then
  q=failed; echo 100 > /sys/devices/system/cpu/cpu0/power/pm_qos_resume_latency_us 2>/dev/null && q=$(cat /sys/devices/system/cpu/cpu0/power/pm_qos_resume_latency_us)
  setprop vendor.gbos.bt.qos "CPU 0 wake-up limit [$q] us"
  exit 0
fi
: > $OUT; chmod 644 $OUT
dev=$(ls -d /sys/bus/serial/devices/serial*-* 2>/dev/null | head -1); dev=${dev##*/}
setprop vendor.gbos.bt.qos "$(getprop vendor.gbos.bt.qos); $(pin)"
if [ ! -d $DRV ] || [ -z "$dev" ] || [ ! -e $P ]; then
  log "no QCA Bluetooth UART here (driver: $([ -d $DRV ] && echo yes || echo no), device: ${dev:-none}, speed parameter: $([ -e $P ] && echo yes || echo no))"
  setprop vendor.gbos.bt "no QCA Bluetooth UART"; setprop vendor.gbos.bt.done 1; exit 0
fi
# Our kernel panics on an oops (PANIC_ON_OOPS, and reboots at once): if a re-probe ever oopsed, the Duet would restart
# into ChromeOS at every boot. So a marker on /data exists only while an unbind and bind are under way; a boot that
# finds it makes no re-probes (and leaves the marker: the next version of this script uses a new name).
G=/data/vendor/gbos-bt-v1.reprobe; noreprobe=0
if [ -e $G ]; then noreprobe=1; log "a previous boot ended during a re-probe ($(cat $G 2>/dev/null)): no re-probes on this stick"; fi
try=0
for s in 3000000 3000000 3000000:idle-off 2000000 1000000 115200; do
  try=$((try + 1)); speed=${s%:*}; what="$speed baud"
  case $s in *:idle-off) what="$what, deep CPU idle states off";; esac
  u0=$(uart)
  if [ $try = 1 ]; then
    echo "gbos-bt: try 1 starts ($what: the boot's own power-on)" > /dev/kmsg
  else
    [ $noreprobe = 1 ] && { try=$((try - 1)); break; }
    echo "try $try ($what), at $(cut -d' ' -f1 /proc/uptime) s" > $G; sync
    echo $dev > $DRV/unbind 2>/dev/null; sleep 2
    case $s in *:idle-off) idle 1;; *) idle 0;; esac
    echo $speed > $P
    echo "gbos-bt: try $try starts ($what)" > /dev/kmsg
    if ! echo $dev > $DRV/bind 2>/dev/null; then rm -f $G; sync; log "try $try ($what): bind failed"; continue; fi
    sleep 10; rm -f $G; sync
  fi
  t=0; res=""
  while [ $t -lt 90 ]; do
    r=$(/vendor/bin/gbos-btaddr 1)
    case "$r" in "no controller"*) ;; *) res=works; break;; esac
    dmesg | sed -n "/gbos-bt: try $try starts/,\$p" | grep -q 'Injecting HCI hardware error event' && { res=failed; break; }
    t=$((t + 2))
  done
  u1=$(uart)
  if [ "$res" = works ]; then
    start vendor.bluetooth-default   # disabled until now: see the HAL's rc, below
    log "try $try ($what): works after ${t} s: $r. UART before [$u0] after [$u1]; Bluetooth HAL started"
    setprop vendor.gbos.bt.qos "$(getprop vendor.gbos.bt.qos); at the end, $(pin)"
    finish "works: try $try, $what" "Bluetooth's chip is up (try $try, $what). Turn Bluetooth on to test it."
    exit 0
  fi
  log "try $try ($what): ${res:-nothing} after ${t} s. UART before [$u0] after [$u1]; Bluetooth HAL $(hal)"
done
idle 0
[ $noreprobe = 1 ] && { log "re-probes off (see above): only the boot's own power-on was tried"
  finish "failed; re-probes off" "Bluetooth didn't come up, and its retries are off on this stick (a previous boot stopped during one). Please send the logs."; exit 0; }
log "all $try tries failed; UART interrupts: $(grep -E 'ttyS1|11003000' /proc/interrupts | tr -s ' ')"
finish "all $try tries failed" "Bluetooth didn't come up after $try tries at four speeds. Please send the logs."
EOF
sudo chmod 755 $SV/bin/gbos-bt.sh
# The Bluetooth HAL (the emulator's android.hardware.bluetooth-service.default) starts only when gbos-bt.sh has a
# working controller. With no controller, its initialize() asks the kernel for the controller list again the moment
# each answer says "none": a busy loop that took a core on the Duet (boot 10) and, on its only binder thread, blocked
# every other call to it (QEMU: `service list`, dumpsys; notes/FINDINGS.md). Without the HAL, the Bluetooth stack
# waits for it, and costs nothing (QEMU, Dec 7). Its rc keeps no `interface` line, so servicemanager can't start it
# on demand either.
f=$SV/etc/init/bluetooth-service-default.rc
sudo sed -i '/^    class hal$/a\    disabled' $f
[ "$(sudo grep -c '^    disabled$' $f)" = 1 ] && ! sudo grep -q '^    interface ' $f || { echo "$f: unexpected contents" >&2; exit 1; }
for f in gbos-btaddr gbos-bt.sh; do sudo setfattr -n security.selinux -v u:object_r:vendor_file:s0 $SV/bin/$f; done
# gbos-dexopt.sh (COMPAT #34): `cmd package bg-dexopt-job` runs ART's background job now (speed-profile: what each
# app's profile marks hot; apps without one stay verified). Only on real hardware: under QEMU's TCG it would run for
# hours (QEMU boots with the Duet's command line too, so the target property can't tell them apart). It waits 20
# minutes: after the Bluetooth test (boot 13's idle-state test needs idle CPUs, and a compile keeps them busy). The user prefers speed to a cool Duet (Dec 8). Results: vendor.gbos.dexopt,
# logcat (tag gbos-dexopt; ArtService logs each package), and info.txt's late block.
sudo tee $SV/bin/gbos-dexopt.sh >/dev/null <<'EOF'
#!/system/bin/sh
# gbos-duet: compile the built-in apps once after boot (scripts/vendor.sh; COMPAT #34)
# A property value holds at most 91 bytes: a longer one makes setprop fail and leaves the old value (boot 14's info.txt
# said "running" an hour after a 105 s job), so the property gets a shortened copy; logcat gets the whole line.
log() { /system/bin/log -t gbos-dexopt -p i "$*"; setprop vendor.gbos.dexopt "$(printf '%s' "$*" | cut -c1-91)"; }
if ! tr '\0' ' ' < /proc/device-tree/compatible 2>/dev/null | grep -q 'google,krane'; then log "skipped: not a Duet"; exit 0; fi
sleep 1200
t0=$(cut -d. -f1 /proc/uptime); log "running since ${t0} s"
out=$(cmd package bg-dexopt-job 2>&1 | tr '\n' ' ' | cut -c1-300)
/system/bin/log -t gbos-dexopt -p i "output: ${out:-none}"
r=$(printf '%s' "$out" | grep -o -E 'Job (finished|cancelled|canceled|failed|aborted)[^.]*' | tail -1)
log "done in $(( $(cut -d. -f1 /proc/uptime) - t0 )) s: ${r:-$(printf '%s' "${out:-no output}" | cut -c1-60)}"
EOF
sudo chmod 755 $SV/bin/gbos-dexopt.sh
sudo setfattr -n security.selinux -v u:object_r:vendor_file:s0 $SV/bin/gbos-dexopt.sh
# gbos-sleep.sh (COMPAT #7): see gbos.rc above. Plugged in, it holds its own wake lock, so the Duet stays awake with
# the screen off: remote access (docs/remote-access.md) and the build host's tests keep working, and on battery it
# sleeps. persist.gbos.sleep.on_ac=1 lets it sleep plugged in too. A charger is a power supply of type USB or Mains
# that is online; the stylus's HID battery also reports online=1, so the type matters.
sudo tee $SV/bin/gbos-sleep.sh >/dev/null <<'EOF'
#!/system/bin/sh
# gbos-duet: sleep (system suspend) when the system runs from the eMMC (scripts/vendor.sh; COMPAT #7)
log() { /system/bin/log -t gbos-sleep -p i "$*"; }
if ! tr '\0' ' ' < /proc/device-tree/compatible 2>/dev/null | grep -q 'google,krane'; then
  log "not a Duet: sleep stays off"; exit 0
fi
super=$(readlink /dev/block/by-name/super)
case "$super" in
  /dev/block/mmcblk*) ;;
  *) log "super on ${super:-nothing}: sleep stays off (USB stick or QEMU)"; exit 0 ;;
esac
echo gbos-no-suspend > /sys/power/wake_unlock
log "sleep allowed: super on $super"
held=0
while :; do
  ac=0
  for p in /sys/class/power_supply/*; do
    case "$(cat $p/type 2>/dev/null)" in USB|Mains) [ "$(cat $p/online 2>/dev/null)" = 1 ] && ac=1 ;; esac
  done
  want=$ac; [ "$(getprop persist.gbos.sleep.on_ac)" = 1 ] && want=0
  if [ $want = 1 ] && [ $held = 0 ]; then echo gbos-on-ac > /sys/power/wake_lock; held=1; log "plugged in: staying awake"
  elif [ $want = 0 ] && [ $held = 1 ]; then echo gbos-on-ac > /sys/power/wake_unlock; held=0; log "on battery: sleep allowed"
  fi
  sleep 20
done
EOF
sudo chmod 755 $SV/bin/gbos-sleep.sh
sudo setfattr -n security.selinux -v u:object_r:vendor_file:s0 $SV/bin/gbos-sleep.sh
sudo setfattr -n security.selinux -v u:object_r:vendor_configs_file:s0 $SV/etc/permissions/android.hardware.ethernet.xml

# 7b. Sensors (COMPAT #8: auto-rotate, auto-brightness). The emulator's AIDL multihal stays; it loads the sub-HALs
#    listed in /vendor/etc/sensors/hals.conf. Ranchu's sub-HAL needs the emulator host (it crash-looped the service,
#    so step 3 used to remove the whole multihal). In its place: the kukui LineageOS port's IIO sub-HAL
#    (android.hardware.sensors@2.1-kukui-subhal.so, from their vendor image as Mesa in step 9, Apache-2.0; built for
#    krane, running there), taken at build time, never committed. Checked on the host: no unguarded ARMv8.1+
#    instructions (unguarded.sh, isa_realhits.sh: 0), every symbol resolves against our vendor, system and bionic
#    (symcheck.py). It finds the EC's IIO devices by name (cros-ec-accel, cros-ec-gyro, cros-ec-light) under
#    /sys/bus/iio/devices, reads /dev/iio:deviceN, and takes each sensor's axis mapping from
#    /vendor/etc/sensors/sensor_hal_configuration.xml. Ours is the identity, as theirs: their display is the
#    portrait panel turned 270 degrees by SurfaceFlinger, ours the same through drm_hwcomposer and the panel's
#    rotation = <270> (the touch IDC from them fits for the same reason). The multihal runs as system: ueventd gives
#    the IIO nodes and the buffer and scan controls to system (their krane rules).
KS=/mnt/kukui/vendor/lib64/android.hardware.sensors@2.1-kukui-subhal.so
[ -s $KS ] || { echo "missing $KS (kukui vendor image not mounted? sources.sh)" >&2; exit 1; }
sudo install -m 644 -o root -g root $KS $SV/lib64/
sudo setfattr -n security.selinux -v u:object_r:vendor_file:s0 $SV/lib64/$(basename $KS)
echo "$(basename $KS)" | sudo tee $SV/etc/sensors/hals.conf >/dev/null
sudo tee $SV/etc/sensors/sensor_hal_configuration.xml >/dev/null <<'EOF'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<!-- gbos-duet (scripts/vendor.sh step 7b): the Duet's EC sensors for the kukui IIO sub-HAL. The axes are already in
     the landscape frame Android shows (the panel's rotation = <270>), so the mapping is the identity. -->
<sensorHalConfiguration version="1.0">
    <modules>
        <module halName="android.hardware.sensors@2.1-kukui-subhal" halVersion="2.1">
            <sensors>
                <sensor name="cros-ec-accel" type="1">
                    <configuration>
                        <orientation rotate="true">
                            <x map="0" negate="false"/>
                            <y map="1" negate="false"/>
                            <z map="2" negate="false"/>
                        </orientation>
                        <location><x>0</x><y>0</y><z>0</z></location>
                    </configuration>
                </sensor>
                <sensor name="cros-ec-gyro" type="4">
                    <configuration>
                        <orientation rotate="true">
                            <x map="0" negate="false"/>
                            <y map="1" negate="false"/>
                            <z map="2" negate="false"/>
                        </orientation>
                        <location><x>0</x><y>0</y><z>0</z></location>
                    </configuration>
                </sensor>
            </sensors>
        </module>
    </modules>
</sensorHalConfiguration>
EOF
sudo setfattr -n security.selinux -v u:object_r:vendor_configs_file:s0 $SV/etc/sensors/sensor_hal_configuration.xml
{ echo "/dev/iio:device*                                            0660   system     system"
  for a in buffer/enable buffer/length buffer/hwfifo_timeout sampling_frequency \
           scan_elements/in_accel_{x,y,z}_en scan_elements/in_anglvel_{x,y,z}_en scan_elements/in_timestamp_en; do
    printf '%-60s %s\n' "/sys/bus/iio/devices/iio:device* $a" "0660   system     system"; done; } | sudo tee -a $SV/etc/ueventd.rc >/dev/null
[ "$(sudo cat $SV/etc/sensors/hals.conf)" = "$(basename $KS)" ] && [ "$(sudo grep -c 'iio:device' $SV/etc/ueventd.rc)" = 12 ]

# 8. Logs on the stick. Everything Android writes to /data is metadata-encrypted, and dmesg/logcat live in RAM, so
#    a boot that hangs or is powered off leaves nothing readable. build_usb.sh adds an ext4 partition (GPT name
#    gbos_logs, label GBOS-LOGS); gbos-logsave writes each boot's kernel log and logcat there. ChromeOS's Files app
#    shows it when the stick is in (and duet-logs.sh copies it). Runs wherever the partition exists (the Duet, and
#    the USB image under QEMU); without it (QEMU's own disk) it exits at once.
#    Mounted under /mnt/vendor, not straight under /mnt: vold, when it starts, unmounts every mount under /mnt/
#    except /mnt/vendor, /mnt/product, /mnt/installer and /mnt/androidwritable (VolumeManager::start, "Tearing
#    down stale mount"). The logger starts first and races it: on the Duet's boot 9 vold won, the mount went
#    within milliseconds and the whole boot's logs went to a folder in RAM (the partition stayed as built; boots 7
#    and 8 won the race). Checked in QEMU with a second vold run by hand: a mount at /mnt/x went, /mnt/vendor/x
#    stayed. If the mount ever goes anyway, the logger says so once in the kernel log (pstore keeps it).
#    It was FAT32 until boot 7: on the Duet's boots 5 and 6 nothing Android wrote to it through the mounted FAT
#    reached the stick (boot 6: byte for byte as built, apart from fsck_msdos's own write), while Android's ext4
#    /metadata on the same stick kept everything (notes/FINDINGS.md). Boot 7 made it ext4, and the whole session
#    survived; its backup copy on /metadata and its read-back probes then went (the user: once the new feature
#    works, remove the old one).
sudo tee $SV/bin/gbos-logsave.sh >/dev/null <<'EOF'
#!/system/bin/sh
# gbos-duet (scripts/vendor.sh step 8): keep each boot's logs on the stick's GBOS-LOGS partition (ext4).
# init starts this at on init, post-fs-data and boot completed. A start while it runs does nothing, so the later
# ones only act if an earlier one died. Each step goes to the kernel log at level 3 (the panel, and pstore's
# console record after a warm reboot), and /dev/.gbos-logsave keeps the last step for a later start to report.
P=/dev/block/by-name/gbos_logs; M=/mnt/vendor/gbos_logs; KEEP=8; ST=/dev/.gbos-logsave
umask 022   # files 644, folders 755: ChromeOS's Files app reads them as chronos
K() { echo "<$1>gbos-logsave: $2" > /dev/kmsg; }
step() { echo "$*" > $ST; K 3 "$*"; }
up() { cut -d' ' -f1 /proc/uptime; }
# Times each idle state was entered, for CPU 0 and CPU 1: "cpu0 WFI 1234, cpu-sleep 0, ...; cpu1 ..." (COMPAT #5)
idlecount() { for c in 0 1; do printf 'cpu%s ' $c; for d in /sys/devices/system/cpu/cpu$c/cpuidle/state*; do [ -e $d ] || continue
  printf '%s %s, ' "$(cat $d/name)" "$(cat $d/usage)"; done; printf '; '; done; }
# The compositor (COMPAT #13, overlay planes; vendor.sh step 6): the backend, how SurfaceFlinger's layers were
# composed in the current frame (DEVICE = on a display plane, CLIENT = drawn by the GPU), and drm_hwcomposer's
# counters since boot: "Pixel operations [TOTAL / GPU]" is the GPU's share of the pixel work (the kukui port: 91%
# while scrolling the home screen before its fix), plus failed commits. Kernel refusals: "could not create drm fb".
compositor() { dumpsys SurfaceFlinger > $ST.sf 2>&1
  echo "Compositor: backend [$(getprop vendor.hwc.backend_override)], scale_with_gpu [$(getprop vendor.hwc.drm.scale_with_gpu)]; layers now: $(grep -o -E '\| +(DEVICE|CLIENT|CURSOR|SOLID_COLOR|SIDEBAND|DISPLAY_DECORATION|REFRESH_RATE_INDICATOR) +\|' $ST.sf | tr -d '| ' | sort | uniq -c | tr -s ' ' | tr '\n' ','); framebuffers refused so far: $(logcat -d | grep -c 'could not create drm fb')"
  echo "drm_hwcomposer since boot: $(sed -n '/^-- drm_hwcomposer --/,/^OverlayProperties/p' $ST.sf | sed -n '/since system boot/,/^$/p' | grep -v -E 'since system boot|^$' | tr -s ' ' | tr '\n' ';')"
  rm -f $ST.sf; }
run=$(( $(cat $ST.runs 2>/dev/null || echo 0) + 1 )); echo $run > $ST.runs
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
{   # rewritten every boot, so it matches this build
  echo "Googlebook OS (gbos-duet) logs, one folder per boot: boot-<number>_<start time, UTC>. The newest 8 are kept."
  echo "  info.txt                  kernel version and command line, board; once booted, the GPU Android draws with"
  echo "  kernel.txt                the kernel log (dmesg) from power-on to the end of the boot"
  echo "  logcat.txt                Android's log (main, system, crash, events); older parts in logcat.txt.1 to .8"
  echo "  props-boot-completed.txt  Android's properties once it reports boot completed (missing: it never did)"
  echo "  thermal.txt               once a minute: the thermal zones' temperatures, the CPU clusters' speeds, the battery's"
  echo "  pstore-previous-boot/     what the boot BEFORE this one left in RAM (pstore), if it ended in a warm reboot"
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
dmesg -w > $D/kernel.txt 2>&1 &
( while :; do logcat -b main,system,crash,events -v threadtime -f $D/logcat.txt -r 8192 -n 8 2>/dev/null; sleep 2; done ) &
( i=0; while ! grep -q ' /sys/fs/pstore ' /proc/mounts && [ $i -lt 60 ]; do sleep 1; i=$((i + 1)); done
  if ls /sys/fs/pstore/* >/dev/null 2>&1; then mkdir $D/pstore-previous-boot; cp /sys/fs/pstore/* $D/pstore-previous-boot/; fi ) &
( while [ "$(getprop sys.boot_completed)" != 1 ]; do sleep 5; done; getprop > $D/props-boot-completed.txt
  { echo; echo "Booted after $(up) s. SurfaceFlinger draws with (ro.hardware.egl=$(getprop ro.hardware.egl)):"
    dumpsys SurfaceFlinger 2>/dev/null | grep -E '^GLES: |EGL implementation'
    echo "Vulkan driver: [$(getprop ro.hardware.vulkan)] (empty on the Duet: none)"
    # Remote access (docs/remote-access.md): its switch, adbd, the tunnel and the settings they run with.
    echo "Remote access: remote=$(getprop ro.boot.gbos.remote) adbd=$(getprop init.svc.adbd) tunnel=$(getprop init.svc.gbos-tunnel) listen=$(getprop service.adb.listen_addrs) usb_config=$(getprop persist.sys.usb.config) secure=$(getprop ro.adb.secure) choice=$(getprop persist.gbos.remote.adb)"
    # Charge limit (step 9e): the service, the EC's sustainer as it is now, and the setting (user 10 is the Duet's).
    echo "Charge limit: service=$(getprop init.svc.vendor.gbos-charge) ec=[$(/vendor/bin/hw/gbos-charge get 2>&1)] setting=$(settings get --user $(am get-current-user) secure charge_optimization_mode 2>/dev/null)"
    # Chrome's flags file, written by init at post-fs-data (graft.sh, COMPAT #28): mode, owner, label and contents,
    # so "never written" and "written but not obeyed" can be told apart.
    echo "Chrome command line: $(ls -lZ /data/local/chrome-command-line 2>&1 | awk '{print $1, $3, $5}') [$(cat /data/local/chrome-command-line 2>&1)]"
    echo "8250 ports: $(cat /sys/module/8250/parameters/nr_uarts 2>/dev/null); tty nodes: $(ls /dev/ttyS* 2>/dev/null | tr '\n' ' ')"
    echo "Bluetooth controllers: [$(ls /sys/class/bluetooth 2>/dev/null | tr '\n' ' ')]; local-bd-address in the device tree: $(find /sys/firmware/devicetree/base -name local-bd-address 2>/dev/null | head -1 | grep -q . && echo present || echo absent)"
    echo "Backlight: $(ls -l /sys/class/backlight/*/brightness /sys/class/backlight/*/bl_power 2>/dev/null | awk '{printf "%s %s:%s %s; ", $1, $3, $4, $NF}')"
    echo "Bluetooth (gbos-bt): [$(getprop vendor.gbos.bt)] (its tries: "Bluetooth tries" in this file); UART interrupt: [$(getprop vendor.gbos.bt.qos)]"
    echo "CPU idle states entered so far (CPU 0 has the 100 us wake-up limit, CPU 1 doesn't): $(idlecount)"
    echo "Audio: [$(getprop vendor.gbos.audio)]; PCM devices: $(cut -d: -f1,2 /proc/asound/pcm 2>/dev/null | tr -s ' ' | tr '\n' ';')"
    sens=$(dumpsys sensorservice 2>/dev/null | grep -E '\| *type: android\.sensor\.' | sed -E 's/^[^)]*\) *//; s/ *\|.*type: android\.sensor\.([a-z_.]*).*/ (\1)/' | sort -u | tr '\n' ';')
    echo "Sensors: IIO [$(cat /sys/bus/iio/devices/iio:device*/name 2>/dev/null | tr '\n' ' ')], multihal [$(getprop init.svc.vendor.sensors-hal-multihal)], registered [${sens:-none}]"
    echo "adb: adbd [$(getprop init.svc.adbd)], USB config [$(getprop persist.sys.usb.config)], listen [$(getprop service.adb.listen_addrs)]"
    # CPU power and heat (COMPAT #13): the kernel's thermal zones (type, temperature, trip points as type:°C, governor),
    # its cooling devices (state/max), the CPU clusters (governor, range, number of speeds), and what the thermal HAL
    # tells Android (from boot 16 on, tools/gbos-thermal.c: the zones themselves; before, the emulator's example HAL's
    # fixed numbers). (`[ -e ]`: with none, as under QEMU,
    # the pattern stays unexpanded; boot 12 printed one empty entry there)
    echo "Thermal zones: $(for d in /sys/class/thermal/thermal_zone*; do [ -e $d ] || continue; printf '%s %s°C [' "$(cat $d/type)" $(( ($(cat $d/temp) + 500) / 1000 ))
      for t in $d/trip_point_*_temp; do [ -e "$t" ] && printf '%s:%s ' "$(cat ${t%_temp}_type)" $(( $(cat $t) / 1000 )); done
      printf '] %s; ' "$(cat $d/policy)"; done 2>/dev/null)"
    echo "Cooling devices: $(for d in /sys/class/thermal/cooling_device*; do [ -e $d ] || continue; printf '%s %s/%s; ' "$(cat $d/type)" "$(cat $d/cur_state)" "$(cat $d/max_state)"; done 2>/dev/null)"
    echo "CPU clusters: $(for d in /sys/devices/system/cpu/cpufreq/policy*; do [ -e $d ] || continue; printf '%s (CPUs %s) %s %s-%s MHz, %s speeds; ' ${d##*/} "$(cat $d/related_cpus)" \
      "$(cat $d/scaling_governor)" $(( $(cat $d/scaling_min_freq) / 1000 )) $(( $(cat $d/scaling_max_freq) / 1000 )) $(wc -w < $d/scaling_available_frequencies); done 2>/dev/null)"
    echo "Thermal HAL [$(getprop init.svc.vendor.thermal-hal)]: $(dumpsys thermalservice 2>/dev/null | grep -E -A4 '^(Thermal Status|Current temperatures from HAL)' | tr -s ' \t\n' ' ' | cut -c1-600)"
    # Battery (Diagnostics, COMPAT #29): the power supplies in directory order (the order the serviceability service
    # walks them), and per battery the files it and the health HAL read ("!": missing or unreadable; the EC tunnel
    # refuses some registers). Never the serial number; a Bluetooth address in a name (a keyboard's battery) is masked.
    echo "Power supplies (directory order): $(ls -U /sys/class/power_supply 2>/dev/null | tr '\n' ' ' | sed -E 's/[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}/<bt-addr>/g')"
    echo "Batteries: $(for d in /sys/class/power_supply/*; do [ "$(cat $d/type 2>/dev/null)" = Battery ] || continue
      printf '%s [scope %s]: ' "${d##*/}" "$(cat $d/scope 2>/dev/null || echo -)"
      for f in state_of_health capacity cycle_count charge_now charge_full charge_full_design current_now current_avg status manufacturer model_name; do
        printf '%s=%s ' $f "$(cat $d/$f 2>/dev/null || echo '!')"; done; printf '; '; done | sed -E 's/[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}/<bt-addr>/g')"
    # SELinux (COMPAT #12): the labels sepolicy/ gives, as the device sees them; the wakeup sources' devices, which
    # still need sysfs_wakeup labels (system_suspend reads them); the audit counters (lost: denials not logged)
    echo "SELinux: $(getenforce); labels: $(ls -LdZ /dev/dri/card* /dev/rfkill /dev/block/by-name/super /dev/block/by-name/metadata \
      /dev/block/by-name/userdata /sys/class/backlight/*/brightness /sys/devices/platform/soc/13040000.gpu/uevent \
      /sys/devices/platform/soc/14000000.syscon/mediatek-drm.*/uevent \
      /sys/bus/iio/devices/iio:device*/name /sys/class/wakeup/*/name /sys/class/extcon/*/state \
      /sys/class/power_supply/*/status /proc/sys/kernel/printk /vendor/firmware/qca/* 2>&1 \
      | awk '/^ls: /{sub(/:$/, "", $2); print "missing", $2; next} {print $1, $NF}' | tr '\n' ';')"
    echo "Wakeup sources' devices: $(for w in /sys/class/wakeup/*; do readlink -f $w; done 2>/dev/null | sed 's#^/sys##; s#/wakeup/wakeup[0-9]*$##' | sort -u | tr '\n' ' ')"
    echo "Audit: $(dmesg | grep 'gbos-audit:' | sed 's/^\[[ 0-9.]*\] //' | tr '\n' ';') last kernel count: $(dmesg | grep -o 'audit_lost=[0-9]*' | tail -1)"
  } >> $D/info.txt
  ) &
# CPU heat and speed over the session (COMPAT #13), in thermal.txt: once a minute, the uptime, each thermal zone's
# temperature, each CPU cluster's speed, each cooling device's state and the battery's temperature. The header names
# the columns. Shows whether, and when, the Duet throttles in real use.
( z=$(ls -d /sys/class/thermal/thermal_zone* 2>/dev/null); c=$(ls -d /sys/class/thermal/cooling_device* 2>/dev/null)
  f=$(ls -d /sys/devices/system/cpu/cpufreq/policy* 2>/dev/null); b=$(ls /sys/class/power_supply/*/temp 2>/dev/null | head -1)
  { echo "Once a minute: uptime (s) | thermal zones (°C) | CPU clusters (MHz) | cooling devices (state) | battery (°C) | Bluetooth UART (rx: bytes received, oe: overruns, fe: framing; all since its last open)"
    echo "columns: | $(for d in $z; do printf '%s ' "$(cat $d/type)"; done)| $(for d in $f; do printf '%s ' ${d##*/}; done)| $(for d in $c; do printf '%s ' "$(cat $d/type)"; done)| ${b:-none}"
  } > $D/thermal.txt
  while :; do
    l="$(up) |"; for d in $z; do l="$l $(( ($(cat $d/temp 2>/dev/null || echo 0) + 500) / 1000 ))"; done
    l="$l |"; for d in $f; do l="$l $(( $(cat $d/scaling_cur_freq 2>/dev/null || echo 0) / 1000 ))"; done
    l="$l |"; for d in $c; do l="$l $(cat $d/cur_state 2>/dev/null || echo -)"; done
    [ -n "$b" ] && l="$l | $(( ($(cat $b 2>/dev/null || echo 0) + 5) / 10 ))"
    # rx too (boot 15): overruns scale with the traffic, so a quiet session and an LE-scan burst need telling apart
    l="$l | $(grep -i 'mmio:0x11003000' /proc/tty/driver/serial 2>/dev/null | grep -oE '(rx|oe|fe|brk):[0-9]+' | tr '\n' ' ')"
    echo "$l" >> $D/thermal.txt; sleep 60
  done ) &
# gbos-bt's tries can outlast boot (up to ~6 minutes): append them once it's done (or after 10 minutes)
( i=0; while [ "$(getprop vendor.gbos.bt.done)" != 1 ] && [ $i -lt 120 ]; do sleep 5; i=$((i + 1)); done
  { echo; echo "Bluetooth tries (gbos-bt; at $(up) s; done: [$(getprop vendor.gbos.bt.done)]):"
    cat /dev/gbos-bt.txt 2>/dev/null || echo "(no /dev/gbos-bt.txt)"
    echo "Bluetooth UART now: [$(grep -i 'mmio:0x11003000' /proc/tty/driver/serial 2>/dev/null)]; its interrupts per CPU: [$(grep -E 'ttyS1|11003000' /proc/interrupts | tr -s ' ')]"
    echo "CPU idle states entered so far: $(idlecount)"
  } >> $D/info.txt ) &
# The power HAL, early (COMPAT #13; vendor.sh step 9b): 5 minutes after boot completes, so a short session still
# answers whether it runs and whether its writes land (the late block below adds the hint counts). libperfmgr retries
# a failed write every 500 ms, forever: the failed-write count and the HAL's denials show a wrong path or label.
( i=0; while [ "$(getprop sys.boot_completed)" != 1 ] && [ $i -lt 360 ]; do sleep 5; i=$((i + 1)); done; sleep 300
  { echo; echo "Power HAL at $(up) s: [$(getprop init.svc.vendor.power-hal-aidl)], exits: $(dmesg | grep -c "Service 'vendor.power-hal-aidl'.*exited"), config [$(getprop vendor.powerhal.config)], failed node writes so far: $(logcat -d | grep -c 'Failed to write to node'), hal_power_default denials: $(dmesg | grep -c 'scontext=u:r:hal_power_default')"
    printf 'Its nodes now:'; for f in /sys/devices/system/cpu/cpufreq/policy0/scaling_min_freq /sys/devices/system/cpu/cpufreq/policy4/scaling_min_freq \
        /sys/devices/system/cpu/cpufreq/policy4/scaling_max_freq /sys/class/devfreq/13040000.gpu/min_freq /sys/class/devfreq/13040000.gpu/max_freq; do
      if [ -e $f ]; then printf ' %s=%s' ${f#/sys/} "$(cat $f)"; else printf ' %s=MISSING' ${f#/sys/}; fi; done; echo
    echo "devfreq devices: $(ls /sys/class/devfreq 2>/dev/null | tr '\n' ' ')"
    compositor
  } >> $D/info.txt ) &
# gbos-dexopt's result (COMPAT #34): once it's done, or after 60 minutes
( i=0; while ! getprop vendor.gbos.dexopt | grep -q -E '^(done|skipped)' && [ $i -lt 720 ]; do sleep 5; i=$((i + 1)); done
  { echo; echo "App compilation (gbos-dexopt, at $(up) s): [$(getprop vendor.gbos.dexopt)]"
    echo "Compiler filters now: $(dumpsys package dexopt 2>/dev/null | grep -o -E 'status=[a-z-]+' | sort | uniq -c | tr -s ' ' | tr '\n' ';')"
    # the power HAL (COMPAT #13; vendor.sh step 9b): running, its restarts, the speeds it set, the hints it got
    echo; echo "Power HAL (libperfmgr): [$(getprop init.svc.vendor.power-hal-aidl)], exits so far: $(dmesg | grep -c "Service 'vendor.power-hal-aidl'.*exited"); power.stats: [$(getprop init.svc.vendor.power.stats-default)]"
    echo "CPU speed floors now: policy0 $(cat /sys/devices/system/cpu/cpufreq/policy0/scaling_min_freq 2>/dev/null), policy4 $(cat /sys/devices/system/cpu/cpufreq/policy4/scaling_min_freq 2>/dev/null); power HAL config [$(getprop vendor.powerhal.config)]; stand-ins (QEMU): $(cat /dev/gbos-power/* 2>/dev/null | tr '\n' ' ')"
    for d in /sys/class/devfreq/*; do [ -e $d ] || continue
      echo "devfreq $(basename $d): $(cat $d/governor) min $(cat $d/min_freq) max $(cat $d/max_freq) now $(cat $d/cur_freq); speeds: $(cat $d/available_frequencies)"; done
    dumpsys android.hardware.power.IPower/default 2>&1 | head -60 | sed 's/^/  /'
    echo; compositor
  } >> $D/info.txt ) &
# Sleep and CPU sets (COMPAT #7, #34), 10 minutes after boot completed: the cpusets as they ended up (something later
# in boot could override gbos.rc's), the wake locks held, suspend's counts, gbos-sleep's log and the last wake-up.
( while [ "$(getprop sys.boot_completed)" != 1 ]; do sleep 5; done; sleep 600
  { echo; echo "Sleep (at $(up) s): wake locks [$(cat /sys/power/wake_lock)]; suspend success $(cat /sys/power/suspend_stats/success 2>/dev/null) fail $(cat /sys/power/suspend_stats/fail 2>/dev/null) last failed [$(cat /sys/power/suspend_stats/last_failed_dev 2>/dev/null)]; mem_sleep [$(cat /sys/power/mem_sleep)]"
    echo "gbos-sleep: $(logcat -d -s gbos-sleep 2>/dev/null | grep -v '^-' | tail -3 | cut -c19- | tr '\n' ';')"
    echo "Last wake-up: $(dmesg | grep -E 'PM: suspend exit|PM: Wakeup|wakeup source|resume' | tail -3 | tr '\n' ';')"
    echo "CPU sets: $(for g in top-app foreground background system-background restricted; do printf '%s=%s ' $g $(cat /dev/cpuset/$g/cpus); done)"
  } >> $D/info.txt ) &
# Cameras (COMPAT #20), 2 minutes after boot completed: which modules loaded, the I2C clients that bound (rear ov8856
# 2-0010 and its focus motor 2-000c, front ov02a10 4-003d), the V4L2 and media nodes, and the drivers' kernel lines.
( while [ "$(getprop sys.boot_completed)" != 1 ]; do sleep 5; done; sleep 120
  { echo; echo "Cameras (at $(up) s): modules [$(grep -oE '^(phy_mtk_mipi_csi_0_5|mtk_seninf|mtk_camsv|ov8856|ov02a10|dw9768) ' /proc/modules | tr -d '\n')]"
    for c in 2-0010 2-000c 4-003d; do echo "  i2c $c: $(cat /sys/bus/i2c/devices/$c/name 2>/dev/null || echo absent) driver=$(basename $(readlink /sys/bus/i2c/devices/$c/driver 2>/dev/null) 2>/dev/null)"; done
    for v in /sys/class/video4linux/*; do [ -e $v ] && echo "  $(basename $v): $(cat $v/name)"; done
    echo "  media: $(ls /dev/media* /dev/v4l-subdev* 2>/dev/null | tr '\n' ' ')"
    echo "  gbos-camera: $(getprop vendor.gbos.camera); provider: $(getprop init.svc.vendor.camera.provider)"
    dumpsys media.camera 2>/dev/null | grep -E 'Number of camera devices|Device [0-9]+ is|Facing|ERROR' | head -8 | sed 's/^/  /'
    dmesg | grep -iE 'seninf|camsv|ov8856|ov02a10|dw9768|csi-rx|1a04|1a05' | tail -25 | sed 's/^/  /'
  } >> $D/info.txt ) &
# Shutdown: init stops services with SIGTERM before it unmounts (and SIGKILLs them 3 s later): flush once more.
bye() { step "stopping at $(up) s (shutdown or reboot)"; sync; exit 0; }
trap bye TERM
# Flush often, so a hang or a power-off loses seconds, not minutes. If the partition fills up anyway (logcat is
# capped at 72 MiB a boot, the kernel log isn't), drop the oldest other boot.
gone=0
while :; do
  sleep 15 & wait $!   # (wait, so a SIGTERM runs bye at once)
  [ $gone = 1 ] || grep -q " $M " /proc/mounts || { gone=1; step "the partition is no longer mounted on $M at $(up) s: this boot's logs since then are in RAM only"; }
  sync; chmod -R a+rX $D 2>/dev/null   # logcat makes its files 640
  set -- $(df -k $M | tail -n 1)
  if [ "${4:-0}" -lt 65536 ]; then set -- $M/boot-*; [ $# -gt 1 ] && rm -rf "$1"; fi
done
EOF
sudo chmod 755 $SV/bin/gbos-logsave.sh; sudo setfattr -n security.selinux -v u:object_r:vendor_file:s0 $SV/bin/gbos-logsave.sh
#    Started in "on init", right after the system's init.rc has started logd and mounted pstore, so it covers a boot
#    that dies before /data is mounted; started again at post-fs-data and boot completed in case it died (boot 5). su like
#    the other gbos services: init may execute it (gbos_exec, sepolicy/gbos.cil), and su is permissive on this system.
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
#    the compositor stays on GLES (skiaglthreaded, as theirs); drm_hwcomposer's backend: step 6.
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
# 9b. Power HAL (COMPAT #13; speed, Dec 8): the kukui LineageOS port's libperfmgr power HAL (their v7 vendor, as
#    step 9; Apache-2.0) in place of the emulator's example, which ignores every hint. libperfmgr writes the sysfs
#    nodes powerhint.json (below) names when Android sends a hint: a touch raises the CPU and GPU floors, an app
#    launch runs everything at full speed, Battery Saver caps the big cores and the GPU. The values are ours, higher
#    than kukui's (the user prefers speed to a cool Duet, Dec 8); with no hint, the floors stay at the lowest speed,
#    so idle battery use doesn't change. The kernel's thermal trips still apply. Paths: the Duet's (boot 12's logs:
#    cpufreq policy0 = CPUs 0-3, policy4 = CPUs 4-7, 793-1989 MHz; the Mali's devfreq is 13040000.gpu, 16 speeds,
#    300-800 MHz). Hints start once boot completes (perfmgr-lineage.rc sets vendor.powerhal.init).
#    Checked on the host (Dec 8): the service and the six libraries our vendor lacks are ARMv8.0-clean
#    (isa_realhits, unguarded: 0), and every symbol resolves against our vendor, the LLNDK and bionic (symcheck.py).
#    Only one IPower/default may be declared, so the example APEX goes; it also held the power.stats HAL (energy
#    data for the battery page), whose service and library move to /vendor unchanged (an APEX can't be edited
#    without re-signing it).
K=/mnt/kukui/vendor
for l in android.hardware.power-V6-ndk.so android.hardware.thermal@2.0.so android.hardware.thermal@1.0.so libperfmgr.so \
         pixel-power-ext-V1-ndk.so android.frameworks.stats-V2-ndk.so; do
  [ ! -e $SV/lib64/$l ] || { echo "power HAL: $l is in our vendor already: check it's the same ABI" >&2; exit 1; }
  sudo install -m 644 -o root -g root $K/lib64/$l $SV/lib64/$l; done
sudo install -m 755 -o root -g 2000 $K/bin/hw/android.hardware.power-service.lineage-libperfmgr $SV/bin/hw/
sudo install -m 644 -o root -g root $K/etc/init/android.hardware.power-service.lineage-libperfmgr.rc \
  $K/etc/init/perfmgr-lineage.rc $SV/etc/init/
sudo install -m 644 -o root -g root $K/etc/vintf/manifest/android.hardware.power-service.lineage.xml $SV/etc/vintf/manifest/
t=$(mktemp -d); sudo unzip -p $SV/apex/com.android.hardware.power.apex apex_payload.img > $t/p.img
for f in bin/hw/android.hardware.power.stats-service.example lib64/android.hardware.power.stats-V2-ndk.so \
         etc/vintf/android.hardware.power.stats.xml; do debugfs -R "dump /$f $t/$(basename $f)" $t/p.img 2>/dev/null
  [ -s $t/$(basename $f) ] || { echo "power.stats: no /$f in the example APEX" >&2; exit 1; }; done
sudo install -m 755 -o root -g 2000 $t/android.hardware.power.stats-service.example $SV/bin/hw/
sudo install -m 644 -o root -g root $t/android.hardware.power.stats-V2-ndk.so $SV/lib64/
sudo install -m 644 -o root -g root $t/android.hardware.power.stats.xml $SV/etc/vintf/manifest/
rm -rf $t; sudo rm $SV/apex/com.android.hardware.power.apex
sudo tee $SV/etc/init/android.hardware.power.stats-service.example.rc >/dev/null <<'EOF'
# gbos-duet: the example power.stats HAL, moved out of the emulator's power APEX (scripts/vendor.sh, step 9b)
service vendor.power.stats-default /vendor/bin/hw/android.hardware.power.stats-service.example
    class hal
    user system
    group system
EOF
# Values: highest priority first (libperfmgr applies the first-listed value any active hint asks for).
sudo tee $SV/etc/powerhint.json >/dev/null <<'EOF'
{
  "Nodes": [
    { "Name": "CPULittleClusterMinFreq", "Paths": ["/sys/devices/system/cpu/cpufreq/policy0/scaling_min_freq"],
      "Values": ["1989000", "1716000", "793000"], "DefaultIndex": 2, "ResetOnInit": true },
    { "Name": "CPUBigClusterMinFreq", "Paths": ["/sys/devices/system/cpu/cpufreq/policy4/scaling_min_freq"],
      "Values": ["1989000", "793000"], "DefaultIndex": 1, "ResetOnInit": true },
    { "Name": "CPUBigClusterMaxFreq", "Paths": ["/sys/devices/system/cpu/cpufreq/policy4/scaling_max_freq"],
      "Values": ["1989000", "1508000"], "DefaultIndex": 0, "ResetOnInit": true },
    { "Name": "GPUMinFreq", "Paths": ["/sys/class/devfreq/13040000.gpu/min_freq"],
      "Values": ["800000000", "300000000"], "DefaultIndex": 1, "ResetOnInit": true },
    { "Name": "GPUMaxFreq", "Paths": ["/sys/class/devfreq/13040000.gpu/max_freq"],
      "Values": ["800000000", "500000000"], "DefaultIndex": 0, "ResetOnInit": true }
  ],
  "Actions": [
    { "PowerHint": "INTERACTION", "Node": "CPULittleClusterMinFreq", "Duration": 0, "Value": "1716000" },
    { "PowerHint": "INTERACTION", "Node": "CPUBigClusterMinFreq", "Duration": 0, "Value": "1989000" },
    { "PowerHint": "INTERACTION", "Node": "GPUMinFreq", "Duration": 0, "Value": "800000000" },

    { "PowerHint": "LAUNCH", "Node": "CPULittleClusterMinFreq", "Duration": 5000, "Value": "1989000" },
    { "PowerHint": "LAUNCH", "Node": "CPUBigClusterMinFreq", "Duration": 5000, "Value": "1989000" },
    { "PowerHint": "LAUNCH", "Node": "GPUMinFreq", "Duration": 5000, "Value": "800000000" },

    { "PowerHint": "EXPENSIVE_RENDERING", "Node": "GPUMinFreq", "Duration": 0, "Value": "800000000" },

    { "PowerHint": "LOW_POWER", "Node": "CPUBigClusterMaxFreq", "Duration": 0, "Value": "1508000" },
    { "PowerHint": "LOW_POWER", "Node": "GPUMaxFreq", "Duration": 0, "Value": "500000000" }
  ]
}
EOF
python3 -I -c "import json,sys; json.load(open(sys.argv[1]))" $SV/etc/powerhint.json || { echo "powerhint.json doesn't parse" >&2; exit 1; }
# Under QEMU (no cpufreq, no devfreq) libperfmgr's writes fail, and it retries them every 500 ms, forever, holding
# its lock (libperfmgr FileNode::Update): not how it runs on the Duet. So QEMU gets stand-in files in /dev and a
# config naming them (the HAL reads /vendor/etc/${vendor.powerhal.config}). ro.boot.hardware.vulkan=pastel is on
# run_qemu.sh's command line only (QEMU boots the Duet's command line otherwise). Dec 8: a two-guest QEMU boot had
# system_server killed by its watchdog (main thread 184 s in one message, around an app launch); no thread was in
# a power HAL call at the dump, so CPU starvation is likelier; the single-guest boot with these stand-ins checks it.
sudo sed -E 's#/sys/devices/system/cpu/cpufreq/(policy[0-9])/#/dev/gbos-power/\1_#; s#/sys/class/devfreq/13040000\.gpu/#/dev/gbos-power/gpu_#' \
  $SV/etc/powerhint.json | sudo tee $SV/etc/powerhint-qemu.json >/dev/null
[ "$(sudo grep -c '/dev/gbos-power/' $SV/etc/powerhint-qemu.json)" = 5 ] || { echo "powerhint-qemu.json: paths not replaced" >&2; exit 1; }
sudo tee $SV/etc/init/gbos-power-qemu.rc >/dev/null <<'EOF'
# gbos-duet: QEMU only: stand-in speed-limit files for the power HAL (scripts/vendor.sh, step 9b)
on early-init && property:ro.boot.hardware.vulkan=pastel
    mkdir /dev/gbos-power 0755 root root
    write /dev/gbos-power/policy0_scaling_min_freq 793000
    write /dev/gbos-power/policy4_scaling_min_freq 793000
    write /dev/gbos-power/policy4_scaling_max_freq 1989000
    write /dev/gbos-power/gpu_min_freq 300000000
    write /dev/gbos-power/gpu_max_freq 800000000
    setprop vendor.powerhal.config powerhint-qemu.json
EOF
# 9c. Thermal HAL: tools/gbos-thermal.c, real temperatures from the kernel's thermal zones, in place of the emulator's
#    thermal APEX. That one reports two fixed fake values (skin 30.1 °C, battery 30.2 °C, with fake skin throttling
#    thresholds) and no CPU sensor, so Diagnostics showed no CPU temperature (it asks HardwarePropertiesManager for
#    CPU temperatures, which system_server gets from IThermal.getTemperaturesWithType(CPU)). mica's thermal HAL has
#    ARMv8.1 atomics; kukui ships none. Only one IThermal/default may be declared, so the APEX goes (its VINTF
#    fragment with it). Built here without the NDK (the host can't download it): clang for Android, linked against
#    the image's own libc, liblog and libbinder_ndk (all LLNDK); the source says why that is enough. The binary
#    takes the example's name, which vendor_file_contexts already labels hal_thermal_default_exec (step 10), so
#    init runs it in hal_thermal_default with no new policy. QEMU (Dec 9, by hand with a fake Duet sysfs tree):
#    thermalservice connects (AIDL 3) and lists the four zones; getDeviceTemperatures(CPU, CURRENT) = [80.123].
TL=$B/thermal-link; rm -rf $TL; mkdir -p $TL
for l in /mnt/gb/system_a/system/lib64/libbinder_ndk.so /mnt/gb/system_a/system/lib64/liblog.so /mnt/emu/rt/lib64/bionic/libc.so; do
  [ -e $l ] || { echo "thermal HAL: $l missing (mounts: scripts/sources.sh)" >&2; exit 1; }; ln -s $l $TL/; done
clang --target=aarch64-linux-android35 -march=armv8-a -mno-outline-atomics -O2 -fPIE -ffreestanding -nostdinc \
  -isystem "$(clang -print-resource-dir)/include" -fno-stack-protector -Wall -Wextra -Werror \
  -c -o $B/gbos-thermal.o $HOME/gbos-duet/tools/gbos-thermal.c
ld.lld -pie --dynamic-linker=/system/bin/linker64 -z now -z relro -z noexecstack --hash-style=gnu --build-id=sha1 \
  --allow-shlib-undefined -o $B/gbos-thermal $B/gbos-thermal.o -L$TL -lbinder_ndk -llog -lc
[ "$($HOME/gbos-duet/scripts/isa_realhits.sh $B/gbos-thermal | awk '{print $1}')" = 0 ] ||
  { echo "thermal HAL: instructions the Duet lacks" >&2; exit 1; }
sudo rm $SV/apex/com.android.hardware.thermal.apex
sudo install -m 755 -o root -g 2000 $B/gbos-thermal $SV/bin/hw/android.hardware.thermal-service.example
sudo tee $SV/etc/init/android.hardware.thermal-service.gbos.rc >/dev/null <<'EOF'
# gbos-duet: the Duet's thermal HAL, tools/gbos-thermal.c (scripts/vendor.sh, step 9c)
service vendor.thermal-hal /vendor/bin/hw/android.hardware.thermal-service.example
    class hal
    user nobody
    group system
    interface aidl android.hardware.thermal.IThermal/default
EOF
sudo tee $SV/etc/vintf/manifest/android.hardware.thermal-service.gbos.xml >/dev/null <<'EOF'
<!-- gbos-duet: the Duet's thermal HAL, tools/gbos-thermal.c (scripts/vendor.sh, step 9c) -->
<manifest version="1.0" type="device">
    <hal format="aidl">
        <name>android.hardware.thermal</name>
        <version>3</version>
        <fqname>IThermal/default</fqname>
    </hal>
</manifest>
EOF

# 9e. Charge limit (COMPAT, "Charge limit"): tools/gbos-charge.c, the IDesktopPowerChargeControl/default service
#    Googlebook's charge-limit setting calls (DesktopChargingOptimizationController, desktop-services.jar). Without it
#    the framework logs "HAL not available" and the battery charges to 100%. It sets the EC's battery sustainer
#    (EC_CMD_CHARGE_CONTROL v2); mica's own service is Qualcomm-only (the source says why). Built as the thermal HAL
#    is (9c), against the same libraries. Root, for /dev/cros_ec (0600 root), in su like our other services.
#    The Duet (boot 17, by hand from /data/local/tmp): the framework's "lower=80, upper=80" reached the EC
#    ("EC result 0"), the EC went idle and the battery stopped charging at 88%; off turned the sustainer off.
clang --target=aarch64-linux-android35 -march=armv8-a -mno-outline-atomics -O2 -fPIE -ffreestanding -nostdinc \
  -isystem "$(clang -print-resource-dir)/include" -fno-stack-protector -Wall -Wextra -Werror \
  -c -o $B/gbos-charge.o $HOME/gbos-duet/tools/gbos-charge.c
ld.lld -pie --dynamic-linker=/system/bin/linker64 -z now -z relro -z noexecstack --hash-style=gnu --build-id=sha1 \
  --allow-shlib-undefined -o $B/gbos-charge $B/gbos-charge.o -L$TL -lbinder_ndk -llog -lc
[ "$($HOME/gbos-duet/scripts/isa_realhits.sh $B/gbos-charge | awk '{print $1}')" = 0 ] ||
  { echo "charge HAL: instructions the Duet lacks" >&2; exit 1; }
sudo install -m 755 -o root -g 2000 $B/gbos-charge $SV/bin/hw/gbos-charge
sudo tee $SV/etc/init/gbos-charge.rc >/dev/null <<'EOF'
# gbos-duet: the Duet's charge limit, tools/gbos-charge.c (scripts/vendor.sh, step 9e)
service vendor.gbos-charge /vendor/bin/hw/gbos-charge
    class hal
    user root
    group root
    interface aidl com.android.desktop.power.IDesktopPowerChargeControl/default
    seclabel u:r:su:s0
EOF
sudo tee $SV/etc/vintf/manifest/com.android.desktop.power.charge_control.gbos.xml >/dev/null <<'EOF'
<!-- gbos-duet: the Duet's charge limit, tools/gbos-charge.c (scripts/vendor.sh, step 9e) -->
<manifest version="1.0" type="device">
    <hal format="aidl">
        <name>com.android.desktop.power</name>
        <fqname>IDesktopPowerChargeControl/default</fqname>
    </hal>
</manifest>
EOF

# 9f. Cameras (COMPAT #20; notes/FINDINGS.md "Cameras: the plan"): the kukui LineageOS port's camera stack from their v7
#    vendor (step 9's image): libcamera 0.7.1 (LGPL-2.1) with their Android HAL (camera.libcamera.so), the simple
#    pipeline's software ISP on the GPU (configuration.yaml: mode gpu), its IPA module and proxy, the sensors' tuning
#    files, and Lineage's AIDL camera provider (Apache-2.0) with its device library and the V1 camera interfaces it
#    was built against (the system's compatibility matrices take provider 1-4). The kernel side: patches 0009-0011,
#    loaded by gbos-camera.sh (below). Same files as their repo's camera/prebuilt (sha256 compared, Dec 10).
#    Checked on the host (Dec 10): ARMv8.0-clean (isa_realhits: 0 each), every symbol resolves against our vendor, the
#    LLNDK and bionic (symcheck.py). Not taken from them: libcamera_metadata (LLNDK on Android 17: the platform's copy,
#    which their HAL was fixed to use), libexif, libjpeg, libyuv, libhardware (ours resolve).
#    The provider runs as cameraserver, so the V4L2 and media nodes go to group camera (kukui's ueventd rules), and the
#    system DMA heap opens read-write for libcamera's buffers.
K=/mnt/kukui/vendor
for l in android.hardware.camera.provider-V1-ndk.so android.hardware.camera.device-V1-ndk.so \
         android.hardware.camera.metadata-V1-ndk.so camera.device-impl.lineage.so libcamera.so libcamera-base.so; do
  [ ! -e $SV/lib64/$l ] || { echo "camera: $l is in our vendor already: check it's the same ABI" >&2; exit 1; }
  sudo install -m 644 -o root -g root $K/lib64/$l $SV/lib64/$l; done
sudo install -d -m 755 -o root -g 2000 $SV/lib64/libcamera $SV/lib64/libcamera/ipa $SV/bin/libcamera $SV/etc/libcamera \
  $SV/share $SV/share/libcamera $SV/share/libcamera/ipa $SV/share/libcamera/ipa/simple
sudo install -m 644 -o root -g root $K/lib64/hw/camera.libcamera.so $SV/lib64/hw/
sudo install -m 644 -o root -g root $K/lib64/libcamera/ipa/ipa_soft_simple.so $SV/lib64/libcamera/ipa/
sudo install -m 755 -o root -g 2000 $K/bin/libcamera/soft_ipa_proxy $SV/bin/libcamera/
sudo install -m 755 -o root -g 2000 $K/bin/hw/android.hardware.camera.provider-service.lineage $SV/bin/hw/
sudo install -m 644 -o root -g root $K/etc/libcamera/camera_hal.yaml $K/etc/libcamera/configuration.yaml $SV/etc/libcamera/
sudo install -m 644 -o root -g root $K/share/libcamera/ipa/simple/ov8856.yaml $K/share/libcamera/ipa/simple/ov02a10.yaml \
  $K/share/libcamera/ipa/simple/uncalibrated.yaml $SV/share/libcamera/ipa/simple/
sudo install -m 644 -o root -g root $K/etc/permissions/android.hardware.camera.xml $K/etc/permissions/android.hardware.camera.front.xml \
  $SV/etc/permissions/
sudo install -m 644 -o root -g root $K/etc/vintf/manifest/android.hardware.camera.provider-service.lineage.xml $SV/etc/vintf/manifest/
# camera_hal.yaml names the sensors by device-tree path; ours are the same nodes (patch 0011)
sudo grep -q '"/base/soc/i2c@11009000/camera@10"' $SV/etc/libcamera/camera_hal.yaml
#    Their .rc, with a domain (the file's label has none) and the IPA proxy's path (kukui exports it globally from
#    init.kukui.rc; libcamera's compiled-in path is /vendor/libexec/libcamera).
sudo tee $SV/etc/init/android.hardware.camera.provider-service.lineage.rc >/dev/null <<'EOF'
# gbos-duet: the kukui LineageOS port's camera provider (scripts/vendor.sh, step 9f)
service vendor.camera.provider /vendor/bin/hw/android.hardware.camera.provider-service.lineage
    interface aidl android.hardware.camera.provider.ICameraProvider/internal/0
    class hal
    user cameraserver
    group audio camera input drmrpc usb
    ioprio rt 4
    capabilities SYS_NICE
    task_profiles CameraServiceCapacity MaxPerformance
    setenv LIBCAMERA_IPA_PROXY_PATH /vendor/bin/libcamera
    seclabel u:r:hal_camera_default:s0
EOF
echo "ro.hardware.camera=libcamera" | sudo tee -a $SV/build.prop >/dev/null
printf '%-60s %s\n' "/dev/video*" "0660   media      camera" "/dev/media*" "0660   media      camera" \
  "/dev/v4l-subdev*" "0660   media      camera" "/dev/dma_heap/system" "0666   system     system" | sudo tee -a $SV/etc/ueventd.rc >/dev/null
#    gbos-camera.sh (gbos.rc, early-boot, synchronous): load the camera drivers, then on a real Duet wait up to 10 s
#    for the sensors to bind, so the provider (class hal, started after early-boot) finds them. The Duet's boot time
#    doesn't matter (COMPAT #23); QEMU and other machines skip the wait. Result: logcat tag gbos-camera and
#    vendor.gbos.camera (info.txt).
sudo tee $SV/bin/gbos-camera.sh >/dev/null <<'EOF'
#!/system/bin/sh
# gbos-duet: camera drivers, before the camera provider starts (scripts/vendor.sh, step 9f; COMPAT #20)
log() { /system/bin/log -t gbos-camera -p i "$*"; }
/system/bin/modprobe -a -d /vendor/lib/modules/gbos phy_mtk_mipi_csi_0_5 mtk_seninf mtk_camsv ov8856 ov02a10 dw9768 ||
  log "modprobe failed: $?"
if ! tr '\0' ' ' < /proc/device-tree/compatible 2>/dev/null | grep -q 'google,krane'; then
  log "not a Duet: no wait"; setprop vendor.gbos.camera "not a Duet"; exit 0
fi
bound() { [ -e /sys/bus/i2c/devices/$1/driver ]; }
i=0
while [ $i -lt 40 ] && ! { bound 2-0010 && bound 4-003d; }; do sleep 0.25; i=$((i + 1)); done
r="rear $(bound 2-0010 && echo bound || echo missing), front $(bound 4-003d && echo bound || echo missing), focus $(bound 2-000c && echo bound || echo missing), $(ls /dev/v4l-subdev* 2>/dev/null | wc -l) subdevs, $(ls -d /sys/class/video4linux/video* 2>/dev/null | wc -l) video nodes, after $((i * 250)) ms"
log "$r"; setprop vendor.gbos.camera "$r"
exit 0
EOF
sudo chmod 755 $SV/bin/gbos-camera.sh

# 9d. Remote access (docs/remote-access.md, COMPAT #1): the Duet holds one SSH connection to the build host and
#    forwards the host's 127.0.0.1:15555 to its own adbd (127.0.0.1:5555 only, key-checked: graft.sh). The client is
#    Dropbear's, static (sources.sh tools); its key and the host's address live in ~/.config/gbos-duet/tunnel, never
#    in the repo. The host's account for it (gbos-tunnel) may only hold that one reverse forward. known_hosts pins the
#    host's ed25519 key for its public address (QEMU guests use it too, run_qemu.sh): an unknown key means no connection
#    (BatchMode). The service runs only while adbd does (gbos-system.rc), as nobody (key 0400 nobody), in su like our
#    other services. ExitOnForwardFailure: a forward the host refuses (a stale session still holding the port) ends
#    the connection, so the next try gets it.
RA=$HOME/.config/gbos-duet/tunnel; DBC=$HOME/gbos-duet/build/host/dropbear/dbclient
[ -s $RA/duet_key ] && [ -s $RA/host.conf ] && [ -x $DBC ] ||
  { echo "remote access: need $RA/duet_key, $RA/host.conf and $DBC (docs/remote-access.md)" >&2; exit 1; }
GBOS_TUNNEL_HOST=$(sed -n 's/^GBOS_TUNNEL_HOST=//p' $RA/host.conf)
python3 -I -c 'import ipaddress,sys; ipaddress.ip_address(sys.argv[1])' "$GBOS_TUNNEL_HOST" ||
  { echo "remote access: GBOS_TUNNEL_HOST in $RA/host.conf is not an IP address" >&2; exit 1; }
[ "$($HOME/gbos-duet/scripts/isa_realhits.sh $DBC | awk '{print $1}')" = 0 ] || { echo "dbclient: not ARMv8.0-clean" >&2; exit 1; }
sudo install -m 755 -o root -g 2000 $DBC $SV/bin/gbos-dbclient
sudo install -d -m 755 -o root -g root $SV/etc/gbos/tunnel $SV/etc/gbos/tunnel/.ssh
sudo install -m 400 -o 9999 -g 9999 $RA/duet_key $SV/etc/gbos/tunnel/duet_key
hk=$(cut -d' ' -f1,2 /etc/ssh/ssh_host_ed25519_key.pub)
printf '%s %s\n' "$GBOS_TUNNEL_HOST" "$hk" | sudo tee $SV/etc/gbos/tunnel/.ssh/known_hosts >/dev/null
sudo chmod 644 $SV/etc/gbos/tunnel/.ssh/known_hosts
# The tunnel's loop: tries again after a drop or a failed try, and never exits itself. init counts every exit of a
# service as a crash, and five before boot completes (or within 4 minutes) set sys.init.updatable_crashing: apexd then
# reverts a just-installed Play system update and restarts the device (boot 17's first QEMU test, offline at boot:
# "Native process 'gbos-tunnel' is crashing. Attempting a revert"; there was nothing to revert there). Waits 30 s,
# doubling to 2 minutes while tries fail; 30 s again after a connection that lasted 5 minutes. dbclient's warning
# that it can't name its user (static glibc reads no Android user database) is dropped.
sudo tee $SV/bin/gbos-tunnel.sh >/dev/null <<EOF
#!/system/bin/sh
# gbos-duet: remote access's SSH tunnel (docs/remote-access.md; scripts/vendor.sh step 9d)
host=\$(getprop ro.boot.gbos.tunnel_host); [ -n "\$host" ] || host=$GBOS_TUNNEL_HOST
port=\$(getprop ro.boot.gbos.tunnel_port); [ -n "\$port" ] || port=15555
wait=30
while :; do
  t0=\$(cut -d. -f1 /proc/uptime)
  /vendor/bin/gbos-dbclient -N -T -K 30 -i /vendor/etc/gbos/tunnel/duet_key -o BatchMode=yes \\
    -o ExitOnForwardFailure=yes -R 127.0.0.1:\$port:127.0.0.1:5555 gbos-tunnel@\$host 2>&1 |
    grep -v 'failed to identify current user'
  [ \$(( \$(cut -d. -f1 /proc/uptime) - t0 )) -ge 300 ] && wait=30
  sleep \$wait
  wait=\$((wait * 2)); [ \$wait -gt 120 ] && wait=120
done
EOF
sudo chmod 755 $SV/bin/gbos-tunnel.sh; sudo chown root:2000 $SV/bin/gbos-tunnel.sh
sudo tee $SV/etc/init/gbos-tunnel.rc >/dev/null <<'RC'
# gbos-duet: remote access (docs/remote-access.md; scripts/vendor.sh, step 9d). Started and stopped with adbd by
# gbos-system.rc when androidboot.gbos.remote=1 (the Duet's command line), once boot has completed. QEMU guests
# (run_qemu.sh) pass tunnel_port=15556, so a test never takes the Duet's port. Its messages (connection lost, host key refused) go to the kernel log, which gbos-logsave keeps.
service gbos-tunnel /vendor/bin/gbos-tunnel.sh
    user nobody
    group nobody inet
    setenv HOME /vendor/etc/gbos/tunnel
    restart_period 30
    stdio_to_kmsg
    disabled
    seclabel u:r:su:s0
RC

# adbd announces itself by mDNS whenever it listens on TCP (setup_adb: the first address with a port), loopback
# included, and Android 17's system_server advertises that on Wi-Fi (AdbdServicesManager, "adb-<serial>-<id>
# ._adb._tcp", port 5555: boot 17's first start on the Duet). Nobody can connect (adbd is on loopback only), but it
# tells the network there's a debuggable device, and adbd has no switch for it. So netd's OEM output chain drops
# outgoing mDNS packets that mention "_adb" (xt_string), and nothing else. Started by gbos-system.rc once netd runs,
# with remote access only; it waits for netd's chain. The same rule added by hand on the Duet (boot 17) dropped 18
# announcements after an adbd restart (9 IPv4, 9 IPv6); this script and its trigger are untested until the next boot.
sudo tee $SV/bin/gbos-mdnsguard.sh >/dev/null <<'EOF'
#!/system/bin/sh
# gbos-duet: drop adb's mDNS announcements (scripts/vendor.sh step 9d; docs/remote-access.md)
i=0; until iptables -w -L oem_out -n >/dev/null 2>&1 && ip6tables -w -L oem_out -n >/dev/null 2>&1; do
  i=$((i + 1)); [ $i -ge 60 ] && { echo "gbos-mdnsguard: no oem_out chain" > /dev/kmsg; exit 1; }; sleep 1; done
for t in iptables ip6tables; do
  $t -w -C oem_out -p udp --dport 5353 -m string --string _adb --algo bm -j DROP 2>/dev/null ||
    $t -w -A oem_out -p udp --dport 5353 -m string --string _adb --algo bm -j DROP ||
    echo "gbos-mdnsguard: $t rule failed" > /dev/kmsg
done
EOF
sudo chmod 755 $SV/bin/gbos-mdnsguard.sh; sudo chown root:2000 $SV/bin/gbos-mdnsguard.sh

# 10. SELinux (COMPAT #12): our policy additions (sepolicy/), compiled with the platform's into
#    precompiled_sepolicy. Every vendor file then gets its label from the file_contexts, which overrides the
#    labels set by hand above. rebuild.sh checks all four partitions' labels before packing.
#    Settings that vendor_init may not make are in system_ext's gbos-system.rc (graft.sh): the adb properties, the
#    window-shadows and APCF switches, the no-suspend wake lock.
$HOME/gbos-duet/scripts/sepolicy.sh compile
unlabeled=$(sudo find $SV ! -type l ! -exec sh -c 'getfattr -n security.selinux "$1" >/dev/null 2>&1' _ {} \; -print)
[ -z "$unlabeled" ] || { echo "staged vendor files without an SELinux label:" >&2; echo "$unlabeled" >&2; exit 1; }
echo "vendor staged: $SV"
