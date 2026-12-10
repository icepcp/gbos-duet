# GBOS -> Lenovo Chromebook Duet (krane, MT8183) feasibility — 2026-11-01

Source: mica-user/16471258 recovery.zip (sha256 cb68dd6d…, matches gbos-vm pin)
Extracted: ~/gbos-duet/dl/mica.raw, super/*.img, mounted at /mnt/gb/* (loop, ro; not persistent across reboot)
Tools: ~/gbos-duet/scripts/lpunpack.py, isa_scan.sh

## Blocker: CPU ISA
- build.prop: ro.bionic.cpu_variant=cortex-a55, dalvik.vm.isa.arm64.variant=cortex-a55 (=> armv8.2-a)
- MT8183 = Cortex-A73 + A53 = ARMv8.0-A: no LSE atomics, no LDAPR (RCpc), no dotprod.
- 962 / 2484 ELFs in system+vendor contain non-NOP v8.1+ instructions (PAC/BTI are NOP-space, ignored).
- Inlined, not runtime-dispatched: RefBase::incStrong (libutils) uses `ldadd`;
  libbinder transact; init; runtime APEX linker64 (ldapr x350, LSE x500+) and bionic libc.
- => Stock image SIGILLs in first-stage init / the dynamic linker on the Duet.

## Possible workarounds
1. Kernel undef-hook emulation of LSE/LDAPR/SDOT/UDOT/RETAA (slow: trap per atomic).
2. Static binary rewrite: LDAPR->LDAR in place (same size, stronger semantics);
   LSE -> branch to LL/SC trampolines in an added segment. Must cover APEX payloads
   (re-sign / replace apex keys), vendor, APK native libs. Big but performant.
3. Hybrid: in-place LDAPR->LDAR + kernel emulation for LSE.
Plus ART: override dalvik.vm.isa.arm64.variant to cortex-a53 and recompile boot image.

## Other known issues (from earlier research)
4 GB RAM; Mali-G72 Panfrost/no usable Vulkan for Chrome; HALs for wifi/audio/sensors.

## Other images (2026-11-01, catalog: production_recovery.json)
- Real Googlebooks: lapis/moonstone/ruby = x86_64; mica (Dell) + quartz (HP) = arm64, BOTH cortex-a55 (quartz libutils byte-identical to mica).
- **Android Studio "Google APIs Desktop (Preview)" arm64-v8a API 37.1 r01** (dl.google.com/android/repository/sys-img/android-desktop/arm64-v8a-37.1_r01.zip, build CLE3.260929.004 desktop_generic-userdebug, dev-keys):
  cpu_variant=generic; LSE only inside outline-atomic helpers guarded by runtime check (cbz w16).
  Only 5 files w/ "unguarded" hits (1-19 each, likely data-in-text). => runs on ARMv8.0.
  Unpacked at dl/emu/arm64-v8a, mounted /mnt/emu/*.
- It lacks GBOS shell/apps: SystemUITitan, NexusLauncherRelease, SettingsGoogle, SetupWizardDesktop, GeminiShell, ContextualCursor, TaskManager, etc.
  Their native libs are v8.0-clean (only TFLite in SystemUITitan has 164 hits - check dispatch). Chrome/Trichrome clean.
  SystemUITitan/SettingsGoogle/TaskManager signed w/ mica platform key -> must re-sign with AOSP test platform key (emu uses dev-keys).
- Plan candidate: base = emulator image (system/system_ext/product/APEX) + graft mica GBOS apps (re-signed) + Duet kernel/vendor.

## QEMU graft test (2026-11-01) — scripts in ~/gbos-duet/scripts
- No KVM → QEMU 6.2 TCG, -cpu cortex-a72 (ARMv8.0, NO LSE = Duet-equivalent ISA), virt, virtio-gpu-pci 2D.
- Graphics: emulator vendor ranchu HWC3 with ro.vendor.hwcomposer.mode=client + display_finder_mode=drm,
  minigbm gralloc, ANGLE (system) on SwiftShader vulkan.pastel.so (from Cuttlefish com.google.cf.vulkan apex). Works (ANGLE reports SwiftShader Vulkan 1.3) but VERY slow under TCG.
- Disk: single GPT (vbmeta, super, metadata, userdata); fstab patched to /dev/block/by-name/*; super built by scripts/lpmake.py; staged partitions packed as ext4 (fstab accepts ext4).
- Removed sensors multihal (crash-loops w/o emulator host). adb: vendor/bin/gbos-net.sh sets static IP; hostfwd 127.0.0.1:5555. Host adb key baked into initrd /adb_keys.
- Stock emulator image boots on v8.0 CPU: ZERO SIGILL. SystemUI starts (boot_completed slow, >25 min under TCG+SwiftShader).
- Graft (scripts/graft.sh): system=emu, system_ext=emu minus SystemUI/Launcher3/Settings/GoogleSdkSetup + mica SystemUITitan, SettingsGoogle, NexusLauncherRelease, SetupWizardDesktop, etc + mica permissions/sysconfig/overlay; product=mica whole (emu product/etc/selinux kept).
  Emulator dev-keys != AOSP test keys, so ALL build-key APKs on both sides re-signed with AOSP test keys (platform/testkey/shared/media) and plat_mac_permissions.xml platform cert patched.
  Gotcha: do NOT re-sign networkstack (e0d4…) — shares UID with APEX-embedded apps (tethering, cellbroadcast) → system_server "Signature mismatch" crash.
- Serial: build/out/serial.sock (scripts/gsh.py 'cmd' runs as root); monitor build/out/mon.sock (screendump).

## KEY RESULT: hybrid "real GBOS Java framework on v8.0 natives" (2026-11-01 ~19:00)
- GBOS is not just apps: mica services.jar 35MB vs emu 26MB, plus system_server jar desktop-services.jar (7MB, e.g. DesktopDeviceStatePolicy).
  Graft-only (emu framework) crashed: ClassNotFound com.android.server.desktop.power.DesktopDeviceStatePolicy$Provider (from mica overlay config).
- JNI check (notes/jni/dexnatives.py, custom dex parser; Ubuntu dexdump too old): emu natives register 5195 methods, ALL present w/ identical
  signatures in mica framework/services/framework-graphics. mica adds only 21 (brotli, ukey2, trusttoken, desktop ProfileDetectionService).
  => mica Java framework + emu (v8.0) native libs is ABI-compatible at JNI boundary.
- scripts/hybrid.sh: mica system/framework (jars+framework-res, preopt dropped), mica classpaths pbs, app oat dirs removed,
  mica-only libdesktop_power_jni (Rust, v8.0-clean) + rust deps, mica etc/permissions+sysconfig (minus strict-signature xml).
- Result: mica system_server + desktop-services runs on cortex-a72 TCG with NO crashes for 30+ min; doing first-boot dexopt
  (~15s/package under TCG). SystemUITitan launch pending.
- Build order: graft.sh -> hybrid.sh -> rebuild.sh -> run_qemu.sh (MEM=8192).

## Next steps
1. Finish QEMU boot → confirm SystemUITitan/NexusLauncher render (screendump via mon.sock).
2. Measure RAM at idle (target: fits Duet 4GB?).
3. Duet: mainline/ChromeOS MT8183 kernel w/ Android configs (binder, etc.), vendor = emu vendor minus ranchu bits
   + Mesa panfrost (GL) / SwiftShader fallback, drm_hwcomposer, depthcharge-signed kernel partition, boot from USB.

## State at pause (2026-11-02, weekly usage 96%)
- Hybrid boot blocker #1 found: DesktopRepairModeService (registered via product/overlay/DesktopServicesOverlay.apk) blocks boot phase
  in ServiceManager.waitForService("vendor.google.desktop.vpd_executor.IVpdExecutor/default") -> watchdog kills system_server after ~180s.
- Fix attempted: copied mica Rust HAL vendor.google.desktop.vpd_executor.vpd-executor (v8.0-clean) + its own Rust dylibs into
  /vendor/lib64/gbos (LD_LIBRARY_PATH wrapper in /vendor/etc/init/vpd-executor.rc, seclabel su) + vintf fragment.
  After that boot (data kept via KEEP_META/KEEP_DATA), watchdog sysrq dumps were still seen; adb went offline and the serial shell hung,
  so NOT yet confirmed whether the VPD HAL started or a different service blocks now.
- Resume: kill VM, boot again (MEM=8192, KEEP_* data), then check: getprop init.svc.vendor.google.desktop.vpd_executor.vpd-executor,
  newest /data/anr/* for waitForServiceNative callers, logcat "Since '...' could not be found".
  Fallback if more vendor-only desktop HALs block: patch DesktopServicesOverlay to drop those services, or stub the AIDL services.

## Resume on a fresh box (2026-12-04)
- New Azure ARM64 VM (4x Neoverse-N1, 31 GB, no KVM); dl/ and build/ rebuilt from scratch. All three download pins verified
  (mica sha256 cb68dd6d…, emulator sha1 146d3b4b…, Cuttlefish sha256 051caf80…). Cuttlefish: the ci.android.com artifact
  page embeds the signed storage.googleapis.com URL; scrape it from the page HTML (the /raw/ path 404s).
- Emulator partitions are ext4 (mount -o ro,noload), mica's and Cuttlefish's are EROFS. The emulator vendor is a separate GPT
  image (vendor.img, partition 1 at sector 2048), not inside system.img's super.
- Script bugs found and fixed:
  - hybrid.sh never re-signed framework-res.apk: root can't write a user-owned mktemp file in sticky /tmp
    (fs.protected_regular=2) and the && chain hid it from set -e. So "android" kept mica's platform cert while every
    platform app was re-signed with the AOSP test key. Now signed via a root-owned temp under build/ and verified.
  - hybrid.sh copied mica's preinstalled-packages-strict-signature.xml (contradicting the gotcha); now skipped/removed.
  - rebuild.sh assumed build/parts/ and parts/system_dlkm.img already existed; run_qemu.sh hardcoded -smp 8 (now nproc).
- Rust dylibs: mica's and the emulator's export IDENTICAL dynamic symbol sets (libstd, libbinder_rs, libandroid_logger,
  libbinder_rs_ndk_compat...): same toolchain, bytes differ only by -mcpu tuning, and mica's Rust code has no unguarded
  LSE. So the earlier "toolchain-hash specific, keep a separate dylib dir" gotcha was wrong; the /vendor/lib64/gbos +
  sh -c LD_LIBRARY_PATH wrapper is gone. Only dylibs the emulator lacks are added. New scripts/symcheck.py does a static
  DT_NEEDED + symbol resolution check (bionic IFUNCs handled) before spending a boot cycle.
- DesktopRepairModeService (decompiled desktop-services.jar with jadx) at boot phase 520, when not in repair mode:
  readPostManufacturingConfig() -> waitForService(IVpdExecutor/default) -> getValue(RO_VPD,"post_manufacturing_config")
  (exceptions caught), then removeRepairPartitionIfNotKept() -> RepairPartitionUtil.removePartition() ->
  waitForService("com.google.android.desktop.ISuperPartitionUtils/default"): a SECOND blocker behind the VPD one.
  That service is mica's system_ext lazy HAL super-partition-utils (Rust, ARMv8.0-clean; needs
  libsuper_partition_utils_aidl_V1.dylib.so from mica system/lib64). graft.sh now adds it.
- Other blocking waitForService calls in desktop-services are on demand only (ARC/Chrome data importers,
  AppTunerMonitor gated by ro.desktop.app_tuner.supported, which mica doesn't set). The rest use waitForDeclaredService
  (returns null when the HAL isn't in VINTF). plat_service_contexts has a "*" catch-all, so undeclared names can register
  in permissive mode.

## KEY RESULT: Googlebook boots to the desktop on ARMv8.0 (2026-12-04)
- Boot 1 (MEM=8192, fresh data): odrefresh compiled everything in seconds (exit 80), system_server reached phase 520 at
  ~20 min and blocked on IVpdExecutor: init refused ctl.interface_start with "Could not get process context". The grafted
  binary keeps mica's label vpd_executor_exec, which the emulator policy lacks; init errors even in permissive mode.
  (The Nov 2 rc had seclabel su for this reason; the stock mica rc doesn't.) Started both HALs by hand from adb as root:
  system_server passed 520 -> 550 -> 600 -> 1000, sys.boot_completed=1 at ~23 min. Googlebook SetupWizardDesktop on screen.
- VPD getValue fails on QEMU (no VPD), caught; then super-partition-utils ran
  `lpmodify remove /dev/block/by-name/super super_partition_utils_repair` (success, a no-op) and both lazy HALs exited when idle.
- Skipping setup (device_provisioned, user_setup_complete for user 10, setup wizards disabled) brings up the desktop:
  NexusLauncherActivity (u10) + SystemUITitan Taskbar/StatusBar/NotificationShade + wallpaper. The taskbar draws ~3-5 min
  after the HOME intent under TCG (NexusLauncher inflating).
- Zero SIGILL anywhere (dmesg + logcat). The only native crash was the ranchu fingerprint HAL (no emulator host, like the
  sensors HAL), now removed in vendor.sh. Java: CellBroadcastReceiver fails to start its receiver (no modem), harmless.
- Boot 2 attempt with hand-extracted KEEP images boot-looped (init fatal -> reboot 'bootloader' at ~25-38 s). Cause: my
  dd used iflag=skip_bytes with a sector offset, so the "metadata/userdata" images were slices of super. Replaced by
  scripts/save_data.sh (by GPT name, sector offsets, fsck check on metadata).
- Boot 3 (MEM=4096 like the Duet, fresh data, all fixes scripted): init started both lazy HALs itself in u:r:su:s0 at
  phase 520, they served one call each and exited 0; boot_completed at ~21 min from power-on; 0 tombstones; 0 lmkd kills.
- RAM (guest view):
  | State | MEM | MemTotal - MemAvailable | Total PSS | AnonPages | zram used |
  | --- | --- | --- | --- | --- | --- |
  | setup wizard | 8192 | 1.5 GB | 1737 MB / 106 procs | 855 MB | ~0 |
  | desktop | 8192 | 1.6 GB | (dumpsys timed out) | 948 MB | ~0 |
  | setup wizard | 4096 | 1.0 GB | 1245 MB / 86 procs | 511 MB | 5 MB |
  | desktop | 4096 | 1.3 GB | (not measured) | 820 MB | 52 MB |
  system_server is the biggest process (351-433 MB PSS). With 4 GB the kernel keeps less page cache and fewer cached apps
  run, so 4 GB looks workable, though graphics buffers on the real GPU will add to it.
- Under TCG, SurfaceFlinger with SwiftShader client composition burns 300%+ CPU whenever something animates; that makes
  the guest very slow (dumpsys meminfo times out even at 240 s). It's an emulation artifact: the Duet composes on Mali.
- 4 GB desktop: memory PSI some avg60 ~0.16%, 0 lmkd kills, 0 tombstones. NexusLauncher did ANR once
  (TouchInteractionService, 96 s) with CPU PSI at 95% and memory PSI at 0: CPU starvation under TCG, not memory.
- Warm boot (MEM=4096, KEEP pair from scripts/save_data.sh): BOOT_COMPLETED ~8 min after power-on (cold: ~21 min),
  single kernel boot, both lazy HALs ran and stopped again. After a reboot Googlebook shows its own login screen
  (com.google.android.desktop.identity.login/.LoginLauncherActivity: "User", "Use as guest", "Add user").

## Live USB for the Duet: own kernel, drm_hwcomposer, depthcharge image (2026-12-04)
- **Display composer.** Ranchu HWC3 refuses any DRM driver but virtio_gpu ("Ranchu HWComposer is only expected to be
  used with virtio_gpu"), so it can't drive mediatek-drm. Cuttlefish's vendor ships drm_hwcomposer as a vendor APEX
  (com.android.hardware.graphics.composer.drm_hwcomposer.apex, armv8-a/cortex-a53, LSE only behind the
  outline-atomics guard, same label hal_graphics_composer_default_exec, composer3 v5 like ranchu's). vendor.sh drops it
  into /vendor/apex and removes hwc3.rc.
  - First try stalled before /data: the APEX has its own VINTF fragment, and keeping ranchu's hwc3.xml declared
    IComposer/default twice, so servicemanager failed to parse the whole device manifest ("Cannot add manifest
    fragment") and found no HAL at all (vold looped on keystore2). Removing hwc3.xml fixed it.
  - It then rendered the Googlebook login screen on virtio-gpu ("Found Backend 'generic' for 'Virtual-1'").
    `vendor.hwc.backend_override=client` keeps everything on one plane, as ranchu's client mode did.
  - It reads the DRM "panel orientation" property. The krane DTS has `rotation = <270>` on its portrait-native panel,
    so SurfaceFlinger should come up in landscape on the Duet without any orientation sysprop.
- **minigbm on the Duet.** The emulator's libminigbm_gralloc.so has a "mediatek" (dumb buffer) backend.
- **Kernel.** ACK android16-6.12 (the emulator kernel's branch: 6.12.69 there, 6.12.97 here) with gki_defconfig plus
  kernel/duet.config, built natively with Ubuntu clang 14 (no LTO/BTF/kCFI). It's monolithic: MT8183 clocks, pinctrl,
  PMIC, SCPSYS, mediatek-drm and DSI, the krane panels (boe,tv101wum-nl6 / auo,kd101n80-45na, one driver), cros-ec
  (SPI), i2c-hid touch, the hammer keyboard, mtk-sd, xhci-mtk/mtu3, usb-storage/UAS, USB NICs, Panfrost (unused for
  now), pstore/ramoops, fbcon and coreboot/VPD are all built in, plus virtio for QEMU. Image is 33 MB, 15.8 MB as lz4.
  - GKI pieces that are vendor modules in the emulator had to be built in: the DMA-BUF system heap
    (`system_heap.ko`), zram, virtio.
  - cfg80211/mac80211/ath10k are modules (RFKILL is m in GKI), loaded from /vendor/lib/modules/gbos by gbos.rc after
    /vendor/firmware is available. Firmware is linux-firmware QCA6174 hw3.0 firmware-sdio-6.bin + board-2.bin; the
    upstream krane DTS already selects `variant=LE_Krane`, which board-2.bin has.
  - gki_defconfig's CONFIG_CMDLINE_EXTEND appends `kvm-arm.mode=protected` and friends; set CONFIG_CMDLINE="" and
    KVM off so the bootloader's command line is the whole command line.
  - The ramdisk for our kernel must not list the emulator's modules: first-stage init treats a listed module that
    fails to load as fatal. build_qemu_disk.sh now also writes initrd-gbos.img without them.
- **Finding the disk.** The emulator's init has `androidboot.boot_part_uuid` (AOSP, added for ChromeOS hardware).
  depthcharge replaces `%U` in the kernel command line with the kernel partition's GUID in lowercase, the kernel
  puts PARTUUID in block uevents (6.12 has it), and init compares the two strings. Init then creates by-name links
  only for that disk, so ChromeOS's eMMC partitions don't show up. Init only resolves the UUID on MMC, NVMe or SCSI
  disks: a USB stick is SCSI. Under QEMU the image has to go on virtio-scsi, not virtio-blk, to test this.
  Under QEMU: "Boot device a003e00.virtio_mmio/virtio0/host0/target0:0:0/0:0:0:0 found via partition UUID".
- **depthcharge (firmware-kukui-12573.B source read):**
  - The FIT config takes kernel, fdt, ramdisk and compatible. A ramdisk must be uncompressed.
  - Kernel compression none/lz4/lzma. lz4 must be the frame format with independent blocks, because libpayload's
    lz4_wrapper rejects dependent blocks; the kernel's own `Image.lz4` target uses the legacy format.
  - The uncompressed size comes from the arm64 Image header, with no fixed cap.
  - Configs are ranked against google,<board>[-revN][-skuN]. Without a compatible property in the config, it reads
    the DTB root's.
  - build_usb.sh writes an explicit .its with all of these spelled out.
- **USB image** (scripts/build_usb.sh, 14 GiB for "16 GB" sticks, 2.2 GB as .zst):
  - Partitions: KERN-A (ChromeOS kernel type, priority 15, successful), vbmeta, super, metadata, userdata.
  - The kpart is signed with the vboot developer keys (`futility vbutil_kernel --verify` passes).
- **USB networking.** Declaring android.hardware.ethernet makes EthernetService manage eth0 with DHCP (QEMU's slirp
  lease came through: "10.0.2.15/24 ... dynamic eth0"), and adb over TCP kept working. On the Duet that's a USB-C
  hub's NIC; gbos-net's static IP is now QEMU-only (androidboot.gbos.target=qemu).
- **Live-USB safety.** gbos.rc holds a wakelock on the Duet so the system never suspends (resume could re-enumerate
  the stick under the running system), and `usbcore.autosuspend=-1` is on the command line.
- **Black screen on the first USB-image boot under QEMU: no ashmem.** boot_completed came at ~23 min and SystemUITitan's
  status bar drew, but the setup wizard crash-looped with `RuntimeException: Failed to create shared Bitmap!`
  (Icon.writeToParcel -> Bitmap.asShared). HWUI's `ashmem_create_region` failed with "Unable to stat ashmem device".
  - libcutils only uses memfd if the kernel also answers ashmem ioctls on memfds; otherwise it needs /dev/ashmem.
  - In ACK android16-6.12 ashmem is a Rust driver (drivers/staging/android/ashmem.rs, `depends on SHMEM && RUST`),
    and so is WrapFD. Without a Rust toolchain olddefconfig silently dropped CONFIG_RUST, CONFIG_ASHMEM and
    CONFIG_ANDROID_WRAPFD from gki_defconfig.
  - Fix: kernel.sh installs rustc 1.82.0 (ACK's RUSTC_VERSION) + rust-src + bindgen-cli 0.69.5, and turns
    MODVERSIONS off: RUST needs `!MODVERSIONS || GENDWARFKSYMS`, and GENDWARFKSYMS needs debug info.
  - The config check now compares against gki_defconfig too, with a short allowlist of toolchain/debug-only extras.
- **Result with the Rust kernel (ashmem built in): the live-USB image boots to the Googlebook setup wizard under
  QEMU.**
  - Setup: our 6.12.97 kernel, the Duet command line (no qemu flags), the disk on SCSI found through
    boot_part_uuid, and a fresh userdata formatted on first boot.
  - Boot: boot_completed at ~21.5 min (TCG, 4 vCPU, 4 GB), and the setup wizard ("Hola") on screen ~30 s later.
  - Health: no am_crash, 0 tombstones, 0 SIGILL; both lazy HALs ran and stopped.
  - Memory: MemAvailable 2.9 of 4.0 GB at the setup wizard.
  - `GUEST=usb` now boots a qcow2 overlay so the image itself stays pristine. A test boot formats userdata and
    stores a metadata key, and the earlier tests had written into the image.
- **External display (USB-C DP alt mode) is possible on krane.** The board has an ITE IT6505 DP transmitter fed by
  the SoC's DPI, but upstream's kukui.dtsi doesn't describe it. (Only its pin names are there: `IT6505_HPD_L`,
  `DPI_D0`...) ChromeOS kernel commit 55500342cfdb adds it, and postmarketOS carries that patch (pmaports MR !6358,
  merged Apr 2025: "tested on krane ... External display is working").
  - It's our `kernel/patches/0001` plus `CONFIG_DRM_ITE_IT6505=y`. It must be built in: the DPI is a mediatek-drm
    component, and the whole DRM device, internal panel included, waits for the DPI's bridge.
  - The mt8183 DPI caps the pixel clock at 100 MHz (`mtk_dpi.c` mt8183_conf), so modes above 1080p30 are filtered
    in the kernel. Most monitors end up at 720p60.
  - Re-tested under QEMU (`GUEST=usb`) with the bridge built in:
    - boot_completed at ~22 min, and the setup wizard renders;
    - 0 am_crash, 0 tombstones;
    - the image stays byte-identical to its `.zst`.

    QEMU can't exercise the bridge itself: its virt machine has its own device tree. Both krane DTBs were checked
    with dtc: `ite,it6505` is okay, and so is `dpi@14015000`.
- **First hardware attempt (Dec 5): "no bootable system found" at Ctrl+U.** Before suspecting the hardware, the
  built image was re-checked as the firmware reads it:
  - the GPT is valid;
  - KERN-A at LBA 2048 has type ChromeOS kernel, priority 15, successful 1;
  - the kpart extracted from the image verifies (`futility vbutil_kernel --verify`, body verification succeeded);
  - the devkeys keyblock flags (23 = `!DEV DEV !REC !MINIOS`) allow developer-mode boot.

  Likely cause, not yet confirmed: the user said they wrote "the zst via dd", which leaves a zstd frame (`28 b5 2f fd`)
  where the GPT should be.
  `docs/duet-usb.md` now decompresses while writing, adds a partition-table check, and has a firmware-log recipe
  for this failure (`/sys/firmware/log` from ChromeOS, booted with Ctrl+D in the same session).
- **Second hardware attempt (Dec 5), stick rewritten with `zstd -dc | dd`:**
  - depthcharge accepted the kernel: the screen went black instead of "no bootable system" (the first attempt's
    write was the problem, as suspected);
  - then the Duet rebooted to the developer screen by itself.

  Logs requested: pstore from ChromeOS, `/var/spool/crash`, and the firmware event log. `docs/duet-usb.md` has the
  collection steps. Logs go in `build/duet-logs/` (gitignored).
- **ChromeOS on the user's Duet blocks `sudo` in the crosh shell.** The host name there is `krane-rev6`, i.e.
  board revision 6. The error is "The 'no new privileges' flag is set, which prevents sudo from running as root":
  recent ChromeOS starts crosh with no_new_privs. The developer-mode console (VT2, Ctrl+Alt+Forward, log in as
  `chronos`) still allows `sudo`. `docs/duet-usb.md` now does every root step there, using
  `/home/chronos/user/Downloads` (the `~/Downloads` of crosh).
- **`scripts/duet-logs.sh`** (Dec 5): the pstore/crash/eventlog collection as one script, because typing it on the
  Duet was error-prone.
  - It runs as root in ChromeOS VT2 and is fetched from GitHub raw by `curl | sudo bash`.
  - It writes to `MyFiles/Downloads` (or `Downloads`) with a pasteable `summary.txt`.
  - Tested on the build host with fake pstore files (`PSTORE=`, `CRASH=`, `OUT_BASE=` overrides).
  - pstore's root directory is 0750 (`fs/pstore/inode.c`) while its files are 0444, so root is needed only to list it.
- **The emulator's `dlkm_loader` aborts under our kernel.** It's harmless, but noisy; there's a cleanup item in handoff.
  It loads the emulator kernel's modules, which fail with "Exec format error"
  (`.gnu.linkonce.this_module section size must match the kernel's built struct module size`). Then it
  LOG(FATAL)s about 11 s into boot. It showed up in the test data for duet-logs.sh (the last QEMU serial log).
- **Third hardware attempt (Dec 6, 00:56 Duet time): first real logs. Kernel up, then no interrupts, so no USB
  disk, so panic.** The logs came from `duet-logs.sh`; the raw files are in `build/duet-logs/20261206-010955/`.
  - The Duet: `google,krane-sku176`, ChromeOS 16868.37.0 (M158), firmware `Google_Krane.12573.351.0` (RO
    `.67.0`), developer mode, `dev_boot_usb=1`.
  - depthcharge loaded our FIT and picked the sku176 DTB ("Hardware name: MediaTek krane sku176 board").
  - console-ramoops, in order:
    - `Failed to map interrupt for /soc/timer@10017000` (-22) at t=0;
    - `init: ... InitBootDevicesFromPartUuid(): boot partition not found after polling timeout` at 10.3 s;
    - "Attempted to kill init", panic, reboot.

    The event log shows the resulting boot loop: three boots 17–20 s apart.
  - Cause: `CONFIG_MTK_IRQ` was off.
    - mt8183.dtsi sets `interrupt-parent = <&sysirq>` at the root, and sysirq (`mediatek,mt6577-sysirq`, the
      interrupt-polarity controller in front of the GIC) is that driver.
    - Without it, no SoC device gets an interrupt (xHCI, MMC, the GPT timer...). So the USB stick never
      enumerated, and first-stage init's 10 s poll for the `boot_part_uuid` disk ran out.
  - Why it was off: `MTK_IRQ` is `default ARCH_MEDIATEK`. kernel.sh ran `make gki_defconfig` (no MediaTek), then
    merged duet.config into that full `.config`, which already said `# CONFIG_MTK_IRQ is not set`, so the merge kept
    it. kernel.sh now merges the fragments (`gki_defconfig` + `duet.config`) before olddefconfig. MTK_IRQ was the
    only symbol that changed (full `.config` diff). duet.config now lists it explicitly.
  - Why QEMU didn't catch it: the virt machine has no sysirq. Its devices hang off the GIC directly.
  - pstore held only `console-ramoops-0`, and with `loglevel=4` that is just warnings. There was no
    `dmesg-ramoops` and `/var/spool/crash` was empty. Most likely ChromeOS's crash reporter took the dmesg record
    out at boot and, without crash-report consent, kept nothing. (The firmware log shows the ramoops region:
    `RAMOOPS 0xffedb000 size 0x100000`.)
  - Changes for the next attempt, so the console record carries the whole kernel boot:
    - `loglevel=7`, lowered to 4 by `gbos.rc` at Android's early-init;
    - no `console=ttyS0` (nobody reads the UART without SuzyQ, and 115200 baud would stall a full log);
    - `duet-logs.sh` also saves the ramoops settings and crash_reporter's log lines.
- **`scripts/dtcheck.py`: a build-time check that QEMU can't do** (Dec 5, written after the MTK_IRQ panic).
  - It parses the krane DTB (sku176 and sku0) and lists every enabled node with a `compatible`. A node whose
    compatible strings appear nowhere in the kernel Image or our `.ko` files has no driver in this build (a driver's
    `of_device_id` table holds those strings).
  - `build_usb.sh` runs it first and stops on any node not in `kernel/dtcheck-known.txt`. That file lists the
    reviewed no-driver nodes, each with its reason: CPUs, the typec connector, data-only nodes, the parts that
    need the SCP/codec work, the cr50 TPM, the EC's SPI flash, and so on.
  - Its first run found two more gaps besides MTK_IRQ, both now in `duet.config`:
    - `PWRSEQ_SIMPLE`: the Wi-Fi SDIO host (mmc1) waits for its `mmc-pwrseq-simple` node, the QCA6174's
      reset/enable GPIOs. Without it, no Wi-Fi at all.
    - `GENERIC_ADC_THERMAL`: the two board thermistors on AUXADC channels.
  - After the fixes, all 26 nodes it reports are in the known list, for both SKUs.

## Other Duet projects, and what we took from them (2026-12-05)

Looked at how other ROMs for this tablet are put together, to reuse what they already found on the real hardware.

### The kukui LineageOS port: github.com/alpha-liu-01/android_device_google_kukui
- **What it is:** LineageOS 23.2 (Android 16, API 36) for the kukui family. Tested on Krane sku176 and sku0, and on
  Kodama. Releases are zips of a whole-disk image (v7, Nov 14 2026, 1.1 GB) for the stick, booted with Ctrl+U,
  plus an installer app that writes it to the eMMC. Apache-2.0. Active (27 stars, pushed Nov 14).
- **How it's built:** a real AOSP device tree (`device/google/kukui`) on LineageOS's "mainline" common device.
  Kernel: postmarketOS's 6.18.28 (`-mt81`) with ~20 patches in `bringup/kernel`, prebuilt and packed by scripts.
  Patches to AOSP projects in `patches/`. Bring-up was done in phases (`docs/phase-0..4.md`, in Chinese), one boot
  at a time from a logged USB boot, with a log kept on a partition of the stick. `docs/fixes.md` lists later
  fixes; no item is called fixed before the user confirms it.
- **Their stack:** Mesa 25.3 Panfrost (GLES 3.1 on the Mali-G72) and PanVK; minigbm "generic" on `card0`;
  drm\_hwcomposer (AOSP); v4l2\_codec2 with H.264 decode/encode on the SCP; AOSP default AIDL audio with a
  kukui mixer patch; their own IIO sensors sub-HAL (accelerometer + light); libcamera with its software ISP and
  ported ISP/SENINF drivers (cameras work); Lineage's libperfmgr power HAL. SELinux permissive.
  `TARGET_ARCH_VARIANT := armv8-a`, `TARGET_CPU_VARIANT := generic`: no ARMv8.1 instructions in their binaries.
- **Working on Krane** (their README): keyboard cover, touch, USI pen, Wi-Fi, Bluetooth HID, both cameras, battery,
  sensors, H.264 hardware decode. **Not working:** external display (their DT has no IT6505), hardware-backed keys.
- **Their boot-time failures, in order** (`docs/phase-3.md`, 14 attempts before the desktop), checked against our
  build:

  | Their failure | Cause | Us |
  | --- | --- | --- |
  | `/dev/block/by-name/super` missing | `androidboot.boot_devices` must name the disk's platform path exactly (`soc/11201000.usb/11200000.usb`) | We use `androidboot.boot_part_uuid=%U` instead; worked in QEMU, untested on krane |
  | Backlight on, no picture, `EGL_BAD_NATIVE_WINDOW` | minigbm opened Panfrost's render node, which has no dumb buffers | **Not us.** Checked our minigbm: its `mediatek` backend is the generic dumb one (same function table as `vkms`), there's no Panfrost backend, so it skips `renderD128` and allocates on mediatek-drm's `card0` |
  | `netd` exits, zygote loop | `xt_bpf`, `xt_policy` missing | Built in (GKI) |
  | `system_server` crash: `synchronizeKernelRCU failed -97` | `NET_KEY` (AF\_KEY) missing | Built in |
  | ActivityManager abort: "Kernel configs could not be fetched" | `/proc/config.gz` missing | `IKCONFIG_PROC=y` |
  | Rescue Party factory-reset prompt, reboot | userdebug only skips Rescue Party while a USB gadget is connected; krane's port is host-only | **Applies.** `vendor.sh` now sets `persist.sys.disable_rescue=true` |
  | Apps: `EGL_NOT_INITIALIZED` | `/dev/dri/*` was 0660 | Ours come from the stock `ueventd.rc` (0666) |
  | No touch or keys in Android | `evdev` was a module, not loaded | `INPUT_EVDEV=y` |
  | "HWC did not hotplug", panel blinks | **DRM master**, see below | **Applies.** Kernel patch 0002 |

- **DRM master on mediatek-drm (kernel patch 0002).** mediatek-drm has no render node, so minigbm opens the
  primary node. The allocator service does that when it starts and becomes master implicitly (first opener).
  drm\_hwcomposer opens `card0` only when SurfaceFlinger connects, finds it isn't master, and calls `SET_MASTER`.
  Upstream refuses: EACCES (it runs as `system:graphics` without CAP\_SYS\_ADMIN, per its APEX rc) and EBUSY
  (master taken). Our drm\_hwcomposer then stops with "DRM/KMS master access required" (string checked in the
  APEX binary), and SurfaceFlinger aborts with "HWC did not hotplug". Our minigbm never drops master (no
  `DROP_MASTER` ioctl in the binary). QEMU can't show any of this, because minigbm uses virtio-gpu's render node.
  Their patch lets any `SET_MASTER` take over. `kernel/patches/0002-drm-graphics-group-takes-master.patch` is
  narrower: only callers in Android's graphics group (AID 1003), and only on drivers without a `master_drop`
  hook. It logs "<comm>[pid] takes DRM master over". minigbm's own ioctls (dumb create/map, PRIME, GEM close)
  need neither master nor authentication in 6.12 (`drm_ioctl.c`), so the displaced allocator keeps working.
- **Taken into our build (Dec 5):**
  - **Touch orientation.** On their krane, with the display installed at 270 degrees, swipes came in 90 degrees
    off until an IDC set `touch.orientation = ORIENTATION_270`. Our display path is the same (drm\_hwcomposer
    reports the panel's `rotation = <270>` and SurfaceFlinger installs it), so `vendor.sh` writes
    `Vendor_27c6_Product_0e30.idc` (sku176) and `..._0e31.idc` (sku0). The Goodix finger and pen nodes share the
    id, so one file covers both. (Their `04F3:2ABE` Elan files are for Kodama: not taken.)
  - **Keyboard cover top row.** The Hammer (`18d1:503c`) reports F1–F10. Their keylayout maps them to the keycaps:
    back, forward, refresh, fullscreen, overview, brightness down/up, mute, volume down/up, an order they checked
    on krane. `vendor.sh` builds `Vendor_18d1_Product_503c.kl` from Googlebook's `Generic.kl` with those ten
    lines changed. Every label used exists in Googlebook's `libinput.so` (one unknown label voids the file).
  - **Bluetooth firmware name.** (Wrong, corrected after boot 9: `mt8183-kukui-krane.dtsi` overrides this to
    `nvm_00440302_i2s_eu.bin`, so the renamed copy was never found. See "Boot 9 on the Duet".) The base kukui DTS
    (6.12 and mainline) sets `firmware-name = "nvm_00440302_i2s.bin"`.
    linux-firmware has no such file, and `btqca` asks for exactly that name: its only fallback swaps the
    extension for `.bin`, which here is the same name. The i2s file linux-firmware does ship is
    `nvm_00440302_i2s_eu.bin`; their image ships the same bytes (sha256 `5f2e8de9…`, matched). `sources.sh` fetches
    it and the rampatch (pinned like the Wi-Fi files), and `vendor.sh` installs it under the DTS's name. The BT
    modules still aren't loaded: that's phase 1.
  - **sbs-battery (kernel patch 0003, theirs unchanged).** Krane's EC I2C tunnel answers RunTimeToEmpty with
    -EIO, and `power_supply_uevent()` then drops the whole battery uevent (6.12 has the same code). The health HAL
    would only see battery changes on its poll timer.
- **Noted for later, not taken now:**
  - **Wi-Fi on a busy first boot:** while the first boot writes a fresh userdata, ath10k's firmware download over
    SDIO times out, the driver never retries, and `wlan0` never appears. The next boot is fine. Their fix is a
    script that unbinds and rebinds `ath10k_sdio` once the disk is quiet (`kukui-wifi-reprobe.sh`). Ours loads
    ath10k at early-boot, during our first-boot writes too: if Wi-Fi is missing on the first boot only, this is
    why. adb goes over USB Ethernet anyway.
  - **Suspend on the stick:** deep suspend cuts USB power, so the system disk disappears (their
    `mt8183-usb-suspend-power.patch` and the KukuiUsbSuspend switch). That confirms our no-suspend wakelock.
    Their other suspend items: Panfrost refusing suspend (-EBUSY), ath10k WoWLAN timing out ("failed to start
    wow: -110"), and frozen user space refusing suspend.
  - **SVS (CPU/GPU voltage scaling, phase 2):** `mtk-svs` fails ("svs start fail") unless CCI devfreq and Panfrost
    follow OPP changes: `mtk-cci-devfreq-opp-disable.patch` (by krecks) and
    `panfrost-devfreq-opp-notifier.patch`. Both are needed when we turn on `MTK_SVS`.
  - **Overlay planes (phase 2):** mediatek-drm on MT8183 rejects framebuffers narrower than 64 px. The status bar
    in panel orientation is 42 px wide, so with overlays it falls back to GPU composition
    (`mtk-drm-mt8183-min-fb-size.patch`). Irrelevant while we use the `client` backend.
  - **Hardware video (phase 3):** v4l2\_codec2 with H.264 only (VP8/VP9 off), `mtk-vcodec-enc-data-offset.patch`,
    `mtk-mdp3-mt8183-scp-abi.patch` (15 KB), SCP firmware `mediatek/mt8183/scp.img`.
  - **Audio (phase 1):** Krane has no 3.5 mm jack; speaker and built-in mic only. Their routes follow alsa-ucm-conf's
    `mt8183_mt6358_ts3a227_max98357`:
    - speaker: `I2S3_CH1 DL1_CH1` = 1, `I2S3_CH2 DL1_CH2` = 1 (`ADDA_DL_CH1/2 DL1_CH1/2` = 0, `HPL/HPR Mux` = 0);
    - built-in mic: `MTKAIF_DMIC` = 1, `Mic Type Mux` = 2, `UL3_CH1 ADDA_UL_CH1` = 1, `UL3_CH2 ADDA_UL_CH2` = 1.

    The card shows up as `mt8183_mt6358...` in `/proc/asound/cards` and isn't always card 0 (a USB DAC can come
    first). Our vendor has `tinymix`, so a boot-time route is possible before any HAL work.
  - **`firmware-cells` DTS patch:** for 6.18 only (an OF-core change there broke the coreboot table). 6.12 is fine;
    `GOOGLE_COREBOOT_TABLE`/`VPD` are built in.
  - **SanDisk USB 3 sticks** hang their boot (issue #10): their initramfs lacked `uas`/`sd_mod`. Ours has
    `USB_UAS`, `USB_STORAGE` and `BLK_DEV_SD` built in.
- **Reusing their binaries.** Their vendor binaries are armv8-a builds for API 36 and are Apache-2.0 (Mesa: MIT,
  libcamera: LGPL). Grafted into our vendor, they could fill the gaps that the emulator, Cuttlefish and mica
  can't: Mesa Panfrost instead of building Mesa ourselves, the IIO sensors sub-HAL, v4l2\_codec2, and the
  libcamera HAL. Unchecked: whether they link only against libraries our vendor has (or the LLNDK), and whether
  API 36 vendor code is fine on our API 37 system (Treble says it should be). Getting them means downloading the
  1.1 GB release and unpacking `super` from its disk image. Their sensor HAL source (`hal/sensors`) is in the repo
  if building turns out simpler.

### Others
- **github.com/krecks/android_device_google_kukui:** a fork of the above; its author wrote the CCI devfreq/SVS fix.
- **github.com/Tinnci/mt8183-isp50-port:** the MT8183 ISP 5.0 + SENINF camera drivers ported to Linux 6.18+, with
  libcamera's software ISP. The kukui port's camera work (`bringup/camera`) builds on the same drivers.
- **postmarketOS wiki (google-krane):** everything but the cameras works on mainline; accelerometer, magnetometer
  and light sensors through the EC. pmaports MR 4733 notes that krane has no headphone jack.
- **github.com/nosidak/FedoraOnDuet, github.com/hexdump0815/linux-mainline-on-arm-chromebooks:** Linux distro
  images; nothing Android-specific.
- **linux-mediatek list (Aug 2023):** USB-C display limited to 1280x720 on MT8183, the same DPI clock limit as in
  patch 0001's notes.

## Re-tests and pipeline fixes (2026-12-05 evening)
- **QEMU re-test of the 17:25 image** (the MTK\_IRQ fix, `PWRSEQ_SIMPLE`, `GENERIC_ADC_THERMAL`, `loglevel=7` until
  early-init): `GUEST=usb`, first boot, `sys.boot_completed=1` at 1330 s of uptime, `/proc/sys/kernel/printk`
  = `4 4 1 7` (lowered by `gbos.rc` as intended), no tombstones. The setup wizard was on screen
  (`build/out/usb7.png`).
- **`goldfish-logcat` restarted every 5 s all boot long** (152 times in that run's serial log). It's the
  emulator's `logcat -f /dev/hvc1 ${ro.boot.logcat}`, `class main` in `init.ranchu.rc`. Neither our QEMU nor the
  Duet command line sets `androidboot.logcat`, so init fails to expand the arguments, and logs an error to the
  console each time (on the Duet: the panel). Harmless to boot, since apexd has nothing to roll back on
  `sys.init.updatable_crashing`. `vendor.sh` now marks it `disabled`.
- **`sed -i` stripped SELinux labels from staged vendor files.** It writes a new file and renames it, and the
  `security.selinux` xattr doesn't come along. Four files had been unlabeled for a while: `etc/fstab.ranchu`,
  `etc/init/vpd-executor.rc`, `etc/init/gbos-net.rc` and (new tonight) `etc/init/hw/init.ranchu.rc`. Permissive mode
  hid it; enforcing would have refused them. `vendor.sh` now edits through `sedl`, which puts the label back,
  and ends by failing if any staged file is unlabeled. All four are `vendor_configs_file` again.
- **QEMU test of the 17:51 image** (the above, plus kernel patches 0002/0003, the touch IDC, the Hammer keylayout,
  Bluetooth firmware, `disable_rescue`, `goldfish-logcat` disabled, labels restored): first boot,
  `sys.boot_completed=1` at 1239 s, printk `4 4 1 7`, no tombstones, setup wizard on screen (`usb8.png`).
  `persist.sys.disable_rescue` reads `true`. No "takes DRM master over" in dmesg, as expected under QEMU: there
  the composer is the first to open `card0`. `goldfish-logcat` never started. Inside the guest the new files
  have their labels (`vendor_idc_file`, `vendor_keylayout_file`, `vendor_file`, `vendor_configs_file`). This is
  the image to put on the stick: `build/out/gbos-duet-usb.img.zst`.

## First Googlebook boot on the Duet (2026-12-06)
- **Fourth hardware attempt: the setup wizard, usable, on the Duet.** Image of Dec 5 17:51 (the one above).
  The user's report:
  - Googlebook booted to the setup wizard and could be used.
  - The touchscreen, Wi-Fi, the volume rocker and the power button all work.

  That confirms on hardware:
  - depthcharge loading our FIT;
  - the MTK\_IRQ fix, the USB stick found by `boot_part_uuid`, first-stage mount;
  - the DSI panel, with mediatek-drm, minigbm's dumb buffers and drm\_hwcomposer composing to it;
  - touch, through the IDC files;
  - Wi-Fi: `PWRSEQ_SIMPLE`, the ath10k\_sdio modules and firmware. The first-boot SDIO timeout the kukui port
    saw didn't happen this time.

  Not yet reported: the keyboard cover, sound, Bluetooth, and whether dmesg has patch 0002's "takes DRM master
  over" (whether the handover was needed or the composer opened `card0` first).
- **A photo of the panel, about 5–26 s into the boot** (kernel console, printk 4 by then). Every message but one
  also appears in the QEMU serial logs:

  | Message | Cause | Action |
  | --- | --- | --- |
  | `dlkm_loader: Failed to insmod ... .gnu.linkonce.this_module section size must match`, then its abort and backtrace | The emulator kernel's modules under our kernel (known, cleanup item in handoff) | `vendor.sh` now runs `dlkm_loader` and the zram modprobe only for `androidboot.gbos.target=qemu` |
  | `ueventd: Failed to symlink /dev/block/mmcblk0p10 to .../by-name/reserved, which already links to mmcblk0p9` | Duet only: ChromeOS's eMMC has two partitions named `reserved`. Only the per-device link collides; `/dev/block/by-name` holds the stick's partitions alone | None |
  | `cutils-trace: Error opening trace file: Permission denied` | A process tracing before tracefs is set up for it | None |
  | `selinux: setxattr failed: /cache: Read-only file system` | `restorecon` on the read-only root | None |
  | `Checkpoint: No magic`, `vdc ... restoreCheckpoint ... '22: No magic'`, `vdc call failed with error code: 25` | userdata has `checkpoint=block`; there's no checkpoint to restore (no OTA) | None |
  | `vold: Error getting bootctrl v1.0 module` | No boot-control HAL (no A/B updates) | None |
  | `keystore2 generateKey returned service specific error: -67` | KeyMint's `ROLLBACK_RESISTANCE_UNAVAILABLE`: vold asks for a rollback-resistant key first, then retries without | None |
  | `Unable to set property 'ro.boottime.init.fsck.data' ... already set`, `Could not load single persistent property file`, `logd: Cannot read /data/misc/logd/event-log-tags` | First boot: userdata freshly formatted, fsck timing recorded twice | None |
- **Are logs saved on the stick? They weren't.**
  - The kernel log is in RAM: `log_buf_len=4M` holds the whole boot, but only until power-off. The pstore console
    record holds only console output (printk 4 after early-init), and only across a warm reboot.
  - Android's logs are in logd's RAM buffers.
  - Whatever Android does write to the stick, it writes to `/data` (tombstones, dropbox), which is
    metadata-encrypted (dm-default-key): unreadable from ChromeOS or another computer.

  So the image now writes them to the stick itself:
  - **Partition 6, `gbos_logs`:** 1 GiB FAT32, label `GBOS-LOGS`, type "basic data", at the end of the disk
    (`build_usb.sh`, `LOGS_MB`).
  - **`gbos-logsave`** (vendor, started in `on init` right after logd and pstore) mounts it (`fsck_msdos -p`
    first, since a hang leaves the FAT dirty) and makes `boot-NNNNN_<UTC>/` with:
    - `info.txt`: uname, command line, board;
    - `kernel.txt`: `dmesg -w`, so from power-on;
    - `logcat.txt`: main, system, crash and events buffers, rotated at 8 MiB × 9 files;
    - `pstore-previous-boot/`: the boot before this one, if it ended in a warm reboot;
    - `props-boot-completed.txt`: getprop once Android reports boot completed.
  - **Limits:** it keeps the newest 8 boots and `sync`s every 15 s, so a hang or a power-off loses about the last
    15 s. Below 64 MiB free it drops the oldest other boot.
  - **Reading it:** the partition shows up in ChromeOS's Files app when the stick is in, or on any computer.
    `duet-logs.sh` copies the newest two boots and puts their errors and crashes in `summary.txt`.
- **Testing the log partition under QEMU (`GUEST=usb`, Dec 6), three builds:**
  - **06:15 build, first boot:** `gbos-logsave` mounted the partition and made `boot-00001_...` 18 s into the boot.
    `sys.boot_completed` came at about 1,360 s. By then the boot folder had `kernel.txt` (3,200 lines, from
    `[0.000000]`), 13.6 MB of logcat (rotated once at 8 MiB) and the props. `dlkm_loader` never started.
  - **Bug found:** `README.txt` was empty. mksh writes a heredoc to a temp file under `/data/local/tmp`, and at
    `on init` `/data` isn't mounted, so `cat` got nothing. It's now written with `echo`s.
  - **Restarting the service** (a stand-in for a reboot) made `boot-00002`, with eight fake old folders present:
    the two oldest went, and the counter advanced. Stopping it also stopped its `dmesg` and `logcat` (init kills
    the process group).
  - **Power-off, simulated with `kill -9` on QEMU:** in the partition copied off the overlay, logcat ended 9 s
    before the kill. The FAT had its dirty bit set and the newest file had lost and over-allocated clusters, but
    everything else was intact.
  - **The next boot from the same overlay** (`OVERLAY_KEEP=1`) still showed the kernel's "Volume was not properly
    unmounted". That led to two findings:
    - Android's `fsck_msdos -p` printed "FILESYSTEM CLEAN; SKIPPING CHECKS": preen mode trusts the clean bit in
      FAT[1], which Linux never sets (Linux's dirty flag is the boot sector's `state` byte, 0x41). Now
      `fsck_msdos -p -f` (falling back to `-y`). By hand, `-p -f` fixed the over-allocated file and the lost
      chains.
    - It also reported "Invalid signature in fsinfo block": BSD fsck reads FSInfo as two sectors and wants 0x55AA
      at the end of both, and `mkfs.fat` leaves sector 2 (backup: 8) blank. `build_usb.sh` now writes the
      signature.

    The kernel's "not properly unmounted" warning stays after a power-off even when fsck has run (fsck doesn't
    touch Linux's flag). It's harmless.
  - **06:48 build (final, `gbos-duet-usb.img.zst`, sha256 `fcfd0ecfc8cb7fa1...`), first boot:**
    - `fsck_msdos -n` on the fresh partition: clean, rc 0. Only the FSInfo next-free hint was stale, which Linux
      writes loosely.
    - `sys.boot_completed` at about 1,370 s; printk `4 4 1 7`; no tombstones at boot completed;
      `vendor.dlkm_loader` never started.
    - Setup wizard on screen (`build/out/usb9.png` from the 06:15 build, `usb10.png` from this one).
- **The emulator's Bluetooth HAL aborts once the Bluetooth stack starts** (06:15 build, a few minutes after boot
  completed): "opening hci interface 0", "unable to open /dev/rfkill: Permission denied", "unable to open raw
  bluetooth socket: Address family not supported by protocol". Then `FORTIFY: FD_SET: file descriptor -1` in
  `AsyncFdWatcher`, twice in 4 minutes.
  - Not caused by today's changes. The 17:51 test counted tombstones at boot completed, before Bluetooth started.
  - On the Duet this repeats until the Bluetooth modules load (`AF_BLUETOOTH`). See `notes/HARDWARE.md`.
- **adb asks for nothing.** `ro.adb.secure=0` (from the emulator's system\_ext), `/adb_keys` is a dangling link
  to `/product/etc/security/adb_keys`, and `/data/misc/adb/adb_keys` is empty. A host whose key had never been
  authorized connected and got a shell. adbd listens on :5555 on every interface, so with Wi-Fi working on the
  Duet, anyone on the same network gets root (`adb root`, userdebug). `docs/duet-usb.md` warns; the fix is a
  handoff item.

## QEMU test speed (2026-12-06)

The user asked to cut the wait for QEMU tests (about 23 minutes per first boot), and whether an x86\_64 VM with
KVM would help.

**KVM:** no. KVM only accelerates guests of the host's own architecture. Our guest is arm64 (the Duet's code), so
an x86\_64 host would still run it under TCG, and moving would mean re-setting the build host for nothing. This
arm64 host has no `/dev/kvm`. An arm64 host with KVM would run the guest near native speed, but the guest would
then see the host CPU's ARMv8.2+ features, and the ARMv8.0 check would rest on the Duet and `unguarded.sh` alone.
More vCPUs on this Arm VM help directly (MTTCG; dex2oat and dexopt run on all cores).

**Where a cold `GUEST=usb` boot spends its time** (06:15 build, logs from its `GBOS-LOGS`):

| Guest time (s) | What |
| --- | --- |
| 0–13 | kernel, first-stage init, early services |
| 16–34 | vold formats the encrypted userdata (first boot only; 13.5 s of it is the format) |
| 45–386 | odsign → odrefresh compiles the boot image and system\_server jars (`Missing file: /system/framework/arm64/boot.oat`) |
| 393–435 | zygote start, class preload (30 s) |
| 444–496 | PackageManager scans (system scan 45 s) |
| 510–1,268 | first-boot dexopt of every app, filter `verify` (`pm.dexopt.first-boot`) |
| 1,269–1,335 | activity manager ready → boot animation done |

About 1,100 of the 1,335 s are compilation. A finished first boot keeps all of it in `/data`: the boot image under
`/data/misc/apexdata/com.android.art/dalvik-cache`, app vdex/odex in `/data/dalvik-cache`. Hence warm boots.

**Why the system has no boot image:** mica's own `system_a.img` does ship one (`framework/arm64/boot*.art/oat`,
`framework/oat/arm64/services.odex`), but it is Cortex-A55 code with LSE atomics, so `hybrid.sh` drops all
preopt. The guest's ART compiles with `dalvik.vm.isa.arm64.variant=generic`, `features=default`: plain
ARMv8.0. Code compiled under QEMU would therefore run on the Duet as well.

**Warm boots, built (`WARM=1`):**
- `lpmake.py` takes `SUPER_SIZE`, and `build_usb.sh` fixes super at 7 GiB (`SUPER_MB`), so the partitions after
  super keep their offsets.
- mkfs is reproducible: fixed `-U`, `-E hash_seed=` and `E2FSPROGS_FAKE_TIME` for metadata and userdata, and
  `mkfs.fat --invariant`. Checked: two builds from the same parts are byte-identical in vbmeta, super, metadata,
  userdata and gbos\_logs. Only the GPT (random GUIDs) and KERN-A (FIT timestamp) differ, and the guest writes
  neither.
- `rebuild.sh` repacks a partition only when its staged tree's fingerprint changed (`build/parts/<p>.manifest`).
  A full repack takes 93 s; a vendor-only change takes seconds. Before, every build rewrote all 5.7 GB.
- `build/out/usb/state.txt` (the partition table, the metadata and gbos\_logs hashes, and the system, system\_ext
  and product fingerprints) must match the saved boot's copy, or `run_qemu.sh` boots cold and prints the diff.
- **Measured (08:33, Dec 6):** a warm `GUEST=usb` boot of a rebuilt image (new vendor) on the saved first boot
  reaches `boot_completed` at 362 s of guest uptime, against 1,368 s for the cold boot that seeded it.
  `boot_progress_start` 59 s, `system_run` 112 s, `pms_ready` 141 s, `ams_ready` 195 s, `enable_screen` 254 s,
  boot animation stopped 344 s. The clean shutdown before the save took 10 s.
- The tested 06:48 image is archived as `build/out/archive/gbos-duet-usb-20261206-0648.img` (sha256 of the raw
  image `4b7017a0c0853a5c...`). Its saved first boot doesn't fit the new 7 GiB super layout, so a new cold boot
  seeds the warm state.

## GPU: Mesa Panfrost from the kukui port, with a per-boot fallback (2026-12-06)

> **Update (boot 5, Dec 6 09:13):** on the Duet the GPU works ("much smoother", the user). The selector, watchdog,
> `gpu-failed`, `gbos.cfg` and `gpu.txt` described below were **removed for boot 6** (the user's rule: once the new
> feature works, remove the old one). Now `ro.hardware.egl` comes only from the command line: `mesa` on the Duet,
> `angle` under QEMU (`run_qemu.sh`). The catch found on the way: `vendor.sh` step 1 had put `ro.hardware.egl=angle`
> in `vendor/build.prop`, which init loads before any `.rc` runs, so the command line never mattered (boot 5's
> console: `init: Unable to set property 'ro.hardware.egl' ... already set`). Checked in QEMU: the Duet's command
> line gives `ro.hardware.egl=mesa` and SurfaceFlinger loads Mesa (then aborts, "no suitable EGLConfig", as QEMU
> has no Mali); QEMU's gives `angle` and boots. Each boot's `info.txt` names the renderer (`dumpsys
> SurfaceFlinger`'s `GLES:` line). The rest of this section is the history of boot 5's design.

The user asked for GPU support in the next image. QEMU has no Mali, so only the Duet can test it; the design
makes a failed attempt cost nothing but a few seconds of black screen.

**Kernel side (already there):** `DRM_PANFROST=y`, 6.12's `panfrost_drv.c` has `mediatek,mt8183b-mali` (supply
`mali`, power domains core0–2), and the krane DTB's `gpu@13040000` has its clock, three power domains, OPP table
and `mali-supply`. `MTK_SCPSYS_PM_DOMAINS`, `COMMON_CLK_MT8183_MFGCFG`, `REGULATOR_MT6358`, `PM_DEVFREQ` are in.

**Userspace, from the kukui LineageOS port's v7 release** (`lineage-23.2-kukui-20261113o.zip`, sha256
`09422400…`, Apache-2.0; Mesa is MIT). Its disk image's GPT partition 3 is a super whose `vendor` is EROFS
(sha256 `0af521ee…`). Their vendor has Mesa 25.3: `lib64/egl/lib{EGL,GLESv1_CM,GLESv2}_mesa.so`,
`lib64/libgallium_dri.so` (18 MB), `lib64/hw/vulkan.panfrost.so`, plus their own minigbm ("upstream") gralloc.
- **Dependencies:** `libEGL_mesa.so` needs libdrm, liblog, libcutils, libc++, libnativewindow, libsync,
  libhardware, **libui**, libgallium_dri. `libui` isn't LLNDK, but both their vendor and ours ship a vendor copy.
- **symcheck.py** against *our* `vendor/lib64` + the LLNDK libraries only (`system/etc/llndk.libraries.txt`,
  bionic from `system/lib64/bootstrap`), as the sphal namespace sees them: every symbol of all three EGL/GLES
  libraries and libgallium resolves. Our libdrm covers Mesa's needs (no libdrm swap, which would touch minigbm and
  drm\_hwcomposer). The only leftovers are the dynamic linker's own (`ld-android.so`, `__loader_shared_globals`,
  `android_get_exported_namespace`), which exist at runtime.
- **ISA:** `isa_scan.sh` finds LSE atomics (`casal`, `ldaddal`, `swpal`, `casalb`) and `paciasp` (a hint, a NOP on
  ARMv8.0). `unguarded.sh` finds none outside the outline-atomics `cbz w16` guard: safe on the Duet's ARMv8.0
  cores. Their build says `TARGET_ARCH_VARIANT := armv8-a`, `TARGET_CPU_VARIANT := generic`.
- **Gralloc:** Mesa reads buffer layouts through libui's `GraphicBufferMapper` ("Using IMapper %d API"), so through
  whatever mapper the system has: ours is minigbm, allocating dumb buffers on mediatek-drm's `card0` like their
  minigbm "generic". Their fallback paths (gralloc0 CrOS perform, libdrm `gralloc_handle`) are also built in.
- **Their settings** (`init.kukui.rc`, `vendor/build.prop`): `ro.hardware.egl=mesa`, `ro.hardware.vulkan=panfrost`
  with `PAN_I_WANT_A_BROKEN_VULKAN_DRIVER=1`, `debug.renderengine.backend=skiaglthreaded` (compositor on GLES),
  `debug.hwui.renderer=skiagl`, `persist.wm.debug.desktop_use_window_shadows=false` (the shadow pass takes ~24 ms
  on the G72, so a 60 Hz panel runs at ~30 fps), `debug.hwui.gl_prerotation` (needs their HWUI patch: not taken).
  No `ro.opengles.version`.
- **Taken:** only the GLES driver (the four files). Vulkan stays SwiftShader (`pastel`), RenderEngine and HWUI were
  already on GL, drm\_hwcomposer stays on the client backend. Window shadows off when the GPU is on.

**Selection: `persist.graphics.egl`.** frameworks/native `opengl/libs/EGL/Loader.cpp` (main) tries
`persist.graphics.egl` before `ro.hardware.egl` and `ro.board.platform` (our `libEGL.so` has the string). If the
driver named by the first set property fails to load, it does **not** try the next one ("Abort regardless of
whether subsequent properties are set"), finds no `libEGL.so` in `/vendor/lib64/egl`, and aborts with "couldn't
find an OpenGL ES implementation". Nothing clears the property. So the read-only default stays ANGLE
(`ro.hardware.egl=angle` from the command line) and Mesa is only ever the persist override.

**`gbos-gpu` (vendor.sh step 9):**
- `select` runs as `exec_start` in `on post-fs-data`. **Not** in `on load_persist_props_action`, as first built:
  in this init.rc, `post-fs-data` calls `load_persist_props` itself and only *queues* `load_persist_props_action`,
  so that action runs after `boot`. The first QEMU test showed it: `class_start core` (in `on boot`) started
  SurfaceFlinger at 44.6 s with ANGLE, and the selection ran at 66.7 s. Vendor .rc files are parsed after
  init.rc, so a vendor `on post-fs-data` runs after that load and before `zygote-start` (zygote preloads GL) and
  `boot`. It still waits for `ro.persistent_properties.ready`.
  Choice: `androidboot.gbos.gpu` on the command line, else `gpu=` in `GBOS-LOGS/gbos.cfg`, else `auto`. `auto`
  tries Mesa only when a render node is driven by `panfrost` (`/sys/class/drm/renderD*/device/driver`): never
  under QEMU (whose `GUEST=usb` command line also says `target=duet`), nor on a Duet whose Panfrost didn't probe.
  `auto` also respects `gpu-failed` (first line: a hash of `/proc/version`, the script and libgallium), so a new
  image tries again. `on` skips both checks (QEMU tests of the fallback).
- `watch` (only with the GPU): success when SurfaceFlinger's `renderer  :` line names Mali/Panfrost (the line
  under ANGLE reads `ANGLE (Google, Vulkan 1.3.0 (SwiftShader Device ...))`, version `OpenGL ES 3.1 (ANGLE 2.1...)`).
  Fallback when libEGL logs a Mesa `load_driver` error or "couldn't find an OpenGL ES implementation",
  SurfaceFlinger restarts twice, the renderer isn't the Mali, there's no renderer line after 120 s of
  SurfaceFlinger running, or dmesg has 3 panfrost faults/timeouts before success (10 after). Fallback: write
  `gpu-failed`, clear the properties, log to `gpu.txt`, `stop; start` (toolbox: zygote, SurfaceFlinger,
  audioserver; no reboot, which on a Duet means the developer screen and then ChromeOS).
- Neither SurfaceFlinger nor zygote can reboot the device: both have `critical window=${zygote.critical_window.minute:-off}`
  and the property is unset.
- **Blind spot:** a Mali that reports itself and draws nothing (wrong buffer import) passes as success. The escape
  hatch is `gpu=off` in `gbos.cfg`, editable from ChromeOS's Files app.

**GLES version:** `ro.opengles.version` came from `androidboot.opengles.version=196610` (3.2), but ANGLE on
SwiftShader reports ES 3.1 and Panfrost on the G72 does 3.1. `cmdline-duet.txt` now says `196609`.

**QEMU tests of the GPU selection** (image of 08:33; warm `GUEST=usb` boots, so `target=duet`):
- **Default (`auto`):** `gpu.txt`: "no render node driven by panfrost (card0 card0-Virtual-1 renderD128 version):
  CPU rendering", decided at 37 s (zygote started at 59 s). `persist.graphics.egl` empty, ANGLE, no restart;
  `ro.opengles.version=196609`. `boot_completed` at 362 s.
- **Forced (`androidboot.gbos.gpu=on`):** set at 36.8 s. Mesa loaded in SurfaceFlinger (no `load_driver` or
  symbol errors) and then, with no Mali to render on, SurfaceFlinger aborted in
  `SkiaGLRenderEngine::chooseEglConfig`: "no suitable EGLConfig found, giving up". After the second restart the
  watchdog fell back (87.6 s: "SurfaceFlinger restarted 2 times"), wrote `gpu-failed`, cleared the property and
  restarted the framework (91.5 s). `boot_completed` at 421 s, on ANGLE. So the fallback costs about a minute on
  TCG.
- **First version's bug, caught here:** see "select" above (the load_persist_props_action timing).
- **What QEMU can't show:** whether Mesa finds the Panfrost render node next to mediatek-drm's `card0`, whether
  minigbm's dumb buffers import into Panfrost, and how fast it is. Boot 5 on the Duet answers those.
- Image: `gbos-duet-usb.img` sha256 `df328615f6ce776d33385f3a631058d6a29ebeb2bf7023634b45b04e5cda6338`, `.zst`
  `d460ef36e2147b2dbb85b78c8b5083ef2112bc385d0f8f9b5256e97bf675b92f` (2.36 GB), archived in `build/out/archive/`.
  Two builds from the same inputs gave the same image.

## Boot 5 on the Duet: logs lost before the boot folder (2026-12-06)

The user's copy of `GBOS-LOGS` (Files app zip, then a raw `dd` of `sda6`, 36 KB as zstd) after boot 5:
- `README.txt`, `gbos.cfg` and `next-boot.txt` (`2`), all created at 09:13:08 UTC: the clock was right, and the
  logger ran through `echo $((n + 1)) > next-boot.txt`.
- **No boot folder:** the root directory's entries after `next-boot.txt` are the user's zip (`Archive.zip`, deleted,
  renamed to `gbos-logs-1.zip`, cluster 7). No deleted entry for a boot folder either, and no log text anywhere in
  the 1 GiB (`Linux version`, `boot 1, started`: none). Cluster 7, the first free one after `next-boot.txt`'s 6,
  went to the zip. So `mkdir` never succeeded: the script failed or died right there.
- The console photos (level ≤ 3 from 5.77 s) show no I/O, SCSI or FAT errors in that window, and no oops.
  `fsck.vfat -n`: only the dirty bit (Android restarted without unmounting).
- Ruled out: a tmpfs over `/mnt` (first-stage init mounts it; nothing later does), vold (its fstab only manages
  `vdf`), the logger's own pruning (needs more than 1 or 8 folders).
- Cause still unknown. Boot 6's logger reports each step at level 3 (panel, pstore console record), retries `mkdir`,
  and init starts it again at post-fs-data and boot completed if it died (`stdio_to_kmsg` for its errors).
  Tested in QEMU by killing it: init logs `Service 'gbos-logsave' (pid N) received SIGKILL`, the new start logs
  `start 2 ... the previous start died after: logging to ...` and writes a new folder that says so.
  `CONFIG_DETECT_HUNG_TASK=y` (120 s) would print a hang's stack at level 3.

## Wi-Fi never connected; WPA3 settings for boot 6 (2026-12-06)

- **Status corrected:** the user has never connected to a network from Googlebook OS. Boot 4's "Wi-Fi works" was the
  network list. Boot 5: password entered, the network stayed "Saved" with no error. Scanning works, so the
  driver (`ath10k_sdio`, QCA6174 over SDIO), `wlan0` and `wpa_supplicant` are up.
- **The network:** WPA3-Personal (SAE), 2.4 and 5 GHz under one name. ChromeOS on the same Duet connects to it.
- **Our supplicant** is the emulator vendor's: `wpa_supplicant v2.12-devel`, started by `init.ranchu.rc` as
  `-Dnl80211 -iwlan0 -c/vendor/etc/wifi/wpa_supplicant.conf -g@android:wpa_wlan0`, with a 3-line config
  (`disable_scan_offload=1`, `wowlan_triggers=any`, `ap_scan=1`). The kukui port, which connects on this chip,
  runs it with `-O/data/vendor/wifi/wpa/sockets -dd` and a config with `pmf=1`, `sae_pwe=2`, `oce=1`,
  `rsn_overriding=1`, `p2p_disabled=1` and more; it has no vendor Wi-Fi HAL, while ours keeps the emulator's
  (`android.hardware.wifi-service`, declared in VINTF, so it stays).
- **Boot 6 adds only `sae_pwe=2` and `pmf=1`:** SAE by hunting-and-pecking or hash-to-element (some WPA3 APs accept
  only H2E; the default, 0, is H&P only), and management frame protection when offered (WPA3 networks get it
  required per network from the framework). Not the rest of kukui's config: a key this binary didn't parse
  would stop the supplicant, scanning included.
- **Kernel side is ready:** `CRYPTO_CMAC`, `CCM`, `GCM`, `AES` built in (mac80211's BIP and CCMP need them; a module
  couldn't be auto-loaded, `MODPROBE_PATH` aside), `regulatory.db` + `.p7s` in `/vendor/firmware`.
- **If boot 6 still fails:** `wifi-dumpsys.txt` shows whether the framework thinks SAE is supported, and the
  verbose logcat shows whether an SAE exchange even starts. A WPA2 phone hotspot is the control.

## Boot 6 on the Duet: Wi-Fi works; the logs vanish again (2026-12-06)

- **Wi-Fi connects** to the user's WPA3 network after adding `sae_pwe=2` and `pmf=1` (previous section).
- **The logs:** `duet-logs.sh` after the Restart caught pstore's console record for the whole session (104 KB, level
  ≤ 3 after early-init, so it includes the logger's new level-3 steps):
  `8.909 gbos-logsave: mounted /dev/block/sda6`, `8.960 boot 1 (next-boot.txt now 2)`,
  `9.023 logging to /mnt/gbos_logs/boot-00001_20261206-104712`. No I/O, SCSI, FAT or USB errors in 486 s. The
  Restart (`userrequested`) unmounted `/data` (dm-5) and `/metadata` (sda4), then `sync()`; the FAT isn't in
  init's unmount list (mounted by the logger at `on init`), but `sync()` writes every superblock and block device.
  ChromeOS then showed `GBOS-LOGS` **empty** (`ls -a`: only `.` and `..`), not even `README.txt`, whereas boot 5
  at least kept the first three files.
- The stick: 128 GB (250069679 sectors), `No Caching mode page found` / `Assuming drive cache: write through`, so
  the kernel never sends it SYNCHRONIZE CACHE, not even at shutdown. ChromeOS auto-mounts both `GBOS-LOGS` and
  Android's `metadata` (ext4) partition from it.
- Next: raw copies of `sda6` (is the log text on the medium at all?) and `sda4` (do Android's ext4 writes survive?).
  If no Android write survives, the stick (or its power during the Duet's reboot) is the suspect; if only the FAT's
  do, the logger or the FAT.
- Also seen: setup asks to update and the check says up to date (no update path; COMPAT #22); Privacy policy and
  Terms (web pages) make the screen flicker (COMPAT #25), with nothing on the console.

### Boot 6's partitions, copied raw from ChromeOS afterwards (2026-12-06)

- **`gbos_logs` (sda6) is the image as built, byte for byte, but for one byte:** FSInfo's next-free hint, 2 → 3
  (offset 0x3EC). That is Android's `fsck_msdos -p -f` at mount time (BSD fsck rewrites a hint that points at a
  used cluster, here the root directory's). fsck writes the raw device and closes it, which flushes. Nothing
  from the mounted FAT is there: not the dirty bit Linux sets synchronously at mount (boot 5's copy had it), not
  `README.txt` or `next-boot.txt`, no deleted entries, no log text anywhere in the 1 GiB.
- **`metadata` (sda4, ext4, Android's `/metadata`) kept Android's writes:** `aconfig`, `apex`, `vold` (10:47:12–13,
  this boot) and `bootstat` at 10:55:03, six seconds before the reboot. Mount count 2 (Android, then ChromeOS).
- **Same partition table on both sides:** the console's `sda: sda1 … sda6` and ChromeOS's `cgpt show` agree with the
  image (sda6 at 27262976). The kernel warns that the backup GPT isn't at the disk's end; depthcharge's vboot
  then rewrote it there at the USB boot (cgpt: Sec GPT at 250069646). Harmless: the primary table is unchanged.
- **No kernel complaint all session:** no I/O, SCSI, FAT, USB reset or hung-task line at level ≤ 3, and init's
  final `sync()` took 2 ms (nothing left dirty). The stick: "Generic External 1.14", 128 GB, usb-storage (not
  UAS) behind the hub, no caching mode page, so Linux never sends it a cache flush.
- **Why QEMU didn't catch it:** QEMU's disk is virtio-scsi `scsi-hd`, not usb-storage; there the logs did reach the
  disk image (read from the overlay after killing QEMU).
- **Ruled out:** a fake-capacity stick that wraps (dd's 14 GiB read back fine: Android boots from 0–7 GiB, and
  sda6 reads as written); a rewrite from the image (there was no flash between the boot and the copy, firmware
  event log); ChromeOS's own mounts (the log script mounts read-only; cros-disks doesn't restore old data);
  vold (it only manages QEMU's `vdf`).
- **Not explained:** why FAT writes vanish and ext4 writes don't, on the same stick in the same session. Candidates:
  something specific to the FAT mount, or the stick losing writes in that region (13–14 GiB) or of that pattern.
- **Boot 7's answer:** `GBOS-LOGS` becomes ext4 (what survived), a small copy of each boot goes to `/metadata`
  (the control), and the logger probes the stick: write, `sync`, drop the page cache, read back, at mount, boot
  completed, every 10 min and at shutdown, reported at level 3 (pstore) and in `probes.txt`. ext4 survives: FAT
  was the problem. Only the `/metadata` copy survives: the region or the stick. Probes "ok" but files gone
  afterwards: the stick loses data at the reboot (then try cache flushes, `cache_type`).

## Setup's update loop (boot 6, COMPAT #26)

- **What the user saw on the Duet:** once Wi-Fi connected, setup said an update was available, with no skip.
  "Get updates" opened the updater, which said the system was up to date; back in setup, the same screen.
- **Who asks:** Google's phone setup wizard (`com.google.android.setupwizard`, product), which the desktop wizard
  (`com.google.android.desktop.setupwizard`, system_ext) runs its flows through. Its manifest has
  `update.OtaUpdateCheck` and `update.OtaUpdateActivity` (actions `OTA_UPDATE_CHECK`, `OTA_UPDATE`). Its strings
  log "Check required OTA: needed=", "Not required ota, set secondary button" (an optional update gets a skip
  button; the user had none, so this one is *required*) and "Skip checkin since NETWORK_SKIPPED be set".
- **Why it's required:** the device presents itself as `Dell/mica/mica:17/CL3B.260622.273.R1/16471258:user/
  release-keys` (`ro.build.fingerprint`, from the mica product partition; the system partition is
  `desktop_generic` `CLE3.260929.004` userdebug). To Google's checkin that is a real Googlebook on its June
  factory build, and factory builds must update during setup (as on Pixels). The updater finds nothing it can
  install on this device, so the loop never ends. Nothing here may install that update anyway: it would replace
  Dell's partitions on a Duet.
- **QEMU:** a warm boot reaches setup with Ethernet and real internet; setup requests the checkin as soon as the
  network validates ("[jsb] Requesting checkin"). Under TCG the guest runs at load 60 and setup ANRs and restarts
  before the update step, so the screen itself wasn't reproduced.
- **Fix (boot 7):** mica's product `build.prop` sets `ro.setupwizard.require_network=any`, which removes setup's
  "Skip" at the network step. `graft.sh` now deletes that line (product loads last, so vendor can't override it).
  Offline, setup skips the checkin and the update check; Wi-Fi and the Google account come after setup, in
  Settings. Not chosen: a different fingerprint (Google sign-in and Play certification key on it), disabling the
  setup wizard's update activities (its script engine's reaction is unknown), `ro.setupwizard.mode` (semantics
  unknown in this version).
- `sed -i` on the staged `build.prop` dropped its SELinux label (the host has no SELinux) and its timestamp:
  `graft.sh` sets both back (`system_file`, mica's mtime; mode 0600 as in mica).

### Boot 7's logger under QEMU (`GUEST=usb`, 2026-12-06)

- **Cold boot** (12:00, image of 11:58): `GBOS-LOGS` mounted as ext4 at 18.6 s, `boot-00001` at 21 s; probes "ok"
  at start (35 s), every 10 min, and at boot completed (1,388 s) on both partitions; the `/metadata` copy came to
  1.25 MB (kernel log 314 KB, logcat warnings 4 × 256 KB). After `qemu_stop.sh`, both partitions copied out of the
  overlay held everything up to the shutdown (kernel log to 1,462 s; "stopping at 1463.52 s" in `steps.txt`).
- **Shutdown:** init SIGKILLs a service still running 3 s after its SIGTERM ("service 'gbos-logsave' is still
  running 3000ms after stopped"). With the kernel-log snapshot first and `drop_caches=3`, no shutdown probe
  finished; with the probes first and `drop_caches=1` (page cache only, all the probe needs), the `GBOS-LOGS` probe
  finished at 2.6 s under TCG. The `/metadata` one still didn't, under TCG; the Duet is several times faster.
- **Warm boot** (12:28, image of 12:27): `boot-00002`, `next-boot.txt` 3, boot 1's steps and probes kept in
  `/metadata/gbos-logs.prev`.
- `getprop ro.setupwizard.require_network` is empty. Setup's network step itself isn't testable here: QEMU's
  Ethernet is always up, and setup barely runs under TCG.
- **Final image** (12:42): the `/metadata` logcat copy also keeps setup's and GmsCore checkin's info lines
  (`SetupWizard`, `DesktopSetupWizard`, `PixelSetupWizard`, `Checkin`), since setup's decisions are logged at
  info (warm boot: 51 such lines by boot completed; the copy 1.28 MB). `duet-logs.sh` tested as root on the
  build host against the QEMU partitions on loop devices (`blkid -L` finds them as on the Duet): it collected the
  boot folder and the copy; with an empty ext4 GBOS-LOGS, it kept a raw copy. That test found a bug (the copy loop
  reused the output folder's variable, so the folder stayed root-owned), fixed before the boot.

## Boot 7 on the Duet: setup finishes; SystemUI crash-loops once online (Dec 6)

The user's report: setup reached the desktop with Wi-Fi skipped. HDMI works. No USB keyboard to hand. After Wi-Fi was
switched on (after setup), the UI kept crashing and redrawing, "worse" than boot 6's flicker, ending on a black
screen. They suspect boot 6's flicker had the same cause: it came with turning Wi-Fi on, not with the web pages.
Logs: `build/duet-logs/boot7/` (git-ignored; holds SSIDs, BSSIDs and MACs).

**Logs survive on ext4 (COMPAT #24 fixed).** `GBOS-LOGS` (now ext4) kept the whole boot folder: `kernel.txt`
(1.25 MB, boot to shutdown), nine 8 MiB logcat files, props. Every probe was "ok" on both partitions: start, boot
completed, the 10-minute one and shutdown. The FAT32 loss of boots 5 and 6 is gone with FAT32; its cause stays
unknown.

**Timeline (kernel uptime):** boot completed at 248 s; Wi-Fi authenticated at 670 s; the first app restarts in the
(rate-limited) audit log at ~840 s, none between 250 s and 840 s; Restart at 957 s.

**The crash.** SystemUI died with SIGILL (`ILL_ILLOPC`) on its `SysUiBg` thread every ~2.5 s, 12 times in the 28 s
of logcat that survived:
- Frame #00: `SystemUITitan.apk!libtensorflowlite_jni.so`, `Java_org_tensorflow_lite_NativeInterpreterWrapper_createInterpreter`
  + 0x3c: `ldaprb w8, [x8]`, a load-acquire from FEAT_LRCPC (ARMv8.3; the A55 has it, the A73/A53 don't).
- Callers: `BackGestureTfClassifierProviderGoogle.loadModel` ← `EdgeBackGestureHandler.updateMLModelState`: the
  back gesture's on-device model (`assets/backgesture.tflite`), loaded on a background thread at SystemUI start.
- `updateMLModelState` (dexdump) loads it only if all three hold: gesture handling is enabled (gesture
  navigation, a touchscreen, setup done), a SystemUI resource bool, and DeviceConfig
  `systemui/use_back_gesture_ml_model` (default false). Google's servers set that flag through Play services once
  the device is online: hence "after Wi-Fi", ~3 min after connecting.
- QEMU never met the first or third condition: no flag sync, setup not finished in the warm snapshot, and QEMU 6.2's
  virtio tablet has no `BTN_TOUCH`, so Android classes it as a keyboard. Setting the flag by hand, restarting
  SystemUI, and even finishing setup didn't bring the handler up there.
- DeviceConfig persists the flag on the stick's data partition (a full write of the next image wipes it).
- The Nov 1 notes had flagged this library ("only TFLite in SystemUITitan has 164 hits - check dispatch"). It was
  never followed up; the scans after it covered standalone ELFs and HALs, not libraries inside APKs.

**Mica's TFLite** is 2.11.0, built for ARMv8.2: 164 unguarded instructions (`unguarded.sh`): 93 `ldapr`, which
could become `ldar` in place, and 71 LSE atomics (`cas`, `ldadd`, `ldset`, `swp`), which can't. So no in-place patch.

**The fix: the same version from Maven Central.** `org.tensorflow:tensorflow-lite:2.11.0` (Apache-2.0, sha1 checked
against Maven's, sha256 `8602e9f3…52d9ca`) ships an arm64 library built for plain armv8-a:
- 0 unguarded instructions; version string 2.11.0; same soname and dependencies (libc, libm, libdl, liblog).
- The same 56 `Java_` exports. SystemUI's dex declares 30 native methods (R8 dropped the rest); all 30 match the
  Maven classes' descriptors (a small dex reader and class-file reader, then `comm`), e.g. `createInterpreter
  (JJIZLjava/util/List;)J`. `TensorFlowLite.nativeDoNothing()V` lives in the separate api package; the export exists.
- Callbacks into Java (class and method strings): Maven's adds only `java/lang/NullPointerException`. Mica's build
  also looked up `ActivityThread`, `PackageManager` and package info, apparently for Google telemetry.
- Rejected: Dell's Desktop Recorder bundles TFLite 2.22.0 (clean, same 56 names), but its `createInterpreter`
  gained a boolean (`(JJIZZLjava/util/List;)J`): arguments would land in the wrong registers.

**Tested under QEMU (TCG `cortex-a72`, ARMv8.0).** A 40-line Java program (`scripts/tflite_check/`) (`javac --release 8`, then `dx`), run with
`app_process` and `SystemUITitan.apk` on the classpath, so it uses SystemUI's own TFLite Java classes. It loads a
library, maps `backgesture.tflite`, and calls `Interpreter(ByteBuffer)` and `runForMultipleInputsOutputs` with five
`long[1]` inputs, as `EdgeBackGestureHandler` does:
- mica's library: "Illegal instruction", exit 132: the Duet's crash, reproduced.
- Maven's: XNNPACK delegate created; a swipe 5 px from the left edge scores 0.994, one far from the right edge
  0.0003; "TFLITE OK".

`graft.sh` swaps the library into `SystemUITitan.apk` after the re-sign pass: the entry is removed and re-added
stored (it's mapped straight from the APK), `zipalign -p 4`, signed with the platform key. Then it checks that
the library in the APK is byte-identical, the alignment and the signature. `sources.sh` downloads the AAR.

**Second problem: a log flood.** The emulator's `MultiDisplayProvider` retried its goldfish pipe ("failed to open
multiDisplay pipe, retry" / "Error opening multidisplay pipe -104") with no pause: 670,000 lines in 28 s. The
9 × 8 MiB logcat rotation therefore held only the last 28 s, and the `/metadata` copy (warnings and up) only the last
0.4 s. It's emulator-only (extra displays driven from the emulator's host) and a busy core besides; `graft.sh`
removes it. Whether it ran all along or started with the HDMI monitor isn't in the logs.

**Every native library in the image, scanned** (`scripts/apk_isa_scan.sh`, new): 1,068 libraries inside 255 APKs
plus 828 standalone `.so` files under the staged system, system_ext and product. 27 have unguarded LSE/LDAPR hits
(`unguarded.sh`). Hits with undecodable words within 3 instructions are data in `.text`, not code
(`scripts/isa_realhits.sh`; e.g. libjxl's 19 sit between `.inst … undefined` words). By real hits:
- **SystemUITitan `libtensorflowlite_jni.so`: 164 real.** Fixed as above.
- **WallpaperEffect `libdexmakerjvmtiagent.so` (36) and `libstaticjvmtiagent.so` (35): real, but never loaded.**
  Mockito's JVMTI agents for tests, packaged by mistake; the app's dex only loads `filament-jni` and
  `filament-texture-utils-jni`, and nothing calls `attachJvmtiAgent`.
- **The other 24, all 0 real:** Chrome and WebView (2 each), the cronet copies in Recorder, Play Store, GMS, Messages,
  TalkBack, TTS and Device Intelligence (Recorder's 34 hits include one `ldapurb` between undecodable words), Desktop
  Recorder's `libnouns_extractor_jni`/`libtags_extractor_jni` (32, 30), Drive, Photos, Satin, Flutter, and
  system's `libjxl`, `libcrypto`, `libinputflinger`, `libdng_sdk`.

So SystemUI's TFLite was the one library that could SIGILL on the Duet. Apps updated or downloaded from Play target
every arm64 device, so they're built for ARMv8.0. Rerun the scan whenever mica's (or another Googlebook's) apps
change: QEMU only reaches the code paths it happens to run.

### Boot 8's image under QEMU (Dec 6 15:27 image, cold boot)

- **The shipped APK** (from `build/parts/system_ext.img`): its `libtensorflowlite_jni.so` is byte-identical to
  Maven's, 0 unguarded instructions, stored, `zipalign -c -p 4` clean, signed with the AOSP platform key.
- **Loaded as SystemUI loads it:** `System.load("…/SystemUITitan.apk!/lib/arm64-v8a/…")` from a plain class loader
  is refused (its linker namespace `clns-1` only permits `/data` and `/mnt/expand`). The test therefore builds a
  `PathClassLoader(apk, apk + "!/lib/arm64-v8a")`, so TFLite's own `System.loadLibrary` maps the library straight
  out of the installed APK. Result: XNNPACK delegate, scores 0.994 / 0.0003 / 0.993, "TFLITE OK".
- **The rest:** desktop up at 1,321 s of guest uptime; no SIGILL; MultiDisplayProvider gone; `boot-00001` without
  probes or `/metadata/gbos-logs`; the logger stopped cleanly at shutdown (no 3 s kill). `duet-logs.sh` as root,
  with the snapshot attached by `qemu-nbd -r` (so `blkid -L GBOS-LOGS` finds `nbd0p6`, a real partition), mounted
  it read-only, copied the folder and unmounted. (A first try found a stale FAT32 `GBOS-LOGS` loop device from an
  earlier session, and udev's by-label link kept pointing at it after `losetup -d` until `udevadm trigger`.)
- **One SystemUI restart:** an ANR, KeyguardService taking 71 s to start at load 35 on the first boot. Under QEMU
  SystemUI never loads TFLite (the flag is unset), so this is emulation load, as on earlier cold boots.
- Saved as the new warm snapshot.

## Setup offered a fingerprint: the emulator's hardware list (Dec 6, COMPAT #27)

The user, after boot 7: setup asked to set up a fingerprint, and the Duet has no reader. `pm list features` under
QEMU (boot 8 image) showed what Android believed in, from the emulator's vendor (`handheld_core_hardware.xml`, single
feature files, vendor APEXes): `fingerprint`; 11 camera features with 3 camera devices (the emulated camera HAL,
`camera.provider@2.7-service-google` plus ranchu's, renders a synthetic scene from `emu_camera_*.json`); `uwb`,
`thread_network`, `context_hub` (simulation APEXes); a vibrator (`vibratorIds = [1]`, the emulator's vibrator APEX);
and compass, barometer, ambient temperature, humidity and proximity sensors. `vendor.sh` step 3 had already removed
the fingerprint HAL's service and VINTF entry, but not its feature file, and the feature alone keeps
FingerprintService running (with no sensor). The desktop setup wizard's dex never mentions fingerprint: the step comes
from the screen-lock setup in Settings, which offers fingerprint when the service exists.

Fix (`vendor.sh` step 3b): delete the simulations (fingerprint and camera services, camera configs, the UWB, Thread,
context hub and vibrator APEXes, their feature files) and add `gbos-duet-hardware.xml`, which marks every missing
feature `unavailable-feature` (SystemConfig drops those last, whichever file declared them). Kept: accelerometer,
gyroscope and light, which the Duet has behind its EC (no sensors HAL yet). Warm boot of the 16:31 image: the
feature list is exactly the Duet's; `Number of camera devices: 0`; `vibratorIds = []`; `cmd fingerprint`: "Can't
find service". No new crashes (only the known Bluetooth HAL abort).

gbos86 enables hardware paths only when it detects the device (its fingerprint HAL only for USB 27c6:6384). The
Duet is one fixed device, so a static list is the equivalent; detection at boot would only matter for removable
hardware (USB webcams, USB fingerprint readers), whose features Android reads from read-only partitions at boot.

## Boot 8 on the Duet: stable online; Chrome, brightness and Bluetooth broken (Dec 6–7)

The user flashed the 15:27 "boot8" image (not 8b). One session of ~8 h, all of it in the logs (6 of 9 logcat
slots; `build/duet-logs/boot8/gbos-logs-20261207-004710`). The clock jumps from 16:xx UTC to 00:xx once the
network time arrives; it's one boot.

- **#25 fixed.** SystemUI (one pid all session) loaded the Maven TFLite from inside its APK
  (`nativeloader: Load /system_ext/priv-app/SystemUITitan/SystemUITitan.apk!/lib/arm64-v8a/libtensorflowlite_jni.so`)
  while online, and never crashed. The back swipe works (the user). DesktopRecorder loaded its own TFLite too (no
  real hits in the ISA scan) without a crash.
- **Chrome (#28).** The user: pages and the tab strip flicker and never show; the new tab page and the address bar
  are fine (both are Android views; page content and the tab strip come from Chrome's GPU process). The GPU process
  (`privileged_process*`) crashed 14 times in 40 s. Its log: Chrome's own ANGLE (`2.1.27954`, not the system's) on
  `Vulkan 1.3.0 (SwiftShader Device (LLVM 16.0.0))`, then SwiftShader `UNSUPPORTED: exportInfo->handleTypes
  0x00000010 (supports 0x00000001)` (0x10 = SYNC_FD) and `[FATAL:base/files/scoped_file.cc:45] Check failed: . :
  Bad file descriptor (9)` (SIGTRAP); later restarts died on a null pointer at the same place. SwiftShader was the
  QEMU-era Vulkan (`vulkan.pastel.so`, for ANGLE when there was no GPU); `ro.hardware.vulkan=pastel` sat in
  `vendor/build.prop`, so the Duet offered it to apps even after Mesa took over GLES. Fix: the Duet has no Vulkan.
  `libvulkan.so` reads only `ro.hardware.vulkan`, `ro.board.platform` (empty here) and `ro.vulkan.apex`, so an empty
  `ro.hardware.vulkan` means no driver (the emulator's `vulkan.ranchu.so` is never considered). QEMU keeps pastel
  through its own command line, since its ANGLE needs it. Under QEMU, Chrome uses the system ANGLE as its GL (the
  system EGL is ANGLE there) and showed no GPU crash, so QEMU can't confirm the Duet fix.
  PanVK on the Mali-G72 is no alternative for now: Mesa refuses Bifrost v6 unless
  `PAN_I_WANT_A_BROKEN_VULKAN_DRIVER=1` and reports Vulkan 1.0 (the kukui port's `docs/vulkan.md`, which also needed
  Mesa patches for Geekbench). ANGLE needs Vulkan 1.1.
- **Brightness (#10).** drm\_hwcomposer found the panel's backlight ("Associated backlight backlight_lcd0 with
  display 0") and ran the slider, but every write failed: `Failed to set brightness to N at
  /sys/class/backlight/backlight_lcd0/brightness (13)` (EACCES; SELinux is permissive, so it's the file mode).
  The HWC3 frontend returns the error with the frame's commands, so SurfaceFlinger's `presentOrValidate` failed
  (`BAD_PARAMETER`) and the frame was lost: the black flash. All 104 such failures came with brightness commands.
  The composer service (Cuttlefish's APEX, `hwc3-drm.apex.rc`) runs as `system`, group `graphics`; `gbos.rc` now
  hands it the files at early-boot, as the kukui port's `init.kukui.rc` does.
- **Bluetooth (#5).** Not one HCI line in the kernel log: no controller. Two reasons:
  1. The modules (`hci_uart` and its dependencies) were never loaded.
  2. The Bluetooth chip sits on UART1 (`serial@11003000`, `qcom,qca6174-bt` serdev child), and both UARTs failed:
     `mt6577-uart 11002000.serial: probe with driver mt6577-uart failed with error -22`. There is no "Serial:
     8250/16550 driver" line: GKI sets `SERIAL_8250_RUNTIME_UARTS=0`, `serial8250_init()` returns -ENODEV when
     `nr_uarts` is 0, the 8250 uart driver is never registered (`drv->nr` = 0), and `uart_add_one_port()` refuses
     every port with -EINVAL. `8250.nr_uarts=4` on the command line fixes it (QEMU: "4 ports"; ports are
     registered past the initial count as needed). ttyS0 becomes the AP debug UART, where userdebug init runs its
     console shell: reachable only with a SuzyQ cable.

  The emulator's HAL (`android.hardware.bluetooth-service.default`, AOSP's `net_bluetooth_mgmt`) opens
  `/dev/rfkill` to unblock, asks the mgmt socket for `MGMT_OP_READ_INDEX_LIST` and waits for `MGMT_EV_INDEX_ADDED`,
  then binds the HCI user channel. Without `AF_BLUETOOTH` its socket was -1, and `FD_SET(-1)` aborted it (FORTIFY);
  the stack then aborted on `initializationComplete`. With the modules (QEMU), it opens rfkill and logs "waiting
  for hci interface 0".

  **Open risk, the address.** READ_INDEX_LIST lists only configured controllers. `btqca` compares the chip's
  address after the NVM download with the NVM file's default; if they match, it sets
  `HCI_QUIRK_USE_BDADDR_PROPERTY` and needs `local-bd-address` in the device tree, or the controller stays
  unconfigured and the HAL never sees it. linux-firmware's `nvm_00440302_i2s_eu.bin` carries a nonzero default.
  The upstream krane DTS has no `bluetooth0` alias for the bootloader to fill an address through. The kukui
  LineageOS port runs Bluetooth HID on krane with the same NVM and the same HAL design and no address handling,
  so the module most likely reports its own (OTP) address. Boot 9's logs decide it: `info.txt` (controllers,
  device-tree address present or not), the kernel's "QCA setup on UART is completed", and the HAL's "hci interface 0
  found/ready" or "not found". If it's unconfigured, a small mgmt tool can set the address
  (`MGMT_OP_SET_PUBLIC_ADDRESS`) from the VPD; `duet-logs.sh` now records which VPD keys ChromeOS has.
  Also from the kukui port: QCA6174A answers the APCF vendor query (LE_ADV_FILTER) with a truncated opcode and the
  stack aborts; `bluetooth.le.disable_apcf_extended_features=1` avoids it (also in trogdor's LineageOS).
- **`bt_vhci_forwarder`** ran on the Duet: the emulator's bridge between `/dev/vhci` and the host's virtual
  controller. Removed (with `hci_vhci` loaded it would add a fake controller).
- **Dell's apps** (#29): repair mode (`BootCompletedReceiver`), Tips and Task Manager crashed on "Failed to bind to
  vendor.google.desktop.serviceability.VendorServiceabilityService".
- **`drmhwc: could not create drm fb -22`** (126, at app launches): MT8183's DRM keeps the 64×64 minimum
  framebuffer size, and the status bar is 42 px wide in panel orientation (the kukui port's
  `mtk-drm-mt8183-min-fb-size.patch`, which sets 1×1). With the `client` backend nothing goes on a plane anyway.
- **A kernel oops from a test command (QEMU):** `find /` in a root adb shell crashed our kernel in
  `proc_map_files_readdir` → `down_read_killable` (null `mmap_lock`, a process exiting during the walk), and QEMU
  rebooted. Not seen on the Duet; nothing there walks `/proc/*/map_files`. Test scripts must not run `find /`.
- **`find /proc/device-tree` finds nothing:** it's a symlink to `/sys/firmware/devicetree/base`, and `find` doesn't
  follow a symlink given as the start (no `-H`/`-L`). Device-tree probes use the real path.
- **adb was open over Wi-Fi on the Duet (found Dec 7 in boot 8's logs).** COMPAT #1 said "closed since boot 6";
  it wasn't. adbd logged "listening on tcp:5555" (and vsock:5555) and registered an `_adb._tcp` mDNS service once
  Wi-Fi came up, with `ro.adb.secure=0` and `ro.debuggable=1`: anyone on the same network got a root shell, and
  the Duet advertised itself. The `androidboot.gbos.adbtcp=1` gate in `gbos.rc` worked (`service.adb.tcp.port` was
  unset, and `gbos-net` never started: no `init.svc.gbos-net`), but it doesn't matter:
  - adbd starts because `sys.usb.config=adb` (`persist.sys.usb.config=adb`, the emulator's default), and the
    emulator's `ranchu-adb-start` (`init.adb-start.ranchu.sh`, at boot completed) sets `adb_enabled=1`.
  - With no USB gadget (`ro.adb.has_usb=0`, `sys.usb.configfs=0`: the Duet's port is host-only) and no TCP port
    property, adbd's own fallback listens on the default tcp:5555 (AOSP `adbd main`: `!is_usb` → default port).
    Gating the property can't stop that; adbd's start or its listen addresses must be changed.
  - Fix for boot 10, gated on `ro.boot.gbos.adbtcp` (not `target`: `GUEST=usb` QEMU boots with `target=duet` and
    needs adb on 127.0.0.1:5555 as its fallback shell). Boots 6–9 all have it; until boot 10 the user keeps
    Googlebook to the home network.

## Boot 10 prepared: adb off the network, stick updates that keep data, speaker and mic (Dec 7)

Built and QEMU-tested before boot 9's results (the user was away). Candidate image archived as
`build/out/archive/gbos-duet-usb-20261207-boot10rc.img.zst` (sha256 in COMPAT.md, "Boot 10").

- **adb.** Cause in "Boot 8 on the Duet" above. adbd 371899999 reads `service.adb.listen_addrs` (checked in the
  binary from the APEX); a non-empty value replaces both `service.adb.tcp.port` and the no-USB fallback to tcp:5555.
  `gbos.rc` sets it to `vsock:5555` in early-init and to `tcp:5555,vsock:5555` with `androidboot.gbos.adbtcp=1`;
  at zygote-start (after `load_persist_props`, before AdbService reads it) `persist.sys.usb.config` becomes `none`,
  or `adb` with adbtcp. `init.ranchu.rc`'s `ranchu-adb-start` (sets `adb_enabled=1` at boot completed) runs only
  with adbtcp. Not chosen: a local abstract socket (any app could connect and get root with no keys) and vsock as
  the only measure (the kernel has `VSOCKETS_LOOPBACK`). QEMU with `ADBTCP=0` (new in `run_qemu.sh`): adbd stopped,
  usb config `none`, `adb_enabled` 0, no TCP listener in `/proc/net/tcp{,6}`, host `adb connect` fails. With
  adbtcp: adbd running on `tcp:5555,vsock:5555`, adb works.
- **Stick updates that keep data** (`scripts/duet-update.sh`). Partitions 1–3 (KERN-A, vbmeta, super) are
  contiguous, 1 MiB to 7234 MiB; metadata, userdata and gbos\_logs follow. Every image since boot 7 has a
  byte-identical GPT (checked on the archived boot 7, 8, 8b, 9 images; boot 5/6b and the 06:48 build differ). The
  script reads the image's GPT from the `.zst`, compares the stick's entries (type, GUID, first/last sector, name;
  not the attributes, where depthcharge keeps KERN-A's tries), streams the region once to hash it, once to write it,
  and reads it back. Only coreutils, zstd and lsblk: ChromeOS has them.
  - Why the fingerprint tag (`rebuild.sh`): `PackagePartitions.FINGERPRINT`, the digest of every partition's
    `ro.<p>.build.fingerprint`, names the package parser cache directory and decides an upgrade boot. Ours stayed the
    emulator's and Dell's whatever we changed, and within a cache the check is the APK's mtime (`st_mtime <` the
    cache file's): mica APKs we don't touch keep 2009-01-01 mtimes. Vendor's (and odm's) fingerprint incremental now
    ends in `.g` + 8 hex digits of a hash of the system, system\_ext and product manifests.
  - QEMU test: the saved first boot, rebased onto the archived boot 9 image (`qemu-img rebase -u`), booted, got three
    markers (`/data/media/0/Download/gbos-marker.txt`, a global setting, a persist property), shut down cleanly.
    `duet-update.sh` over qemu-nbd wrote boot 10 (2 min, read back OK). Post-update boot without adbtcp:
    `boot_completed` at 368 s, all three markers, package cache directory `a589831f…` replaced by `bb00dcf7…`, 279
    packages. One SystemUI ANR (SelectionToolbar service, 62 s) under the post-update TCG load, killed and restarted;
    no new tombstone. Saved as the warm snapshot.
  - On raw images: the result equals boot 10 up to the end of super and boot 9 after it (`cmp`). The 06:48 image
    (old layout) is refused at partition 1; a loop device without `GBOS_UPDATE_ANY_DISK=1` is refused as non-USB.
- **Speaker and mic** (`gbos-audio.sh`). The emulator HAL (v7.1 ranchu) hard-codes card 0, device 0 for the
  speaker and the built-in mic (no property or address in its strings). The Duet's FE order (machine driver):
  0 Playback\_1/DL1, 1 DL2, 2 DL3, 3 Capture\_1/UL1, 4 UL2, 5 Capture\_3/UL3, 6 UL\_MONO\_1, 7 HDMI, 8 VOW. UL3 is
  memif VUL2, which has a mono bit (`VUL2_DATA_SFT`) and 1–2 channels, so the HAL's 16 kHz mono capture fits.
  Control names checked in the kernel source: `I2S3_CH1 DL1_CH1` (mt8183-dai-i2s.c), `UL3_CH1 ADDA_UL_CH1`
  (mt8183-afe-pcm.c), `MTKAIF_DMIC` Off/On (mt8183-dai-adda.c), `Mic Type Mux` Idle/ACC/DMIC/… (mt6358.c). The
  kukui LineageOS port uses AOSP's example AIDL HAL (also card 0, device 0) and sets no routes in its vendor.
  tinymix here is the old syntax (`tinymix -D 0 '<name>' <value>`).
- **Sensors** (added to the candidate as rc2). The emulator's multihal (AIDL v3) loads the sub-HALs in
  `/vendor/etc/sensors/hals.conf`; ranchu's needs the emulator host, so step 3 used to remove the whole multihal.
  The kukui LineageOS vendor image (mounted at `/mnt/kukui/vendor`) has `android.hardware.sensors@2.1-kukui-subhal.so`,
  an IIO sub-HAL: it scans `/sys/bus/iio/devices` for `cros-ec-accel`, `cros-ec-gyro`, `cros-ec-light`, reads
  `/dev/iio:deviceN` and takes axis maps from `/vendor/etc/sensors/sensor_hal_configuration.xml` (libxml2 inside).
  Host checks: `unguarded.sh` none, `isa_realhits.sh` 0; `symcheck.py` resolves everything against our vendor, system
  and bionic (`system/lib64/bootstrap`: without it every object looks unresolved). Their config maps axes as the
  identity for a display turned 270 degrees by SurfaceFlinger; ours is turned the same way by drm\_hwcomposer from
  the panel's `rotation = <270>` (their touch IDC fits us for the same reason), so ours is the identity too. Their
  ueventd rules (IIO nodes, buffer and scan controls to system) are in our `ueventd.rc`; ueventd matches
  `/sys/bus/iio/devices/...` through the subsystem. QEMU (no IIO): cold first boot 1321 s, the service started once
  and stayed up, "No Sensors on the device", no tombstones; warm boot the same.
- **A broken warm snapshot (my test tooling, not the image).** After the update test, `qemu_warm_save.sh` saved the
  overlay of a three-layer chain with `qemu-img convert -B <image>`, which copies only the top layer. The first
  boot's metadata writes, in the middle layer, were dropped: the next warm boot found "corrupted xattr block" on
  sda4 (metadata), init rebooted to recovery, failed (no misc partition), then to the bootloader, in a loop (21
  kernel boots). The saved file also held the update's KERN-A..super, which would have hidden later builds' system.
  Fixed: safe `qemu-img rebase` onto the image, then keep only clusters after super; a cold first boot made a new
  snapshot, which then booted clean.
- **Bluetooth address step** (rc3). In case boot 9 shows hci0 unconfigured (btqca: chip address = NVM default, no
  `local-bd-address` in the DT), `tools/gbos-btaddr.c` does what `btmgmt public-addr` does: on the mgmt control
  channel it waits (up to 40 s) for index 0 in the configured or unconfigured index list, reads the config info, and
  only if the public address is the missing option sends `SET_PUBLIC_ADDRESS` with `/sys/firmware/vpd/ro/
  bluetooth_mac0` (colons or not; all-zero/all-ones refused) in bdaddr byte order. The kernel then re-registers the
  controller as configured and powers it on (`set_public_address`: unpowered required, `hci_qca` provides
  `set_bdaddr`). Static glibc build on the arm64 host (661 KB), ISA-clean. Output never contains the address. QEMU:
  "no controller after 40 s"; the unconfigured path is untested (no BT in the host kernel, vhci has no `set_bdaddr`).

## Boot 9 on the Duet: Chrome and brightness work; Bluetooth, sound and the logs (Dec 7)

The user ran boot 9 (a fresh write) on Dec 7 from 04:30 UTC for about 22 minutes, then restarted into ChromeOS
and ran `duet-logs.sh`. **Chrome shows web pages** (Vulkan off: GLES on the Mali) and **the brightness slider
works** (backlight files for `system:graphics`). Bluetooth didn't come on, and there was no sound and no
recording. Only the kernel console in pstore came back: the stick's log partition was as built.

- **The logs: vold's start-up sweep.** The logger mounted `gbos_logs` at 8.21 s and logged until shutdown
  ("stopping at 1300.58 s"), yet ChromeOS found the partition empty (`lost+found` only, root directory dated as
  built), and at shutdown init unmounted `/data` and `/metadata` but not the log partition (boot 8 unmounted
  all three). vold, when it starts, unmounts every mount under `/mnt/` except `/mnt/vendor`, `/mnt/product`,
  `/mnt/installer` and `/mnt/androidwritable` (`VolumeManager::start` → `unmountAll`, "Tearing down stale mount";
  Googlebook's vold has these strings). The logger starts at `on init`, vold at `early-fs`: the logger mounted
  ~0.2 s before vold's first message on boots 7, 8 and 9 alike, so it's a race on timing, which boot 9 lost: the
  mount went within milliseconds (README.txt, written right after, isn't on the partition), and everything after
  went into the `/mnt/gbos_logs` folder on `/mnt`'s tmpfs, in RAM. In QEMU vold starts at 14.0 s and the logger
  mounts at 16.8 s (its device wait is longer), so QEMU never showed it. Proof: in QEMU, a second vold started by
  hand (`/system/bin/vold` with init's four context options: it sweeps first thing, then fails to register)
  unmounted a test mount at `/mnt/gbos_test` and left one at `/mnt/vendor/gbos_test`. (Restarting the real vold
  isn't a way to test: `ctl.restart vold` trips its `reboot_on_failure`, and the guest rebooted "vold-failed".)
  Fix (boot 10): mount at `/mnt/vendor/gbos_logs`; the logger reports once in the kernel log if the mount ever
  goes. Checked: the hand-run vold leaves the logs mount and its writers alone; init unmounts it at shutdown;
  read through qemu-nbd with `ro,noload` (no journal replay) the partition has the whole boot.
- **Bluetooth: the NVM file name.** 100 s in: "Frame reassembly failed (-84)" twice (the baud change), then
  "QCA Failed to request file: qca/nvm_00440302_i2s_eu.bin (-2)", "QCA Failed to download NVM (-2)", "Opcode
  0x0c14 failed: -110": setup failed, so no controller for the HAL. Boot 9's fixes worked up to there: the UART
  probed (`8250.nr_uarts=4`), `hci_uart` loaded, the rampatch loaded from `/vendor/firmware/qca`. The name: the
  base `mt8183-kukui.dtsi` says `nvm_00440302_i2s.bin`, but `mt8183-kukui-krane.dtsi` (and kakadu) override it
  with `nvm_00440302_i2s_eu.bin`, linux-firmware's own name, and the compiled krane DTB says so. Boot 8b's notes
  read only the base file, so we renamed linux-firmware's file to the base name and krane never found it. Boot 10
  installs it unrenamed. Whether the chip then has a usable address is the next unknown (`gbos-btaddr`).
- **Sound: the speaker route.** At 886 s, when the user played something: "Playback\_1: ASoC: no backend DAIs
  enabled for Playback\_1, possibly missing ALSA mixer-based routing or UCM profile". The HAL's stream (card 0,
  device 0, DL1) was connected to no back end, the switches boot 10's `gbos-audio.sh` turns on
  (`I2S3_CH1/2 DL1_CH1/2`). The microphone left no kernel message (the HAL fails to open capture device 0 before
  the kernel is involved, boot 8's logs); boot 10 links it to device 5.
- Also in the console: vold "failed" during the user's restart and init went on with its shutdown ("Service vold
  has 'reboot_on_failure' option and failed"), as on boot 8: harmless here, the restart completed.

## Boot 10 on the Duet: data kept through the update; speaker, sensors work; Bluetooth and the mic (Dec 7)

The user updated boot 9's stick to boot 10 with `duet-update.sh` (pinned to `f9cd547`, short hash) and booted it at
08:39 UTC. **Setup, account, Wi-Fi and apps were all still there** ("works amazingly"). **The speaker plays,
auto-rotate turns the right way and adaptive brightness dims.** The microphone is far too quiet, an "external
microphone" is offered that doesn't exist (picking it gives loud noise), and Bluetooth still won't turn on. The stick
kept the whole boot's logs (17 MB of logcat): the `/mnt/vendor` mount held.

- **Bluetooth: setup completes, then the link breaks.** btqca downloaded the rampatch and the NVM (right name now) and
  said "QCA setup on UART is completed" at 17.99 s. At 18.05 s: "Frame reassembly failed (-84)" and "Received
  unexpected HCI Event 0x00"; at 20.07 s "command 0x1002 tx timeout", then "crash the soc to collect controller dump"
  and at 52 s "Injecting HCI hardware error event", after which nothing. The core's init sends Reset, Read Local
  Features, Read Local Version and Read BD Address first (short replies, all answered), then Read Local Supported
  Commands (0x1002), whose reply is ~71 bytes: the first long reply is the one that never arrives whole. Setup itself
  only ever gets short replies. Because that first power-on failed, `hci0` stays in setup: Android's mgmt index lists
  never show it, `gbos-btaddr` reported "no controller after 40 s", and the HAL, once the user turned Bluetooth on,
  waited at ~98% of a core (90% in the kernel), a busy loop.
  - **The busy loop's mechanism (QEMU, Dec 7).** QEMU has no Bluetooth controller at all. There the emulator's HAL
    (`android.hardware.bluetooth-service.default`) is stuck in `BluetoothHci::initialize` → `NetBluetoothMgmt::openHci`.
    strace shows it calling `ppoll` (500 ms timeout), then `read`, over and over. Every read is the same 11 bytes:
    Command Complete for Read Index List with 0 controllers. The HAL asks the kernel for the controller list again
    as soon as an answer says "none", so the kernel answers at once and the timeout never paces it. It never sleeps:
    voluntary context switches stayed at 16 while 289 involuntary ones piled up in 10 s. In QEMU, with load ~57, it
    got ~7% of a CPU; on the Duet it took a core. (AOSP main's version waits in `poll(-1)` for an Index Added
    event instead; this build differs.) It happens whenever the stack has asked the HAL to start and no `hci`
    device exists:
    - always in QEMU;
    - on the Duet after Bluetooth setup has failed, or between gbos-bt.sh's tries, which unbind the serdev driver.
  - **It also blocks every other call to the HAL.** The HAL has one binder thread, and that thread is the one
    spinning. So `service list`, `dumpsys` and bug reports hang when they reach `IBluetoothHci/default` (and
    `IHciProxy/default`). That was the `service list` hang in the QEMU enforcing runs. A check of every registered
    service with a timeout found only those two hung; mica's newly named services answer at once.
  - The fix (boot 12 image): the HAL starts only once gbos-bt.sh has a working controller, instead of at boot. Then
    no controller means no HAL, rather than a HAL spinning a core.
  - **The stack with the HAL absent (QEMU, Dec 7).** With Bluetooth on, I stopped the HAL (`stop
    vendor.bluetooth-default`) and watched for 2 minutes:
    - The stack (`bluetooth` domain) waited in `waitForService` ("Waited one second for ...IBluetoothHci/default").
      It didn't crash or ANR.
    - servicemanager asked init about every 10 s to start the HAL as a lazy service. init refused ("Could not find
      'aidl/...IBluetoothHci/default' for ctl.interface_start"): the emulator's HAL rc declares no `interface`
      line. Keep it that way, or the lazy start would bring back the spin when there's no controller.

    Waiting costs nothing, so the fix looks safe. Still to check: what Settings shows while the stack waits.
  - Compared with the kukui LineageOS port, whose Bluetooth works on this tablet (a Bluetooth mouse; their kernel is
    postmarketOS's 6.18.28): their krane sku176 DTB's UART and Bluetooth nodes are identical to ours (extracted from
    the FIT in their release image), their `rampatch_00440302.bin` and `nvm_00440302_i2s_eu.bin` are byte-identical to
    ours, the CPU idle states match, and `hci_qca.c`, `btqca.c`, `8250_mtk.c`, `hci_serdev.c` and serdev differ from
    our 6.12 only in API renames, new chips and an SSR fix. The 8250 core (`8250_port.c`, ~1150 changed lines) and
    `serial_core.c` changed a lot. Their modules sit in a `vendor_dlkm` partition we haven't extracted.
  - Ruled out: the speed. 3 Mbaud from the 26 MHz clock is 8 clocks a bit plus `8250_mtk`'s fractional divider
    (fraction 7: L 0x77, M 1, 7 extra clocks a frame): 87 clocks a frame, 2.9885 Mbaud, 0.38% slow. 2 M and 1 M are
    exact. Flow control: `hci_qca` enables RTS/CTS when it opens the port (`hci_uart_set_flow_control(hu,
    false)` enables: the argument means "disable"). The NVM's own tag 17 already asks for 3 Mbaud with IBS on
    (`82 01 0e ...`), tag 27 deep sleep on, matching what the driver writes.
  - Left: bytes lost on long bursts (RX overrun despite flow control, or interrupt latency), or something
    intermittent. Boot 11 measures it on the Duet: the UART's `oe`/`fe`/`brk` counters around each try, retries at
    3 Mbaud, then slower speeds.
- **The microphone level.** `gbos-audio` set all six routes and linked recording device 0 to device 5. The recording
  opened and ran without errors (the HAL's TinyalsaSource). The level is the hardware's: the DMIC path has no codec
  gain (`PGA Volume` is for the analog mics; the AFE's hardware gain blocks are on the playback side). The kukui
  port's AIDL HAL multiplies each captured sample by 16 ("The built-in DMIC has no codec gain. Speech peaks far below
  full scale"), and ChromeOS's CRAS applies a capture gain from its UCM. The emulator HAL we run has none (its
  `setGain` only attenuates). Boot 11: a capture gain in the kernel's MediaTek PCM driver.
- **The phantom input.** The emulator's `primary_audio_policy_configuration.xml` declares an FM tuner and telephony
  RX/TX as attached devices; Telecom's log lists `telephony_rx` and `fm_tuner` among the inputs. No wired headset was
  ever reported (WiredAccessoryManager: "plugged in: false"). The Duet sku176 has no headphone jack. The loud noise
  when the user picked it: the emulator HAL answers any input device but the built-in mic with a generated tone
  (its strings: "unsupported device: '%s', creating a tone source").
- **Sensors**: `cros-ec-accel`, `cros-ec-gyro`, `cros-ec-light` (and the auxadc) under IIO; the identity axis map is
  right. **adb**: adbd stopped, USB config `none`, listening on vsock only.

## Boot 11 preparation: Bluetooth tries, mic gain, no phantom inputs (Dec 7)

- **Why the Bluetooth failure points at lost bytes.** The 8250 core treats the UART as an ST16650V2 (autoconfig, here
  and in the kukui port's log): a 32-byte FIFO, RX interrupt at 16 bytes. (That's the core's table for the type; the
  MT8183's real FIFO depth isn't in the kernel. The argument holds for any depth under 71 bytes.) Every reply the
  controller sent before the failure fits in such a FIFO whole: setup's vendor events, then the core's Reset, Read
  Local Features, Read Local Version and Read BD Address (7 to 15 bytes). Read Local Supported Commands (0x1002) is
  the first reply that doesn't (71 bytes), and the first that fails. A reply that big needs the interrupt handled
  before the FIFO fills (32 bytes take ~107 µs at 3 Mbaud, ~53 µs past the trigger), or RTS/CTS to hold the sender. After the reassembly error the parser saw an event packet whose code
  was 0x00: bytes were missing, not garbled. The deep CPU idle state (cluster off) has a 400 µs exit latency in the
  DT, ours and kukui's alike. The kukui port's notes also show two "Frame reassembly failed (-84)" during the firmware
  download with Bluetooth then working; ours has the same two (around the speed changes) plus the one after setup.
- **Ruled out on the way:** `/dev/rfkill` (the HAL's access was an SELinux denial in permissive mode, so it opened;
  the kukui port had to fix its permissions); rfkill blocks anyway let setup run (`hci_dev_open_sync` allows the
  setup stage). The speed (see boot 10: 0.38% slow). Their kernel has PSCI cpuidle too (its image's strings).
- **No retry without a re-probe.** `hci_power_on` only announces a controller over mgmt after its first power-on
  succeeds. When it fails, the device stays registered in setup state forever: Android's HAL never sees it, and
  nothing re-runs it. `HCIDEVUP` would re-run setup (the QCA driver sets `HCI_QUIRK_NON_PERSISTENT_SETUP`) but leaves
  the setup flag, so mgmt still wouldn't list it. Unbinding and binding the serdev device (`hci_uart_qca`) gives a new
  controller and a new first power-on. For ROME, `hci_qca` didn't power the chip off on unbind, and the new probe
  holds the enable GPIO low only for milliseconds: kernel patch 0004 powers it off in `qca_serdev_remove`, and adds
  `hci_uart.qca_oper_speed` (the operating speed for the next setup; only speeds `qca_get_baudrate_value()` knows,
  since any other would quietly ask the chip for 115200 while the host switched to the requested rate). A failed
  try is over once the driver injects its hardware error (`qca_controller_memdump_timeout`, ~32 s after the command
  timeout): the device is closed by then, so `hci_recv_frame` drops the event and nothing else runs.
- **`gbos-bt.sh`** (vendor.sh step 7) runs the tries: the boot's own power-on at 3 Mbaud, 3 Mbaud again
  (intermittent?), 3 Mbaud with the deep CPU idle states disabled (interrupt latency?), then 2 M, 1 M, 115200. It
  stops at the first that works and leaves the speed set (every later power-on, such as Android turning Bluetooth
  on, runs setup again at that speed). Per try: the UART's counters (`/proc/tty/driver/serial`: `oe` overruns, `fe`
  framing errors, `brk` breaks; zero ones aren't printed) and whether Android's Bluetooth HAL was running. It posts
  a notification when it's done, so the user knows when to try Bluetooth. `gbos-btaddr` now reports whichever index
  the controller gets: a rebind while something held the old `hci0` would give `hci1`, which Android's HAL ignores.
- **Mic gain: kernel patch 0005.** `mtk_afe_pcm_platform` (the MT8183 AFE's PCM component) gets a `.copy` callback:
  playback is copied exactly as ALSA's default (`copy_from_iter` at the DMA position plus the channel offset);
  capture in S16_LE is multiplied by `snd_soc_mtk_common.capture_gain` with saturation on its way to user space, in a
  256-byte bounce buffer. The DMA buffer itself is never touched: the hardware's position can run ahead of what was
  scaled, so scaling in place would double-scale or miss chunks. Other formats and gain 1 (the default) copy as
  before. The emulator HAL reads with `pcm_readi` (its strings), which goes through `.copy`. `gbos-audio.sh` sets 16,
  the kukui port's factor (+24 dB).
- **Notifications from a boot script.** `cmd notification post` run as root (an init service in `u:r:su:s0`) prints
  "posting for user 0" and the notification, returns 0, and nothing is posted (`cmd notification list`, QEMU).
  Run as the shell user (`su 2000 cmd notification post ...`) it is posted under `com.android.shell`. Under QEMU the
  guest was still in setup (`device_provisioned` 0); the shell-user post only listed after setup was marked
  complete, though that may have been the slow TCG guest catching up.
- **`gsh.py` hides kernel-log lines.** It drops every output line that starts with a kernel timestamp (to filter
  console messages interleaving with the output), so `dmesg | grep ...` looks empty through it. Prefix the lines
  (`| sed "s/^/> /"`).

## Boot 11 on the Duet: mic louder, no phantom mic; Bluetooth's link works, its stack doesn't (Dec 7)

The user's report: the mic is "much better" (recorded in Chrome on a test site), the phantom mic is gone, and the
speaker works. Google Recorder still records silence. Bluetooth was off at boot and stayed off; no "Bluetooth ready"
notification came within 9 minutes. Logs: `build/duet-logs/boot11-20261208` (git-ignored).

**Bluetooth: the link.** Try 1, the kernel's own power-on at 3 Mbaud, failed as in boot 10: the long reply to Read
Local Supported Commands never arrived whole, and it was a timeout. New: the UART's counters show an overrun
(`oe:1`). A byte was lost because the FIFO wasn't emptied in time, at ~17 s into boot, when the CPUs are busiest.
That points at interrupt latency, not the speed or flow control. Try 2, a re-probe at the same 3 Mbaud at 58 s,
worked. After it, the link carried everything: the Bluetooth stack set the chip up 8 more times, and every time
setup and the long replies came through. So the re-probe is the workaround, and 3 Mbaud stays.

**Bluetooth: the stack.** BluetoothManagerService started the stack at ~70 s on its own: Nearby asked for BLE, with
Bluetooth off. The stack crashed 8 times, then the service stopped retrying ("Reached maximum retry to restart
Bluetooth"):
- once during try 1: "Done waiting for debug information after HCI timeout (READ_LOCAL_SUPPORTED_COMMANDS)";
- 7 times: "handle_command_response: Waiting for LE_ADV_FILTER(0xfd57), got Unknown OpCode(0x0157)". The QCA6174A
  (ROME) answers the APCF vendor command with its opcode cut to the OCF.

That is the quirk the kukui LineageOS port and trogdor's handle with `bluetooth.le.disable_apcf_extended_features`.
We set it (it read 1 at boot completed), and it did nothing. This stack, Googlebook's `com.google.android.bt` APEX,
no longer has that property: the string isn't in its `libbluetooth_jni.so`. AOSP main's `le_scanning_manager.cc`
sends `LeAdvFilterReadExtendedFeatures` whenever the controller's vendor capabilities claim filtering. What it does
have is `bluetooth.core.le.vendor_capabilities.enabled` (`controller.cc`, default true; in the library, and labeled
`bluetooth_config_prop`, which the stack reads). Set to false, the stack skips the vendor capabilities query, so it
treats every Android vendor LE command as unsupported: APCF, batch scan, multi-advertising, energy info. Scans are
then filtered in software, and advertising uses one standard set. For a Bluetooth 4.2 chip on a tablet, that costs
some wakeups during scans and nothing a user would see. Boot 12 sets it (`gbos-system.rc`).

The other route would be patching `hci_qca` to restore the opcode in that event. That keeps the hardware filter, but
whether the chip's APCF answers are otherwise right is unknown. It's kept for later, if scanning ever costs too much.

**Bluetooth: the notification.** gbos-bt posted "Bluetooth is ready" at 00:20:59, a minute into the boot. The event
log shows it was for user 0. Googlebook runs the desktop as user 10 (headless system user), so it was never seen.
`cmd notification post` has a `-u <user>` flag. Posted as the shell uid with `-u 10`, it reaches user 10 (QEMU:
`cmd notification list` shows `10|com.android.shell|...|gbos-bt`). Posting from user 10's shell uid (1002000) is
refused: "permission denied". gbos-bt now waits for the current user to be someone other than 0, then posts for that user.

**The Bluetooth HAL** now starts only once gbos-bt has a working controller (the busy loop above). In boot 11 the
stack started 11 s after try 2 had worked, so nothing changes when Bluetooth comes up. When it doesn't, there's no
HAL to spin.

**Recorder's silence.** Both Recorder recordings (00:22:57 and 00:32:39) reached the audio HAL. The HAL then
logged `pcm_open failed for nChannels=1 sampleRateHz=48000 period_count=4 period_size=384 isOut=0 with cannot set
hw params: Invalid argument`, and boot 10's two Recorder tries failed the same way. Recorder records mono. The
mic's PCM (device 5, UL3, linked as device 0) takes only stereo. The emulator's HAL opens the PCM with the stream's
own channel count and has no conversion, so the stream had no device and delivered silence. Chrome records in
stereo, which is why it worked. The audio policy offered mono and 6 sample rates for the "primary input" mix port.
Boot 12 offers only stereo at 48 kHz, the format the device takes. AudioFlinger then opens that and converts for
each app: the usual way to describe a fixed-format input.

**SELinux (boot 11's denials against the new policy).** Compared with boot 10, boot 11 had 32 new kinds of denial:
apps opening `/dev/dri`, mapping Mesa's libraries and `libui.so`, reading Mesa's properties, searching the
unlabeled `/system/framework`. The new labels and rules cover them all, except one new node: Mesa's loader reads the
display DRM device's uevent (`/sys/devices/platform/soc/14000000.syscon/mediatek-drm.8.auto`). It's now `sysfs_gpu`,
like the GPU's node, and `info.txt` shows its label. The `.8.auto` is a probe-time number, so recheck it after
kernel changes. crash_dump reading a crashing app's overlay files (`resource-cache`) is left alone: it only
matters while something is already crashing.

## Boot 12 checked under QEMU (Dec 7)

A cold permissive boot of the boot 12 image (about 23 minutes to `boot_completed`), then a warm one after a
vendor-only rebuild:
- `bluetooth.core.le.vendor_capabilities.enabled` is `false`; the dead APCF property is gone.
- The Bluetooth HAL never starts by itself: gbos-bt found no QCA UART (QEMU has none), so `service list` finishes
  (308 services) instead of hanging on the HAL's only binder thread.
- The mic's input profile, as AudioFlinger loaded it: PCM 16-bit, 48000 Hz, channel mask `0xc` (stereo). audioserver
  ran without a restart; no crashes at all.
- gbos-audit ran twice: at logd's start (limit 0, backlog 64 → 8192) and right after `logd-auditctl` set 5/s,
  which it undid. 0 lost.
- **The notification:** gbos-bt's own `finish()`, run by hand, posted for user 10 (`10|com.android.shell|2020|gbos-bt`
  in `cmd notification list`). Under QEMU's load it took more than 2 s to appear. Boot 11 switched to user 10 two
  seconds before gbos-bt finished; the wait for that user is now up to 10 minutes, for slower boots (a first boot).
- **The HAL started late, as gbos-bt does on success:** the Bluetooth stack (user 10's `com.google.android.bluetooth`)
  had started on its own and had been waiting for the HAL for 3 minutes, 106 times. 0.2 s after `start
  vendor.bluetooth-default` it logged "HciHalImpl: AIDL backend available" and called `initialize`; the HAL went on
  to wait for `hci0`. So the stack picks a late HAL up by itself. While the HAL is absent, the stack's
  wait costs about 4 log lines a second (servicemanager tries `ctl.interface_start`, which init can't map): noise
  only on a boot where Bluetooth never comes up.
- **CPU heat (COMPAT #13):** the thermal HAL (`vendor.thermal-example`) reports a fixed "skin" 30.1 °C and "battery"
  30.2 °C, as the AOSP example does; QEMU has no thermal zones or CPU speed controls to compare with. The Duet's
  info.txt and `thermal.txt` will have the real ones.

## SELinux: our own policy, compiled at build time (Dec 7, COMPAT #12)

Groundwork for running enforcing. Done on the build host and in QEMU, without the Duet.

**Why the CILs alone do nothing.** Android's init loads `/vendor/etc/selinux/precompiled_sepolicy` and never looks at
the CIL files, as long as the three `precompiled_sepolicy.*_sepolicy_and_mapping.sha256` files match the system
side's (`plat_`, `system_ext_`, `product_sepolicy_and_mapping.sha256`). Ours match: we change no platform policy. So
any vendor policy change has to be compiled into `precompiled_sepolicy` on the build host.

**The compiler.** Ubuntu's `secilc` 3.3 can't parse this policy: its netlink extended permissions (`nlmsg`) need 3.6
or later. Upstream secilc 3.10, linked statically against libsepol 3.10 (`sources.sh tools`), compiles the emulator's
CILs in init's order: plat, its 202604 mapping and genfs file, system_ext + mapping, product + mapping,
`plat_pub_versioned`, vendor. The flags are init's, `-m -M true -G -c 30`, plus `-O`. The result is the emulator's
own `precompiled_sepolicy` byte for byte, except byte 23. That byte holds the top of the policy header's config
word. AOSP's libsepol sets two Android-only bits there, upstream's doesn't:
- `POLICYDB_CONFIG_ANDROID_NETLINK_ROUTE` (1<<31);
- `POLICYDB_CONFIG_ANDROID_NETLINK_GETNEIGH` (1<<30).

They are in our kernel's `security/selinux/ss/policydb.h`. Setting them after the compile gives an identical file.
`scripts/sepolicy.sh check` repeats that comparison against the staged CILs before every pack. On the unchanged
stage it reproduced the stock file.

Neverallow checks stay on (no `-N`): a rule that breaks one fails the build. Tested with
`allow init gbos_exec:file execute_no_trans`, which the compile rejects.

**What boot 10 (permissive) showed.**
- 1,157 denials in the kernel log, 92 distinct (domain, target, class) combinations; logcat has the same 92.
- The kernel's `audit_lost` reached 814, all after 82 s. The kernel starts with no rate limit and a backlog of 64.
  At `sys.boot_completed`, logd.rc's `logd-auditctl` runs `auditctl -r ${persist.logd.audit.rate:-5}`, which
  limits it to 5 a second. Boot 10's kernel log shows the order: `logd-auditctl` ran at 82.31 s, and the first
  "audit: rate limit exceeded" (audit_lost=1, rate 5, backlog 64) came at 82.85 s. So the list up to the desktop is
  complete, and the list for later is a lower bound.
- Bluetooth never got past setup, so the Bluetooth stack's own denials are still unknown.

They fall into five groups:
- **Wrong or missing file labels**, found by comparing every staged file with what the file_contexts give
  (`scripts/selabel.py`, 10 problems):
  - `/system/framework` had no label at all. `hybrid.sh` recreates it with `mkdir`, and ~20 domains search it,
    zygote among them.
  - `system_ext/etc/default-permissions` had no label (`mkdir` in `graft.sh`), nor `super-partition-utils.rc` (`sed -i`).
  - Three files named types this policy doesn't have, which the kernel treats as unlabeled:
    `super_partition_utils_exec`, `vpd_executor_exec` and `vendor_sys_qti_display_exec` (the last is a Qualcomm
    script from mica's product, now removed).
  - `regulatory.db` was `vendor_file`; the file_contexts say `vendor_regulatory_db_file`, which the kernel may read.
  - Our boot scripts were `vendor_file`, which init may not execute.
  - Mesa (`libEGL_mesa` etc.) is loaded into every process that draws, and it pulls in our `libui.so`, the
    `android.hardware.graphics.allocator@2/3/4.0` HIDL libraries and `libaconfig_storage_read_api_cc.so`. Those
    were `vendor_file`, which apps may not map; they are now `same_process_hal_file`.
- **Devices and sysfs nodes the emulator policy doesn't know:**
  - `/dev/dri/card1` (mediatek-drm; the emulator lists `card0` only);
  - `/dev/rfkill`;
  - the GPU's sysfs node (Mesa's libdrm reads its `uevent`);
  - the backlight;
  - the EC sensor hub's IIO devices;
  - the stick's partitions: `vold` opening `sda5` (userdata) was denied as plain `block_device`;
  - `/proc/sys/kernel/printk`;
  - `/dev/ttyAMA0` (QEMU's console, found under QEMU enforcing: see below).
- **Rules the HALs need on those**:
  - the sensors HAL on IIO;
  - drm_hwcomposer on the backlight;
  - the Bluetooth HAL on rfkill;
  - the kernel on firmware it loads directly, ath10k and the QCA rampatch/NVM.
  - The kernel also needs to search an `su` keyring. cfg80211 checks `regulatory.db`'s signature against a
    keyring it creates at module load, which our `modprobe` ran as `su`. Boot 10's log has the denial 7 ms after
    the read of `regulatory.db`. Denied, the database counts as unsigned and Wi-Fi gets the world regulatory domain.
- **vendor_init may not do some of what our vendor `.rc` and `build.prop` asked**:
  - setting system properties: `persist.sys.usb.config` and `service.adb.listen_addrs` (boot 10's adb fix, COMPAT
    #1), the window-shadows switch, `bluetooth.le.disable_apcf_extended_features`, and `persist.sys.disable_rescue`
    (redundant anyway: the emulator's system_ext `build.prop` sets it, and boot 10's props show it true);
  - holding the no-suspend wake lock (`block_suspend`).

  Permissive mode only logged these; enforcing would silently undo boot 10's adb fix. They moved to
  `system_ext/etc/init/gbos-system.rc` (`graft.sh`), which init runs as itself.
- **Services and properties of mica's framework that this platform policy has no names for.** Boot 10 showed one
  denied `addService` (`desktop_data_migration`). QEMU enforcing showed seven, plus refused lookups of our own lazy
  HALs (`ISuperPartitionUtils`, `IVpdExecutor`) and three refused reads of `vendor.*` properties. The reason boot
  10 showed one: permissive mode logs a denial once per (domain, target type, class) and then lets every later
  access of that kind through unlogged. All of mica's unnamed services share `default_android_service`, so
  `desktop_data_migration` stood for all of them. A permissive denial list is a list of kinds, not of objects.

  The fix compares mica's four `service_contexts` with ours: 212 names are missing, nearly all Qualcomm HALs. Of
  those, `gbos.cil` takes the ones registered by something present here (mica's system_server: 9 names, 8 types)
  plus our two HALs, with mica's types, attributes and rules. It does the same for mica's desktop and display
  properties that its framework reads. One of them is set here: `persist.vendor.desktop.diagnostics.record.enable`
  is `true` (a build.prop). Enforcing, system_server would have read it as empty.

Left alone, because each only refuses something nothing here needs:
- lookups of mica services that don't exist here (`IWirelessCharger`, `IGoogleBattery`,
  `IDesktopPowerChargeControl`);
- apps reading `bluetooth_finder_prop`;
- init's debugfs writes (mmc `ext_csd`, bootreceiver tracing) and its write to the stick's `discard_max_bytes`;
- `traced` reading the statsd atoms file, `secure_element` opening its oat file;
- an app zygote setting `zygote.zygote_next.server_ready`;
- `wpa_supplicant` calling `setgid`/`setuid` on itself (the emulator's own `.rc` runs it as root; it ignores the
  failure, as on any enforcing emulator);
- system_server reading the touchscreen's stylus battery (no pen).
- system_server running `/system/bin/trigger_perfetto` (a trace trigger). mica has the same label (`system_file`) and
  no rule for it either, so a real Googlebook gets this denial too.

Still open: `system_suspend` reads `/sys/class/wakeup/*/name`. Those need `sysfs_wakeup` labels per device, and the
Duet's list of wakeup devices isn't known yet: boot 12's `info.txt` records it.

**How it's built.** The policy additions are `sepolicy/`:
- `gbos.cil` (types and rules, commented one by one);
- `vendor_file_contexts`, `vendor_service_contexts`, `vendor_property_contexts`.

`vendor.sh` step 10 (`sepolicy.sh compile`) appends them to the staged vendor policy and compiles. It then relabels
the vendor tree from the file_contexts, which replaces the labels set by hand earlier in the script; 20 files
changed. `rebuild.sh` starts with `sepolicy.sh check`:
- the shipped `precompiled_sepolicy` equals a fresh compile of the staged CILs;
- the sha256 companions match;
- every staged file in system, system_ext, product and vendor has its file_contexts label (`matchpathcon` with the
  file's real type), and that label's type exists.

`run_qemu.sh` takes `SELINUX=enforcing`. The Duet's command line stays permissive. On permissive boots
`gbos-audit` (`tools/gbos-audit.c`) lifts the kernel's audit rate limit and raises the backlog to 8192, so the next
Duet boot lists every denial. It runs from system_ext's `gbos-system.rc` at two points:
- at `logd.ready`, for the backlog;
- each time `logd-auditctl` has run, because that resets the rate limit.

The first version ran only at `logd.ready` and waited for logd to register, wrongly assuming logd set the limit
then. A permissive QEMU boot showed 5/s back in force after `boot_completed`. The second run's trigger is a
property vendor_init may not read (`init.svc.logd-auditctl`). In vendor's `gbos.rc`, init checks that and logged a
denial; enforcing, it would reject the action as an "unexported property trigger". In system_ext's rc it's init's
own trigger, and there's no check. A cold permissive QEMU boot confirms it:
- both runs come from `gbos-system.rc`;
- after `logd-auditctl` the limit read 5/s and was back to none 4 s later;
- init logged no `user_avc`;
- `info.txt` records both runs, and its labels line names any node the device lacks.

**A system_server restart under QEMU (Dec 7, warm enforcing boot) that isn't ours.** The load average reached ~57,
and service-start ANRs piled up in unrelated apps: Contacts, Downloads, Play Store, Android System Intelligence,
Cell Broadcast, SystemUI. Then ActivityManager killed `com.android.networkstack.process` for a background ANR. The
work that timed out was Cell Broadcast's service, which runs in that process. system_server crashes on purpose
when the network stack dies ("Lost network stack"), so the whole framework restarted. Memory was fine (2.9 GB
available). This is CPU starvation under QEMU's emulated CPU. One thing to note for the Duet: with no modem,
Cell Broadcast does nothing useful, yet its service hanging is enough to restart the system. That's one more
reason to remove the Cell Broadcast apps (handoff's optional item).

**QEMU, enforcing** (`GUEST=usb SELINUX=enforcing`, the Duet command line otherwise):
- **Run 1 (cold) never got a console.** QEMU's console, `/dev/ttyAMA0`, had no file_contexts entry, so it was plain
  `device`, which the shell may not use: no prompt, no `gsh.py`. The serial log showed vendor_init refused
  `service.adb.listen_addrs`, so adb was off too. Both fixed: a `ttyAMA` entry, and the adb block moved to
  `gbos-system.rc`.
- **Run 2 (cold, about 24 minutes to `boot_completed`) booted fully.** 0 crashes. These all applied: the adb
  settings, the window-shadows and APCF properties, `persist.sys.disable_rescue`, the wake lock and printk.
  `desktop_data_migration` was registered, every new label was in place, and gbos-logsave wrote this boot's logs
  to the stick. That run found the missing services and properties above.
- **Run 3 (warm, with mica's services and properties added) booted fully.** 304 services against 294; no `add`
  and no property denials. The VPD HAL started on demand. Five of the newly named services registered (`desktop_net`,
  `desktop_diagnostics`, `desktop_data_migration`, the serviceability and setting-health services). Left:
  - lookups of 5 services that don't exist here;
  - system_server running `/system/bin/trigger_perfetto` (as on mica: see above);
  - the two init writes listed above.

  Three more, `IDrmNetworkService`, `IVideoChatManager` and `ISnapshot`, were still not registered, now for a
  different reason: servicemanager logged "Could not find ... in the VINTF manifest". Their interfaces are
  VINTF-stable (vendor HALs are their clients), and servicemanager refuses such an interface unless a manifest
  declares it. mica's `system/etc/vintf/manifest/` declares them, the emulator's doesn't. servicemanager checks
  SELinux before the manifest, so these three have failed in every boot so far, including the permissive ones:
  the SELinux denial hid the VINTF one. `graft.sh` now copies mica's three fragments. Their clients
  (`snapshot_collector`, `hdcp_provisioning`, the camera and audio HALs' effects) aren't on this system, so
  nothing visible changes; it removes a failure from every boot.

  Testing that live failed. servicemanager reads the manifests once, so I bind-mounted a manifest dir with the three
  fragments and restarted servicemanager in the running guest. keystore2 and the suspend service then went into an
  abort loop, and system_server never came back. Those two are the services whose own fragments sit in that dir,
  so the fragments were suspect. The cold boot with them built in rules that out: keystore2 and the suspend service
  registered normally, with no crashes. The restart itself is what the running system didn't survive. A manifest
  change needs a reboot.
- **Run 4 (cold, with the VINTF fragments; about 23 minutes to `boot_completed`) booted fully.** 0 crashes.
  `ISnapshot`, `IAqueduct`, `IVideoChatManager`, `IDrmNetworkService` and `desktop_net` are all registered.
  `persist.vendor.desktop.diagnostics.record.enable` reads `true` (set from product's `build.prop`, which init
  loads as itself). There's no "Vendor interface is incompatible", so the extra framework manifest entries don't
  trip Android's build-consistency check. What's left:
  - lookups of six services this system doesn't have: `IDrasSuspendControl`, `IDesktopPowerChargeControl`,
    `ISuspendNotificationService`, `IDesktopHealth`, `IRadioFwdService`, and platform_app's `IWirelessCharger`;
  - platform_app searching a user's data dir (`bug=b/306090533`, an AOSP-known denial);
  - `trigger_perfetto`;
  - init's two writes.

## Boot 12 on the Duet: Recorder records; Bluetooth's stack starts, then aborts (Dec 7)

The user: "bluetooth still doesnt work. recorder app works now". Logs: `build/duet-logs/boot12-20261208` (the stick's
`boot-00003`, Dec 7 17:55; `boot-00002` is boot 11's).

**Recorder (COMPAT #3).** Fixed: with the mic's input declared stereo-only, AudioFlinger opens it in stereo and
converts for Recorder's mono stream.

**Bluetooth (COMPAT #5): how far it got.**
- Try 1 (the boot's own power-on, 3 Mbaud) failed: frame errors from the firmware download on, and FIFO overruns
  (`oe:608`), most during the 192 KB controller dump that follows a timeout.
- Try 2 (a re-probe at 3 Mbaud) worked. The controller registered as `hci1` (the old `hci0` was still there when the
  re-probe registered the new one). Android's HAL asks for hci0 and takes the lowest higher index when hci0 isn't
  listed (AOSP `net_bluetooth_mgmt.cpp`): it logged "hci interface 1 found". gbos-btaddr's note "(not hci0:
  Android won't use it)" was wrong; boot 13's says the HAL takes it.
- gbos-bt then started the HAL (`start vendor.bluetooth-default`), and the stack, waiting since boot, picked it up
  0.4 s later. The notification was posted for user 10, the desktop's (event log, 01:58:31 logcat time).
- **The stack then set the chip up 22 times, and aborted each time**, until BluetoothManagerService gave up. Each
  abort is the stack's `abort_after_time_out` on an HCI command timeout, 7 s after the command:
  - **15 on `MSFT_OPCODE_INTEL` (0xfc1e)**, the Microsoft HCI extension. Mica's product `build.prop` has a block "from
    device/google/desktop/bluey/bluetooth.prop" (Google's desktop Bluetooth settings, for Intel controllers):
    `bluetooth.core.le.use_msft_hci_ext=true`, `bluetooth.hci.msft_vendor_opcode=64542` (0xfc1e). The QCA6174 doesn't
    know that vendor opcode. In AOSP, `hci_hal_android.cc`'s `getMsftOpcode()` returns the sysprop
    `Hci::msft_vendor_opcode()` (`bluetooth.hci.msft_vendor_opcode`, in this stack's `libbluetooth_jni.so`), and
    `msft.cc` skips the extension when it's 0. Fix (boot 13): `gbos-system.rc` sets it to 0 on the Duet at early-init,
    which overrides build.prop (proven by boot 12's `vendor_capabilities.enabled=false`). `use_msft_hci_ext` isn't in
    this stack's native library or the Bluetooth app's dex.
  - **7 on Read Local Supported Commands (0x1002)**, the first command with a long reply (71 bytes): the reply lost
    bytes. Each of those 7 setups has a "Frame reassembly failed (-84)" 0.12 s after "QCA setup on UART is
    completed", and the 15 others have none there. Every setup also has 1–2 frame errors during the firmware download,
    which btqca survives. The kernel logged ~15 lines in the 2 s around each command, the same around good and bad
    ones: no log burst to blame.
- The last setup (418 s) failed in the firmware download itself ("Failed to send TLV segment (-4)").

**A2DP offload.** Mica's build.prop also sets `bluetooth.a2dp_offload.supported=true` and `.disabled=false`. Nothing
in our image reads those bare names: the stack (`libbluetooth_jni.so`) and the audio policy
(`libaudiopolicycomponents.so`, `libaudiopolicyenginedefault.so`) read `ro.bluetooth.a2dp_offload.supported` and
`persist.bluetooth.a2dp_offload.disabled`, both unset. So A2DP offload is off already, which the emulator's
software-only Bluetooth audio provider needs. No change.

**The lost bytes: what's known, and boot 13's test.**
- ChromeOS runs this link the same way: its kernels' `mt8183.dtsi` (chromeos-5.10, 6.1, 6.6) have no UART DMA
  (`apdma`), and ChromeOS 6.6's `&uart1` node (pins, the wakeup interrupt, the Bluetooth child, `firmware-name`) is
  identical to ACK 6.12's. 8250_mtk.c is identical between 6.12 and 6.18. RTS/CTS is wired (GPIO 47/46 muxed to
  URTS1/UCTS1) and enabled in hardware (EFR).
- The 8250 core sees an ST16650V2: a 32-byte FIFO, interrupt at 16 bytes. At 3 Mbaud that leaves ~53 µs to start
  emptying it. The CPUs' idle states: `cpu-sleep` (exit 200 µs) and `cluster-sleep` (exit 400 µs). The GIC sends the
  UART's interrupt to CPU 0 by default.
- **Boot 13's test:** `gbos-bt.sh qos`, before hci_uart loads, sets CPU 0's `pm_qos_resume_latency_us` to 100: the
  cpuidle governors (menu, teo) then never pick a state that takes longer to wake from, so CPU 0 stays in WFI. The
  main run pins the interrupt to CPU 0 once `/proc/irq` has it (the UART's first open, at hci_uart's probe).
  info.txt records the result (`vendor.gbos.bt.qos`), each idle state's entry count for CPU 0 and for CPU 1 (no
  limit, the control), and the interrupt's per-CPU counts; `thermal.txt` adds the UART's error counters each minute.
- **How to read boot 13:**
  - With the limit confirmed active (CPU 0's deep states not entered after it was set), a frame error ~0.1 s after
    "setup completed" followed by a 0x1002 timeout means it isn't idle latency. Next suspect: flow control or the
    chip's UART after the NVM is applied (auto-RTS not holding the chip, or the chip ignoring CTS).
  - No such errors and the stack staying up: latency it was. Then keep the limit, at the cost of CPU 0's deep idle
    (small next to the screen; suspend is off anyway).
  - With MSFT gone there will be fewer setups to sample: a failure leaves its own signature either way.
- gbos-bt's notification now says the chip is up and asks the user to turn Bluetooth on, instead of "ready":
  in boot 12, "ready" came before Android's stack had touched the chip.

**CPU heat (COMPAT #13).** `thermal.txt`, first 6 minutes: four zones (cpu-thermal, tboard1, tboard2, the battery).
cpu-thermal 40–63 °C (passive trip 68 °C), the boards 29–40 °C, battery 30–32 °C. Both clusters ran up to 1989 MHz;
every cooling device stayed at 0: no throttling. A longer session is needed for a verdict.

**Crashes.** Besides Bluetooth: mica's repair-mode app, twice (`BootCompletedReceiver`), removed in boot 13.

**SELinux (COMPAT #12).** 1385 denial lines (each appears in the kernel log and logcat; a permissive boot logs each
kind once, so these are samples). Fixed in boot 13's policy:
- The display's DRM device: boot 11 named it `mediatek-drm.8.auto`, boot 12 `mediatek-drm.10.auto` (same kernel):
  the number is given at probe time. genfscon matches by string prefix (`security/selinux/ss/services.c`:
  `strncmp` over the rule's length; the longest rule wins), so the label now goes on `.../mediatek-drm`.
  info.txt's probe globs it.
- Wakeup sources: the device-bound ones info.txt listed (PMIC RTC and its alarm timer, the EC and its children,
  both batteries, USB, `wifi-wakeup`) as `sysfs_wakeup` (system_suspend reads them).
- The EC's extcon (USB-C) as `sysfs_extcon`; the pen battery (the touchscreen's HID power supply; system_server polls
  its `status`, 98 denials) as `sysfs_batteryinfo`; the ADC's IIO device as `sysfs_iio_devices` (the sensors HAL
  reads every IIO device's name).
- The platform's policy lets each of those readers read those types (`sesearch` on our compiled policy).

Open, for the enforcing boot:
- `vendor.desktop.snapshot_collector.*`: mica labels it in its system_ext policy (which we don't ship; our
  system_ext policy is the emulator's), for its `snapshotservice` domain; here the app is a plain `priv_app`, so its
  sets and apps' reads hit `vendor_default_prop`.
- wpa_supplicant's `setuid`/`setgid`: the emulator's rc runs it as `user root`; AOSP's runs it as `wifi`.
- Lookups of services only real Googlebooks have (`IDesktopPowerChargeControl`, `IGoogleBattery`,
  `IWirelessCharger`), platform_app reading `bluetooth_finder_prop`, init's debugfs writes, `native_app_zygote` setting
  `zygote.zygote_next.server_ready`: to sort into harmless and not.

## Printing: mica's print service needs ARMv8.1 (Dec 7, COMPAT #31)

COMPAT #31 had it wrong. Mica's print service is `IppPrintService` in **system**/app (not system_ext), and mica has no
AOSP `BuiltInPrintService`. Ours, the emulator's system, has `BuiltInPrintService` (AOSP's "Default Print Service":
IPP Everywhere and Mopria printers on the network), `PrintSpooler` and `GooglePrintRecommendationService`. So
network printing should work already: untested.

`IppPrintService` (51 MB, platform-signed) loads two JNI libraries from `/system/lib64`, `libippusb_bridge_jni.so`
(IPP over USB) and `liblegacy_print_jni.so` (older printers through PPDs and CUPS filters). With their dependencies,
22 libraries ours lacks. The 33 shared ones differ by hash but export the same symbols (the Rust dylibs' mangled
hashes included: same crate versions and toolchain), so they would link. But three of the 22 use LSE atomics without
the outline-atomics guard (`isa_realhits.sh`): `libqpdf.so` 4499, `libcupsfilters.so` 459, `libusb.so` 15. The Duet's
cores are ARMv8.0: SIGILL. So copying it needs those three built for ARMv8.0 first.

## Boot 13 checked under QEMU; the desktop service apps; speed (Dec 8)

**Boot 13's image, a cold permissive boot** (25 min to `boot_completed`; the first try was stopped by a host
reboot):
- No Cell Broadcast or repair-mode packages. 0 Java and 0 native crashes, system_server started once, the network
  stack running, nothing logged about Cell Broadcast.
- `vendor.gbos.bt.qos`: "CPU 0 wake-up limit [100] us; irq none on CPUs [not yet requested]" (QEMU has no QCA UART,
  so no IRQ to pin); CPU 0's `pm_qos_resume_latency_us` reads 100. `bluetooth.hci.msft_vendor_opcode` is 0.
- info.txt: the thermal lines are empty under QEMU (no zones), as the glob guards intend. The idle-count lines read
  "cpu0 ; cpu1 ;": QEMU's CPUs have no cpuidle states. thermal.txt has the new UART column.
- Settings and its battery page (`PowerUsageSummaryActivity`) open for user 10. Saved as the warm snapshot.

**Tips, Task Manager and the battery page (COMPAT #29).** The user (Dec 8): all three crash on the Duet.
- Task Manager crashes at launch under QEMU too: "Failed to bind to
  vendor.google.desktop.serviceability.VendorServiceabilityService", as in boot 8. Tips launched without crashing;
  boot 8's Tips crash came later, in its perk-redemption code, through the same service.
- That service is Google's, not Dell's: mica's vendor priv-app `vendor.google.desktop.serviceability`. Java only
  (261 KB), sharedUserId `android.uid.system`, platform-signed, no permissions requested. It answers questions
  about the hardware from /sys and /proc (CPU, block devices, battery, thermal, wireless), and asks mica's
  `dev_config` for the sound card's name (handled if missing). It defines `BIND_SERVICEABILITY_SERVICE`
  (`system|signature`), so the privileged Tips and the platform-signed Task Manager may bind it. On mica it runs
  in its own SELinux domain (`serviceability`, vendor_seapp_contexts); here it'll be `system_app`.
- Fix: `vendor.sh` 5b copies it, re-signed with our platform key (or its system uid wouldn't match the framework).
- The battery page didn't crash under QEMU, and Settings logged nothing pointing at one. The Duet's crash needs
  its logs: likely something only real hardware reports (the battery, the charger, the EC).

**Speed: what the logs say (COMPAT #34, #35).** The user asked whether Googlebook could beat ChromeOS on the Duet,
and about overlay planes, power and thermal HALs, and SVS.
- **Apps aren't compiled.** The 193 built-in packages were never compiled ahead of time in any logged Duet boot
  (boots 8, 10, 11, 12): every boot-time dexopt (reason first-boot or boot-after-ota) used `verify`, so they run on
  the interpreter and JIT. Real Googlebooks ship them precompiled; mica's precompiled code is cortex-a55 (LSE), so
  graft dropped it. Background dexopt (idle and charging) never ran in a logged session, and every update discards
  compiled code anyway. Play installs are compiled at install (boot 8: the Play Store's update and ChatGPT,
  `speed-profile`). The framework is compiled on the device by odrefresh ("artifacts are VALID").
- **Video decodes on the CPU.** The codec list is the emulator's (`c2.android.*` software decoders; `c2.goldfish.*`
  need the emulator's host). The kernel's MediaTek decoder driver is off. ChromeOS decodes in hardware.
- **The thermal HAL** is AOSP's example: a fixed 30.1 °C skin and 30.2 °C battery. Android's own thermal throttling
  never triggers, which suits a user who prefers speed to a cool device (Dec 8). A real thermal HAL would add
  throttling, not speed. The kernel's trips (68 °C passive) still apply: boot 12 never reached them in 6 minutes.
- **The power HAL** is AOSP's example too: touch and app-launch hints do nothing. A real one raises CPU floors for
  them, a speed gain.
- **Composition:** drm_hwcomposer's `client` backend: the GPU composes every frame. Overlay planes would take
  video and static layers off the Mali.
- **SVS** lowers voltage at the same frequency: less heat and power, no speed gain while nothing throttles.

**Boot 13b's image, warm QEMU boot** (6.5 min): mica's serviceability app installed from `/vendor/priv-app`
(re-signed); Task Manager opened for user 10 and kept running, 0 crashes (it crashed at launch under boot 13's image).
`gbos-dexopt` (20 minutes after boot on the Duet: boot 13's Bluetooth idle-state test needs idle CPUs first) logged "skipped: not a Duet" (the device tree is QEMU's). ART Service's `dumpsys package dexopt` prints
`[status=<filter>]` per package; on this uncompiled guest: 78 `verify`, 5 `unknown`. The image also carries the
kernel with sdhci-pci and Terminus 16x32, and Android's console pinned to 8x16.

## The eMMC installer under QEMU (Dec 8)

`scripts/test_installer.sh <action>`: our kernel, the installer's initramfs, the installer image as a SCSI disk, and
a 32 GiB QEMU `sd-card` on `sdhci-pci` standing in for the eMMC (`mmcblk0`, as on the Duet).
- **Install** (55 minutes under TCG; the payload check reads 9.3 GiB, then every write is read back): the new
  table checks out (`sgdisk -v`: no problems; KERN-A priority 15, tries 15, successful), and KERN-A, vbmeta and
  metadata on the target match the payload's sha256. Found on the way: this busybox has no `mountpoint` applet; exFAT
  volume labels hold 11 characters ("GBOS-DUET"); Azure's host kernel has no exFAT (exfat-fuse on a loop device);
  an SD host says "removable" (test mode accepts it).
- **Booting it** (`GUEST=emmc scripts/run_qemu.sh`): first-stage init found the disk through KERN-A's GUID ("Boot
  device …/mmc0:4567 found via partition UUID"), mounted metadata, and mapped every logical partition. liblp takes
  the 7 GiB super image in the 12 GiB partition as is.
- **`/data` came out 8 MiB.** The installer's userdata payload was an 8 MiB ext4, meant to make Android format the
  partition. fs_mgr (AOSP `fs_mgr.cpp`, `mount_all`) does this instead: a filesystem that mounts gets metadata
  encryption *in place*, at its own size; only a partition that fails to mount, is "wiped" (libcutils
  `partition_wiped`: its first 4 KiB all 0x00 or all 0xFF) and is marked `formattable` in the fstab gets formatted,
  at full size. Our fstab's `/data` had no `formattable`, which is why an all-zero userdata had looped
  (`build_usb.sh`'s note): it went to `cryptfs mountFstab`, which needs a key that doesn't exist yet. The live stick
  avoids both with a full-size empty ext4 (encrypted in place). With 3.4 MiB, dex2oat and the package cache failed
  ("No space left on device"). Fix: `/data` is `formattable` (vendor.sh), and PAYLOAD-DATA is 8 MiB of zeros.
  Normal boots don't change: an encrypted userdata doesn't mount raw, and its ciphertext is never all zeros.
- **Copy logs** (against that disk): the eMMC's boot folder (logcat, kernel, thermal, info) arrived in a
  `logs-<date>` folder on the stick's exFAT partition, read back on the host.
- **The rerun** (`/data` formattable, PAYLOAD-DATA zeros): first-stage logged "mmcblk0p6 is wiped and /data ext4 is
  formattable. Format it."; `/data` came up at 17 GiB. QEMU's SD card is too slow to finish Android's first boot
  (about 5 MB/s; at 58 minutes system_server still wasn't up, the console barely answered): `run_qemu.sh` gained
  `EMMC_BUS=scsi`, the same disk on virtio-scsi. From there the installed system booted to the desktop (55 minutes
  with another guest sharing the host; user 10, no crashes, `super` from the installed disk, 17 GiB `/data`).
- **Update** (over the installed, booted disk; 46 minutes): userdata's first 4 KiB and the whole metadata partition
  hash the same before and after; KERN-A back at priority 15, KERN-B at 0. Booted afterwards (6.5 minutes): a
  file written to `/data` after the install was still there, no crashes, user 10.
- **Permissive:** KERN-A 10, KERN-B 15 with one try. KERN-B is KERN-A's copy while the live image is permissive.
- **Built in, as the installer needs** (no modules in its initramfs): eMMC host, xHCI, USB storage, keys, the
  display path, fbcon, exFAT, ext4 (`kernel/out/.config`).
- **The menu with real keys** (`test_installer.sh menu`, virtio keyboard through QEMU's monitor): all checks pass,
  including the safety ones (a short press on Install cancels and nothing is written; a 2.5 s press starts it). The
  first version of the test died silently: `grep -c` exits 1 when it counts 0, and `set -e` ended the script.
- **First start after an install:** formatting `/data` took 10 s (mke2fs) and 13.6 s in all under QEMU (17.9 GiB,
  virtio-scsi). The Duet's ~100 GiB takes longer, and there's no boot animation: the install briefing must ask for
  15 minutes of patience.

## The libperfmgr power HAL under QEMU (Dec 8)

The kukui port's HAL (vendor.sh step 9b) started at late-fs in `hal_power_default`, parsed our powerhint.json
(5 nodes, 9 actions), registered `IPower/default` version 6, and never restarted. After boot, its dump counted the
framework's hints (INTERACTION 4, LAUNCH 2). Its warnings are optional features ("PreferIdleSet" task profile, the
fb idle-state path).
- **QEMU has no cpufreq or devfreq:** every node write failed, and libperfmgr retries a failed write every 500 ms,
  forever (FileNode::Update), logging five lines each time (2855 lines by the end) while holding the looper's lock.
  On the Duet the writes succeed and the looper sleeps. QEMU now gets stand-in files (`/dev/gbos-power/*`, via
  `vendor.powerhal.config=powerhint-qemu.json` when `ro.boot.hardware.vulkan=pastel`, which only run_qemu.sh sets).
- **system_server restarted once** in that boot (two guests sharing the host's 4 cores): its watchdog killed it
  after the main thread spent 184 s in one message, during an app launch, and the trace shows that thread in
  `PowerManagerService.nativeSetPowerMode`. But at the dump it had already returned from the native call (it waited
  in `artJniMethodEnd` for the runtime), and no thread was in a power HAL call. The HAL's `setMode` is oneway; only
  the first `isModeSupported` per mode is synchronous. So CPU starvation is likelier than the HAL. The check: a
  single-guest boot with the stand-ins.
- **The single-guest check** (boot 14's image with the stand-ins, alone on the host): boot completed at 25.8
  minutes as usual, no crashes, no watchdog, system_server started once, the HAL running with no restarts and no
  failed writes. That changed two things at once (no second guest, and the stand-ins stopped the retry loop), so
  the stress test below separates them. The hints move the limits (read from the stand-ins and the
  HAL's node table): idle 793/793 MHz, GPU 300 MHz; a swipe: little 1716, big 1989, GPU 800; a cold app launch: all
  three at full speed for its duration (requests expire after 5 s). During boot the framework also sent
  EXPENSIVE_RENDERING 27 times (GPU floor 800 MHz while it lasts).
- **The retry loop, stressed** (boot 14's warm snapshot alone; a hammer of 12 cold launches of three apps, each
  followed by a swipe, about 13 minutes per phase): A, stand-ins: no failed writes, no crashes. B, the real
  `powerhint.json`, so every write fails as on a Duet with wrong paths: 1305 failed writes, no watchdog, but
  SystemUI died and three apps got DeadSystemException, among many ANRs. C, stand-ins again: no failed writes, yet
  25 ANRs, a SystemUI crash and three persistent-process deaths. B and C are alike: the ANRs come from the guest
  being overloaded after an hour of this (load average about 50 on 4 vCPUs; SurfaceFlinger and system_server had
  33 and 30 minutes of CPU), not from the loop. The loop itself is cheap: the HAL used 14 s of CPU in 17.7 minutes.
  What it does cost is log space: five lines every 500 ms cut the main log buffer to its last 4 minutes. So on the
  Duet a wrong path wouldn't hang the system but would flood the logs; the two-guest restart was most likely
  overload too, though that can't be proven after the fact.
- **The paths on the Duet:** boot 12's info.txt lists cpufreq `policy0` (CPUs 0–3) and `policy4` (CPUs 4–7), both
  schedutil, 793–1989 MHz, and the cooling device `devfreq-13040000.gpu` (panfrost registers devfreq cooling under
  the devfreq device's name, so `/sys/class/devfreq/13040000.gpu` exists). All five nodes the config writes exist.
  The HAL runs as root (its rc), so ownership doesn't matter. For the enforcing pass: a denied write puts the loop
  (and the log flood) back, so zero `hal_power_default` denials is part of that checklist, and the QEMU stand-ins
  in `/dev` (labelled `device`) need a label then.
- **The rebuilt boot 14 image** (early power HAL block in info.txt), cold under QEMU: boot completed at 27 minutes;
  5 minutes later info.txt had "Power HAL at 1900 s: [running], exits: 0, config [powerhint-qemu.json], failed node
  writes so far: 0", the five nodes MISSING (QEMU has none; on the Duet they hold the values) and no devfreq devices.
- **The HAL's denials (permissive, so allowed; for the enforcing pass):** the QEMU stand-ins (`device` label, QEMU
  only); `find` on `android.hardware.thermal.IThermal/default` plus binder `call`/`transfer` to
  `hal_thermal_default` (libperfmgr subscribes to thermal status); `find` on `android.frameworks.stats.IStats/default`
  (`fwk_stats_service`, its atom reporting). Enforcing needs the thermal pair (a binder_call both ways: the thermal
  HAL calls back) and either the stats pair or a dontaudit.


## Overlay planes: drm_hwcomposer's generic backend (Dec 8, boot 15 image)

- **What changes:** `vendor.hwc.backend_override=generic` (was `client`) and `vendor.hwc.drm.scale_with_gpu=true`
  (vendor.sh step 6), plus `kernel/patches/0006` (the kukui port's MT8183 1×1 minimum framebuffer: the status bar is
  42 px wide in panel orientation, and with the 64×64 default AddFB2 refused it, "drmhwc: could not create drm fb
  -22" in our boot logs). Our Cuttlefish drm_hwcomposer has the generic backend and both properties (its strings).
  MT8183's main display path has OVL0 (4 layers) and OVL_2L0 (2): up to six planes the display controller blends
  while scanning out, instead of the Mali drawing every pixel of every frame.
- **QEMU (cold boot, alone):** boot completed at 1615 s (boot 14: 1616 s); no crashes, system_server once, the
  composer never restarted. A single full-screen layer (the setup wizard) went to the plane directly (DEVICE; GPU
  pixel work 0 of 27.6 M units). Settings' two panes: both CLIENT, since virtio-gpu has one primary plane (plus a
  cursor plane); drm_hwcomposer's counters: 532 frames, 7 failed *test* commits (a plane assignment the kernel
  refused; those frames went to the GPU instead), 0 failed commits, 6 flattened (idle) frames. The screenshots are
  right. QEMU can't show the gain: that needs the Duet's six planes.
- **The evidence on the Duet:** info.txt's compositor lines (5 minutes after boot and in the late block): the
  layers' composition at that moment, drm_hwcomposer's counters since boot ("Pixel operations [TOTAL / GPU]" is the
  GPU's share; the kukui port measured 91% before its fix) and refused framebuffers (should be 0 with patch 0006).
- **What can go wrong:** the generic backend checks each plane's properties (formats, rotation, blending, alpha)
  and sends a layer the plane can't show to the GPU, so a missing feature costs speed, not the picture. Rotated
  layers (MT8183's OVL does 0° and 180° only) and scaled ones go to the GPU. A plane that accepts a layer but shows
  it wrong would be a kernel or driver bug: the briefing asks for flicker, stale bars, wrong colours, see-through
  windows. The way back is boot 14's image (an update keeps the data).
- **Translucent pixels will blend wrong (checked Dec 8, expected on the Duet):** MT8183's OVL can't blend
  premultiplied alpha: MediaTek's own 2024 series ("Fix degradation problem of alpha blending", Jason-JH Lin, tested
  on MT8173/8183/8186) removed `blend_modes` for MT8173 and MT8183, so their planes have an `alpha` property but no
  `pixel blend mode`, and the driver blends per-pixel alpha as coverage (`mtk_ovl_fmt_convert`: `blend_mode` stays
  COVERAGE unless the SoC lists PREMULTI). drm_hwcomposer's `DrmPlane::IsValidForLayer` accepts premultiplied (and
  opaque) layers on a plane without that property, because KMS's default is premultiplied, and Android's layers and
  its client target are premultiplied. So a partly transparent pixel on a plane is multiplied by alpha twice: a
  white pixel at alpha a shows a² instead of a (at a = 0.5, 25% too dark). Opaque and fully transparent pixels are
  exact; black is exact (shadows). What shows: darker anti-aliased edges of light icons and text over dark
  backgrounds, light see-through panels greyer. The kukui port runs krane this way. Doing it right means sending
  every non-opaque layer to the GPU, which needs drm_hwcomposer rebuilt (ours is Cuttlefish's prebuilt APEX; no
  property controls it) and in desktop mode keeps little more than the wallpaper on planes (freeform windows have
  rounded, so non-opaque, corners). The boot 15 briefing asks the user whether it's visible and whether it bothers
  them.
- **Plane types on the Duet:** `mtk_crtc_plane_type()` makes the CRTC's first plane primary, the last cursor and
  the rest overlays: with OVL0 + OVL_2L0 that's 1 primary, 4 overlay, 1 cursor (the mouse pointer).
- **The user's crashes, retried on boot 15's warm snapshot (Dec 8):** no repro, and inconclusive. Before the switch to
  user 10 the battery pages were refused ("intended for user 10, but it's not allowlisted for USER_SYSTEM (which is
  the current user)"). `am switch-user 10` then loaded the guest to 40, and system_server's finalizer watchdog killed
  it (`ApkAssets.finalize() timed out after 10 seconds`): the other nine crashes were DeadSystemException. On the
  Duet the battery page and Tips need boot 13b's logs.


## Boot 13 on the Duet: Bluetooth and printing work; the battery page's crash explained (Dec 9)

The user: "this is for boot 13 and not 13b. Bluetooth worked and printing works too". Logs:
`build/duet-logs/boot13-20261208`, with two sessions on the stick:
- **`boot-00004` (Dec 7 18:39, 17 min) is boot 12's image again**, its second session: `bluetooth.hci.msft_vendor_opcode`
  is still 64542 and info.txt has no CPU-0 limit lines.
- **`boot-00005` (Dec 8 01:58, 9 min) is boot 13**: the opcode is 0 and the limit is in place. The kernel is the same
  build (#8, Dec 7 09:21): 13b is the first image with a new kernel.

**Bluetooth (COMPAT #5): works.**
- Boot 13 sets `pm_qos_resume_latency_us` = 100 on CPU 0 before `hci_uart` loads, and pins the UART's interrupt there
  (`gbos-bt.sh qos`).
- **The boot's own power-on worked at once** (try 1, 3 Mbaud). In every earlier boot it had failed: boots 10, 11 and
  12, and boot 12's second session.
- The stack set the chip up 3 times (Bluetooth off and on). There was no frame error after any "setup completed", no
  command timeout, and no abort: with the Microsoft extension off, the 0xfc1e timeouts are gone.
- The user turned Bluetooth on from the quick settings, and the keyboard connected through uhid.
- CPU 0's idle counts confirm the limit held. Its `cpu-sleep` and `cluster-sleep` counts stayed at 505 and 10363 from
  18 s to the end of boot (74 s), while CPU 1's kept rising.
- **Boot 12's second session is the control.**
  - Tries 1 and 2 (deep idle on) lost bytes: `oe:2`, then command timeouts on 0x0c14 and 0x1002.
  - Try 3 turned every core's deep idle states off (boot 12's ladder), and those stayed off for the session.
  - After try 3, the stack set the chip up 75 more times, still aborting on the Microsoft extension. Across those 75
    setups there were 0 frame errors after "setup completed" and 0 command timeouts. Boot 12's first session, with
    deep idle on, lost bytes in 7 of its 22 setups.
- So the lost bytes were the UART's CPU waking too slowly from `cpu-sleep` (200 µs) or `cluster-sleep` (400 µs). The
  receive FIFO's interrupt comes at 16 of 32 bytes, about 53 µs at 3 Mbaud.
- **One overrun remains.** In boot 13, thermal.txt's last line shows `oe:1`, between 432 and 493 s, and the stack
  logged one "Unhandled event of type Unknown EventCode(0x00)" at that time. That was with the keyboard connected,
  and the stack carried on.
  - CPU 0 takes every device interrupt (the GIC's default), so a long handler or softirq there can still delay the
    UART's interrupt by more than 53 µs.
  - If a key ever repeats by itself (a lost key-release), there are two next steps. One: move the UART's interrupt to
    another core, with the limit on that core. Two: lower the receive trigger level (`rx_trig_bytes`, if 8250_mtk
    exposes it), so the interrupt comes earlier.
- The retry ladder (lower speeds, deep idle off) stays until 13b confirms the first try again. Then it goes, under the
  remove-fallbacks rule.

**Printing (COMPAT #31): works.**
- Chrome's print dialog → PrintSpooler → Android's `BuiltInPrintService` (`com.android.bips`), which found the printer
  by mDNS.
- The job went queued → started → blocked (briefly) → started → completed in 41 s. An earlier job was cancelled.
- Logged on the side: the print-plugin recommendation service (`com.google.android.printservice.recommendation`) isn't
  found for user 10. That's harmless: it only suggests plugins.

**The user's crashes (COMPAT #29) are all in boot 12's second session.** Boot 13's session has 0 Java crashes,
0 native crashes and 0 ANRs, and none of these apps was opened in it.
- **Tips** (once) and **Task Manager** (once): `RemoteException: Failed to bind to
  vendor.google.desktop.serviceability.VendorServiceabilityService`, as expected. Boot 13b adds the app.
- **The battery page** (3 times, Settings): `NullPointerException ... UsbManager.getDeviceList() on a null object
  reference`.
  - It comes from `com.google.android.settings.fuelgauge.reversecharging.ReverseChargingBasePreferenceController.updateUsbDevice`,
    called from `onStart` while `PowerUsageBase` starts.
  - `getSystemService(UsbManager)` is null because Android's USB service never started on the Duet: there's no
    `StartUsbService` in any Duet log.
  - SystemServer starts `UsbService` only when the device declares `android.hardware.usb.host` or
    `android.hardware.usb.accessory`, or on an emulator (`ro.boot.qemu=1`, which QEMU's command line sets). That's why
    the page never crashed under QEMU.
  - Our vendor is the emulator's and declares neither. mica's vendor declares both, and no file in any of our
    partitions marks them unavailable.
  - Fix (boot 14's image): declare `android.hardware.usb.host`, which the Duet has. Not `usb.accessory`: the Duet has
    no USB gadget configured.
  - This also gives apps the USB host API (`UsbManager.getDeviceList`, permission prompts).
- Boot 12's session also had the repair-mode crash (removed in 13) and the Bluetooth app's crashes from the Microsoft
  extension (fixed in 13).

**SELinux (COMPAT #12), boot 13, permissive.**
- 257 denial lines in the kernel log, about 50 kinds, against boot 12's 1385 lines. None is Bluetooth's: the HAL,
  pairing and the keyboard all ran. The rest is listed in COMPAT #12.
- The labels line: `iio:device0` now has its own type.
- Two power-supply `status` files are still plain `sysfs`: the EC's charger and the smart battery. Nothing was denied
  reading them in permissive.
- system_server now reads the pen's battery as `sysfs_batteryinfo` (boot 13's label), and needs a rule for it.

**Heat (COMPAT #13).** Over 9 minutes:
- cpu-thermal read 42–60 °C.
- Both clusters reached 1989 MHz.
- Every cooling device stayed at 0.

**The colour-mode line, every frame.**
- SurfaceFlinger logs "map unknown (BT709 sRGB Full range)/(Unknown RenderIntent) to default color mode" up to 60
  times a second while the screen changes: 9,906 lines in boot 13's 9 minutes, about 7% of the main log. It has
  appeared in every Duet boot since 7.
- `persist.sys.sf.native_mode` is 256, a vendor colour mode. mica's product overlay `FrameworkDesktopOverlay.apk` sets:
  - `config_availableColorModes` = [0, 256];
  - `config_mappedColorModes` = [0, 256, 0, 0].
  These were read with a small resources.arsc reader, because aapt 1 can't parse Android 17's sparse and compact
  entries.
- framework-res's own defaults are [] and [0, 1, 2, 3].
- With a vendor mode, SurfaceFlinger asks the display for render intent 256. drm_hwcomposer doesn't offer it, so the
  lookup falls back to the native mode and logs, every frame. The picture is the native one either way.
- How the Duet got 256 isn't in the logs. The default would be Natural (0) unless a setting chose otherwise, for
  example "Boosted" restored from a phone, which maps to 256.
- Deferred. The fix is Natural (0) as the mode: `settings put system display_color_mode 0` per user, or our own overlay
  with `config_availableColorModes` = [0]. It isn't a speed item, and it doesn't belong in an image that's already
  built.

**Log volume.** Boot 13's main log filled 3 files (about 138,000 lines) in 9 minutes, without an app crash. The biggest
sources:
- the Play Store (Finsky, about 15,700 lines);
- the colour-mode line above;
- `XmlUtil` errors (8,852 lines, a resource not found in a Google app);
- system_server clearing app code caches after the update's new fingerprint (648 calls, 7,800 lines);
- SetupWizard (4,908 lines).

**Boots 14 and 15 rebuilt with the fix (Dec 9).** `scripts/vendor.sh` step 3b declares `android.hardware.usb.host`
(`9ad7ec4`). Both held images come from that one tree:
- **Boot 14** is built with `GBOS_HWC=client`: the client backend, as in its Dec 8 build.
- **Boot 15** uses the default, the `generic` backend.

Patch 0006 is in both kernels. On 14 it does nothing, because the client backend's only framebuffer is the full
screen.

Warm QEMU checks:
- **Both images:** `pm list features` lists `android.hardware.usb.host`; `dumpsys usb` answers, with its host
  manager; the power HAL runs; 0 crashes.
- **Boot 14** also logged `StartUsbService`. Under QEMU that proves nothing new, since the emulator path starts the
  service anyway.
- **Boot 15:** the generic backend, 0 failed commits, 0 refused framebuffers.

Archives and shas: handoff.md.

**Does the USB service reopen adb? No (checked Dec 9, before sending 14).** Boot 14 is the first Duet boot with
`UsbService`, whose device manager sets `sys.usb.config`, and init's `init.usb.rc` starts adbd for configs that
include `adb`. adb gives root without a key (`ro.adb.secure=0`), so this matters (COMPAT #1).
- **No USB gadget can come up.** The kernel builds the Duet's controller host-only: `CONFIG_USB_MTU3_HOST=y`, from
  `kernel/duet.config`. Boot 13's kernel log shows "mtu3 11201000.usb: dr_mode: 1" (host) and the xHCI host. No UDC
  registered (no "udc" line), so there is nothing a gadget config could bind to.
- **Whether adbd starts isn't up to UsbService.** Android's adb service, which already runs, starts it from the
  `adb_enabled` setting. That setting comes from `persist.sys.usb.config`, which `gbos-system.rc` pins to `none` at
  zygote-start (boot 10). `UsbDeviceManager` only adds `adb` to the USB functions when adb is already enabled.
- **If someone turns USB debugging on**, adbd still listens on `vsock:5555` only (`service.adb.listen_addrs`, boot
  10), as before.
- info.txt's adb line is written at boot completion, after system_server has started UsbService, so boot 14's logs
  will show adbd's state.

## Boot 13b on the Duet: Tips and Task Manager work; Task Manager wants mica's procfs reader (Dec 9)

The user: "13b both apps working thank you". Logs: `build/duet-logs/boot13b-20261209`. The stick was written fresh, so
its log partition starts again at `boot-00001` (Dec 9 08:33, 9 minutes; a first boot with setup). The kernel is 13b's
(#10, Dec 8 02:15; `fbcon=font:VGA8x16` on the command line).

**Tips and Task Manager (COMPAT #29): work.**
- Both opened (Tips' deep link and hub, then Task Manager's main activity).
- 0 Java crashes, 0 native crashes, 0 ANRs in the session.
- No "Failed to bind to ...VendorServiceabilityService": mica's serviceability app does its job.
- **Task Manager also wants mica's procfs reader.**
  - It asked servicemanager for `com.google.android.desktop.procfs_reader.IProcfsReader/default` 164 times
    ("Waited one second ... is service started?"), and `ctl.interface_start` was refused, because nothing declares it.
  - It then read `/proc/stat` itself (`system_app` → `proc_stat`, denied under enforcing).
  - The service is mica's system_ext `com.google.android.desktop.procfs-reader`: a lazy AIDL service in Rust, `user
    system`, `group system readproc`. It needs `libprocfs_reader.dylib.so`, `libprocfs_reader_aidl.dylib.so` and the
    Rust runtime dylibs (tokio, binder_rs, log_rust, logger, std).
  - It has a domain in mica's `system_ext_sepolicy.cil` (no VINTF entry, checked Dec 9: a plain system service). We ship neither.
  - To add it: the files, an ARMv8.0 check (`isa_realhits.sh`), the VINTF fragment, and a domain in our policy.
    What Task Manager shows without it is the user's call: they said it works.

**Bluetooth (COMPAT #5).**
- The first try worked again: 2 of 2 boots with CPU 0's limit.
- The stack set the chip up twice, with no frame error after setup and no timeout.
- thermal.txt's UART column stayed empty: no overruns in 9 minutes.
- The keyboard wasn't paired again on this fresh stick.
- So gbos-bt's other tries (re-probes at lower speeds, every core's deep idle off) can go in the next image built.

**App compilation (COMPAT #34): not run.** `gbos-dexopt` waits 20 minutes after boot, and the session ended at
9 minutes. It runs in boot 14 for the first time. Boot 14's briefing splits the user's judgement in time: the power
manager in the first 15 minutes, then the apps again after the compilation.

**Heat (COMPAT #13).**
- First-boot work (package scan, setup, dex verification) took cpu-thermal to 80 °C at 3 minutes. Both CPU
  clusters' cooling devices were at 1 in that minute's sample: the first throttling seen on the Duet.
- From 5 minutes it was 48–65 °C.

**SELinux (COMPAT #12).** 202 kernel denial lines. These are boot 13's kinds, plus:
- `system_app` (Task Manager) reading `proc_stat`, and its `IProcfsReader` lookup;
- the first boot's writes to `/data` by `secure_element` and a `priv_app` (`system_data_file`);
- `platform_app` searching `system_data_file` (AOSP's `bug=b/306090533`).

**The procfs reader can run on the Duet (static checks, Dec 9).**
- `isa_realhits.sh`: 0 unguarded LSE or RCpc instructions in the binary or in `libprocfs_reader.dylib.so`.
- `symcheck.py` against our staged system (the emulator's Rust runtime dylibs, which aren't byte-identical to
  mica's), plus mica's two procfs libraries and bionic from the runtime APEX: every symbol resolves. The two builds
  use compatible Rust crates, as `libdesktop_power_jni` already shows.
- For boot 16, the files are:
  - `system_ext/bin/com.google.android.desktop.procfs-reader`, plus `procfs-reader.rc`;
  - `system_ext/lib64/libprocfs_reader.dylib.so`;
  - `libprocfs_reader_aidl.dylib.so`, from mica's system/lib64.
- Plus the VINTF fragment and the domain from mica's system_ext CIL.

## Task Manager's open apps, Diagnostics' battery health and CPU temperature (Dec 9; fixed in boot 16's image)

The user, after 13b: "Task manager doesnt show the apps open / Diagnostics doesnt show battery health and CPU temp".
All three causes were read from the apps' code (dexdump; Android 17's framework dex crashes dexdump, so the
framework side came from services.jar and from disassembling mica's `android.hardware.thermal-V3-ndk.so`).

**Task Manager** needs mica's procfs reader (13b's section). Boot 16's image adds it to system_ext (graft.sh) with
mica's own domain, types and rules (sepolicy/gbos.cil; platform names versioned). The policy compiles with every
neverallow check. The domain has to be `coredomain`: it runs a /system_ext file.

**Battery health.** Diagnostics' battery card (`BatteryCardKt`) shows percentage, cycle count, current, design
capacity and state of health.
- State of health is `BatteryManager.getIntProperty(10)`: the value lands in `BatteryInfo.stateOfHealth`, and the
  neighbouring calls (1, 2, 3) are CHARGE_COUNTER, CURRENT_NOW and CURRENT_AVERAGE, as in AOSP.
- The health HAL answers it from the first non-device-scoped battery's `state_of_health` file, else
  `health_index` (AOSP `healthd/BatteryMonitor.cpp`, read Dec 9). With neither, it returns 0 with status OK. It
  never computes one from charge_full / charge_full_design. The pen's battery (`scope` Device) is skipped.
- Mainline has no such property, so kernel patch 0007 adds a driver attribute to sbs-battery (`attr_grp`):
  CHARGE_FULL × 100 / CHARGE_FULL_DESIGN, rounded, at most 100, -ENODATA when either is unknown.
- QEMU check of the Android side: a fake power_supply tree bind-mounted over `/sys/class/power_supply` with
  `state_of_health` = 93, health HAL restarted: `service call batteryproperties 1 i32 10` (as system) returns 93.
  Before the restart, with no file: 0, status OK. The kernel attribute itself needs the Duet's battery.
- Design capacity and cycle count come from the serviceability app (`ServiceabilityManager.fetchBatteryInfo`) and
  the battery intent. The app reads the first `/sys/class/power_supply` entry that works. sysfs lists entries in
  kernfs hash order (checked against this host's `/sys/kernel` and `/sys/class/block`; `/sys/class/net` differs
  because it's salted by network namespace). The Duet's order is CROS_USBPD_CHARGER0, sbs-12-000b, then the pen.
  The charger comes first, but its missing `capacity` becomes `ReadNumberException`, which skips to the next
  entry. So the battery is read, and no rename is needed. Text fields (`manufacturer`, `model_name`, `status`)
  aren't caught that way. Boot 16's info.txt lists the supplies in directory order, with each battery's fields.

**CPU temperature.** Diagnostics calls `HardwarePropertiesManager.getDeviceTemperatures(CPU, CURRENT)`. It runs as
`android.uid.system`, so the permission check passes. system_server's JNI uses the AIDL thermal HAL (it links
`android.hardware.thermal-V3-ndk.so`).
- Ours was the emulator's example HAL. It reports two fixed values: skin 30.1 °C and battery 30.2 °C. It also
  reports skin "thresholds" of 30–36 °C, and Android computed a thermal headroom from those. It has no CPU sensor.
- mica's HAL (`thermal-service.pixel`) has 131 LSE/RCpc hits. kukui ships no thermal service. The NDK can't be
  downloaded here.
- `tools/gbos-thermal.c` is a C AIDL service. It declares the few bionic, liblog and libbinder_ndk functions it
  uses, has its own `_start` (what crtbegin_dynamic does: `__libc_init` with empty structors), and is linked by
  ld.lld against the image's own libraries. It is built for the `aarch64-linux-android` triple, which keeps x18
  free for the shadow call stack (0 uses), with `-march=armv8-a -mno-outline-atomics`: `isa_realhits` 0,
  `symcheck` OK.
- The wire format was checked in mica's NDK library:
  - transaction codes 1–12 (BpThermal: `mov w1, #n`), plus 16777215 (version) and 16777214 (hash);
  - Temperature: size, type, name, value, throttlingStatus;
  - each array element is preceded by int32 1 (`AParcel_writeStdVectorParcelableElement`).
  - The V3 hash (`4c4fc474…`) is the same in mica's library and the emulator's HAL.
- Choices:
  - every status is NONE, with no thresholds and no cooling devices. A status above NONE makes Android ask apps to
    slow down, SHUTDOWN powers off, and the user prefers speed;
  - callbacks are accepted and never called;
  - `forecastSkinTemperature` returns NaN rather than EX_UNSUPPORTED_OPERATION. ThermalManagerService's wrapper
    catches only RemoteException there, so an error would reach the app asking for its headroom.
- QEMU (Dec 9, by hand: the example HAL stopped, ours started with a fake Duet tree under /data/local/tmp):
  - thermalservice reconnected ("ThermalHAL AIDL 3 connected") and listed cpu-thermal 80.123 (CPU), tboard1/2
    (UNKNOWN) and sbs-12-000b 36.5 (BATTERY);
  - `service call hardware_properties 1 s16 android i32 0 i32 0` as system returned [80.123] (float bits
    0x42a03efa), BATTERY [36.5], and the throttling thresholds empty;
  - direct calls: version 3, the hash, NaN forecast, empty arrays, callback registration OK, unknown code →
    "Not a data message".
- In the image it takes the example's file name, which vendor_file_contexts already labels hal_thermal_default_exec,
  and the example APEX goes.

**Boot 16's image in QEMU (Dec 9, cold boot, 26 minutes).**
- The first build ran graft.sh without hybrid.sh. system_server then crashed at every start
  (`ClassNotFoundException: DesktopDeviceStatePolicy$Provider`, named by mica's overlay, present only in mica's
  jars). Rebuilt with hybrid.sh; rebuild.sh now refuses a staged system without mica's framework.
- The rebuild booted with 0 system_server crashes.
- Thermal: `vendor.thermal-hal` started by init, in `hal_thermal_default`, user nobody. thermalservice reported
  "ThermalHAL AIDL 3 connected: yes", no readings (QEMU has no zones), and headroom thresholds all NaN (the example
  HAL's fake ones are gone).
- Task Manager (`am start` for user 10): servicemanager asked init to start the procfs reader, which runs in
  `procfs_reader` as system and registered its lazy service with one client. 0 "Waited one second" lines (13b:
  164). Task Manager listed the running apps with CPU %, a second number and memory, each with "End task".
- On screen (warm boot, the same image): a fake `power_supply` tree was bind-mounted over `/sys/class/power_supply`
  (a Battery-type `sbs-12-000b` with `state_of_health` 93, `charge_full_design` 5000000, cycle count 120, current
  -500000, and a charger), then `ctl.restart vendor.health-default`. A fake `thermal_zone0..3` tree was bind-mounted
  over `/sys/class/thermal`, then `start vendor.thermal-hal`: init's own instance of the image's binary, in
  `hal_thermal_default`. thermalservice listed cpu-thermal 80.123 CPU, the board sensors as UNKNOWN, and the battery
  zone as BATTERY. Diagnostics (user 10, Overview) showed "5000mAh battery", "Battery health 93 %", "Cycle count 120",
  "Current -500mA" and, on its CPU card, "Temperature 80.1°C". So the serviceability path (design capacity) works with
  the charger also present. "Current speed 0.00 GHz" is QEMU's (no cpufreq); the Duet has cpufreq.
- QEMU-only noise: under TCG (load average ~50) each battery-property binder call took about 2 s. The first
  Diagnostics process hit an input ANR while the card was still at zeros, and was killed and restarted. The next
  launch showed the values at once. `screencap` returns black for Diagnostics, so the screenshots came from QEMU's
  monitor (`screendump` on `build/out/mon.sock`). `uiautomator dump` was killed.

## Boot 14 on the Duet: the power manager, the battery page and app compilation work (Dec 9)

Logs: `build/duet-logs/boot14-20261209-194932` (git-ignored). The stick's log partition holds two sessions: boot 1
(08:33 UTC, 13b's 9 minutes, already analysed) and boot 2, boot 14: kernel #11 of Dec 8 10:10, 09:09 to 11:47 UTC
(2 h 38 min). Logcat switches from UTC to local time (+8) at 09:11; the times below are UTC. The user: "everything seems
ok on my end".

**The session.** About 10 minutes of use (Settings, Chrome, the battery page, sound settings, Diagnostics, Tips, Task
Manager). Then `power_screen_state` went to off at 09:19:40 and back on at 11:44:48, with the Duet charging (test 3 of the
briefing). Then 3 minutes: Chrome, Settings, charging optimisation, Dell's SupportAssist app, and the restart.

**The power HAL (libperfmgr, COMPAT #13).**
- It ran the whole session: 0 exits, 0 failed node writes.
- The 5-minute probe found all five nodes. At the end they sat at their idle values: little and big floors 793 MHz, big
  ceiling 1989 MHz, GPU 300–800 MHz.
- Hints received: INTERACTION 1196 (218 s in all), LAUNCH 32 (108 s), EXPENSIVE_RENDERING 389 (455 s), LOW_POWER 0.
- 4 SELinux denials, all at its start: a `find` for `android.frameworks.stats.IStats/default` (`fwk_stats_service`), a
  `find` for the thermal HAL's service, and binder `call` and `transfer` to `hal_thermal_default`. These are the same as
  under QEMU (Dec 8); enforcing needs rules for them.

**Heat.** thermal.txt has 157 one-minute samples. cpu-thermal averaged 41.3 °C and peaked at 71 °C; 4 minutes were at or
above the 68 °C passive trip. No cooling device ever left 0. Most of the session was screen-off charging, so this says
little about heat under load. It does show the touch boosts don't heat an idle Duet. (13b's 10 minutes: average 58 °C,
peak 80 °C, one throttled minute, during a first boot's setup work.)

**Settings › Battery (COMPAT #29): works.**
- UsbService started; this was 14's fix, the `android.hardware.usb.host` feature.
- Settings opened `PowerUsageSummary` twice, `PowerUsageAdvanced` (the battery usage page) once, and the USB details page.
  0 Settings crashes.
- The only USB noise: `UsbDeviceManager: java.util.NoSuchElementException` at startup (no USB gadget HAL; we declare host
  only), and Settings' search indexer failing to build the USB details fragment's controllers (warnings).

**App compilation (COMPAT #34): runs.**
- `gbos-dexopt` logged "running since 1249 s" at 09:30:06. ArtService dexopted 189 packages (`reason=bg-dexopt`), then a
  supplementary pass of 0. "done in 105 s" at 09:31:51. That run made 27 compilations.
- At 09:52:38, with the screen off and the Duet charging, Android's own background job started: 189 packages, then a
  supplementary pass of 14, ending about 10:09. It made 61 compilations.
- In all: 89 `PERFORMED`, 384 `SKIPPED` results.
- info.txt at 3655 s: 58 apps at `speed-profile`, 140 at `verify`, 11 `run-from-apk`, 6 unknown.
- **Probe bug:** info.txt's compilation line still said "running since 1249 s". The script's `log()` also ran
  `setprop vendor.gbos.dexopt "$*"`, and the "done" line carried `bg-dexopt-job`'s whole output ("Job running... To
  cancel it, run 'pm bg-dexopt-job --cancel'. in a separate shell. Job finished. See logs for details"). That is over the
  91-byte property limit, so setprop failed and the property kept its last value. The probe then waited its full 60
  minutes. vendor.sh now logs the whole output to logcat and stores "done in N s: Job finished" (the outcome, cut to 91
  bytes). This goes in the next image built; boots 15 and 16 still have the old script (read logcat's `gbos-dexopt` lines).
- **Effect on app starts: not measured.** Few apps were opened after the compile. Settings' first open (cold) took 5.1 s
  at 09:11 and 3.9 s at 11:45; Chrome's took 2.1 s at 11:45 (its first-run screen, 2.1 s, at 09:11, isn't comparable).
  One sample each, so a later probe should time a fixed set of app starts.

**Two background crashes (COMPAT #29).** Task Manager at 09:53:09 and Diagnostics at 11:00:21, both with the screen
off and the app left open. The sequence, the same both times:
1. ActivityManager's cached-app freezer froze `vendor.google.desktop.serviceability` (adj 900, user 10).
2. In the same pass it tried to freeze the app too. Task Manager's freeze was rescheduled ("outstanding txns").
3. The app's once-a-second `ServiceabilityManager.fetchCpuUsageInfo` call reached the frozen service: `BR_FROZEN_REPLY`.
4. ActivityManager killed the service: "binder error: kill … Sync transaction while frozen".
5. The app's coroutine let the `DeadObjectException` through as a `RuntimeException`, and the app crashed.

`com.android.desktop.serviceability` was killed 7 s later as well ("excessive binder traffic during cached"). It kept
asking servicemanager for the procfs reader every second; boot 16 ships the reader.

Neither crash was visible: the user wasn't using either app. mica's images set nothing about the freezer, so a real
Googlebook most likely behaves the same; it is the apps' bug. Low priority. A workaround, if it ever matters, is to
keep the serviceability service out of the cached state.

**Bluetooth (COMPAT #5).**
- gbos-bt's first try worked at 3000000 baud, with hci0 configured after 1 s and the HAL started. That makes 3 of 3
  boots with CPU 0's 100 µs wake-up limit.
- No HID host or HOGP connection appears in the log, so no Bluetooth keyboard was used and the key-repeat question
  stays open.
- The HID host service followed the screen: suspend state 2 at screen off, 0 at screen on.

**Thermal HAL line.** Still the emulator's fixed fakes (skin 30.1, battery 30.2); boot 16 replaces it.

## Boot 15 on the Duet: overlay planes work, a small share; Bluetooth overruns are back (Dec 9)

Logs: `build/duet-logs/boot15-20261209-202851` (git-ignored). The stick has boot 2 (boot 14, analysed) and boot 3, boot 15:
12:21 UTC, about 6 minutes, the same kernel as 14 (#11 of Dec 8, which already had patch 0006). The user: "all looks fine.
cant tell much difference due to the usb drive that im running off being slow". They opened Chrome, Task Manager,
Calculator, Contacts, Calendar and a streaming app.

**Overlay planes (COMPAT #2).**
- Backend `generic`, `scale_with_gpu=true`.
- No framebuffer refused. drm_hwcomposer: 9803 frames, 0 failed test commits, 0 failed commits, 15 flattened frames, 0
  cursor-plane frames.
- Pixel operations: TOTAL 59.5 G units, GPU 54.3 G, so the display controller did 8.8% ("composition efficiency"
  0.0876). Boot 14 (client backend): GPU 100%.
- SurfaceFlinger's layers at the 5-minute probe: 1 DEVICE, 6 CLIENT.
- Why do most layers stay CLIENT? Not known: the probe records only the counts. Two suspects:
  1. **Rotation.** The panel scans out portrait and SurfaceFlinger turns the picture by 270° (vendor.sh's touch note).
     MT8183's OVL planes can't rotate, so drm_hwcomposer can put a layer on a plane only if its net transform is 0. Apps
     that pre-rotate their buffers from the transform hint would have a net 0; the rest wouldn't.
  2. **Window decoration.** Rounded corners, shadows and blur are composed by SurfaceFlinger on the GPU. But WM Shell
     logged the tasks as fullscreen ("Fullscreen Task Vanished", "Added fullscreen task"), and fullscreen tasks normally
     have neither.

  A later image's probe should record, for each layer from SurfaceFlinger's dump: its name, composition type,
  transform, and corner radius, shadow and blur.
- Verdict: works, no visual problems, a small gain. Kept in boot 16. `GBOS_HWC=client` stays as a build switch until
  boot 16 shows whether the planes are behind the Bluetooth overruns below.
- **Decision rule for boot 16's logs** (written before reading them):
  - **Overruns again** (any `oe` in thermal.txt's UART column): the next image is boot 16 rebuilt with
    `GBOS_HWC=client`, a single-variable A/B. That comes before any IRQ-affinity or DMA work, since it's only a build
    switch.
  - **None:** boot 15's 5 were noise. Drop the `client` switch (the remove-fallbacks rule).
  - **The confound:** overruns scale with received traffic, and boot 15's abort came from an LE-scan burst. Boot 16's
    UART column has no byte count, so a quiet session and a scan-heavy one look alike. vendor.sh now adds `rx:` (bytes
    since the port's last open) to the column, from the next image built.

**Bluetooth (COMPAT #5).**
- gbos-bt's first try worked (4 of 4 boots with CPU 0's limit).
- At about 85 s, `com.android.bluetooth` aborted:
  - `packages/modules/Bluetooth/system/gd/packet/iterator.cc:134: ... assertion "NumBytesRemaining() > 0" failed`;
  - in `LeAdvertisingReportRawView::GetResponses()` from `LeScanningManagerImpl::impl::handle_scan_results`;
  - that is, an LE advertising report shorter than its own length fields say.
- The stack restarted; "QCA setup on UART is completed" again at 103 s.
- thermal.txt's UART column (overruns since the port's last open): none at 190 s, `oe:2` at 250 s, `oe:5` at 311 s.
  13b (10 min) and 14 (2 h 38 min) showed none; 13 had one, with the keyboard connected.
- The abort came before the counter's reset at the restart, so it can't be tied to a counted overrun. A truncated report
  is what a lost byte looks like, though.
- The UART's interrupt (irq 230) is on CPU 0, with CPU 0's 100 µs wake-up limit; 5083 interrupts so far.
- Boot 15's only change was the overlay planes. More display work per frame (several layers configured per vblank) is a
  candidate for longer interrupt-off stretches on CPU 0. Boot 16 has the planes, so its UART column tests the idea.
- If the planes are the cause:
  - move the UART interrupt to another CPU (with that CPU's wake-up limit);
  - or give the UART DMA (MT8183's APDMA, `mediatek,mt6577-uart-dma`; check our device tree and kernel config).

**Task Manager crashed in use (COMPAT #29).**
- The freezer race of boot 14, now with the screen on. Task Manager opened at 20:25:21 local (12:25 UTC); the user then
  opened Calculator, Contacts and Calendar.
- At 20:26:32 the freezer froze the vendor serviceability service (adj 990). Task Manager's next `getCpuUsageInfo` got
  `BR_FROZEN_REPLY`, ActivityManager killed the service ("Sync transaction while frozen"), and Task Manager (adj 900) died
  on the `DeadObjectException`. `com.android.desktop.serviceability` was killed 3 s later, as in 14 ("excessive binder
  traffic during cached"; the procfs-reader waits, which boot 16 ends).
- Does a real Googlebook behave the same? mica's desktop-services.jar has a system_server `DesktopServiceabilityService`
  (`IDesktopServiceabilityService`, keyboard events and process memory), but nothing in mica binds the vendor app's
  service. So it is cached and frozen there too.
- services.jar has the freezer's installer exemption (`freeze_exempt_inst_pkg`, `updateFreezerExemptInstPkg`) and a newer
  `mFocusFreezeExemptUids`. The vendor app requests no permissions, and it was frozen even though it runs as uid 1000, so
  whatever check applies doesn't cover it.
- Fix options: find a per-process exemption that we can grant, or turn the freezer off globally (`cached_apps_freezer`,
  Developer options › "Suspend execution for cached apps"), which lets every cached app run.

**Power HAL:** running, 0 exits, 0 failed writes, the same 4 startup denials. At the 5-minute probe the touch boost was on
(little 1716 MHz floor, big 1989 MHz, GPU 800 MHz).

**cpu-thermal:** up to 61 °C.


## Boot 16 on the Duet: Task Manager's apps, battery health and CPU temperature work; no overruns (Dec 10)

Logs: `build/duet-logs/boot16-20261210-004022` (git-ignored). The stick's boot 4: Dec 9 16:32:52 UTC (00:32 local, Dec
10), boot completed at 104.6 s, shut down at 359 s (about 6 minutes). Kernel #12 of Dec 9 09:59 (patch 0007). The user:
"everything works" (every test in the briefing), with a photo of Task Manager's process list.

**Task Manager and Diagnostics (COMPAT #29, #13).**
- Task Manager listed the running apps with CPU use, CPU time and memory (the photo: Google Play services 14.7%, 353 MB;
  SystemUI 165 MB; memory 2.17 GB used, 1.72 GB cached, 268 MB of swap).
- Android System, Settings Storage, Phone Calls and Fused Location show the same figures (3.50%, 28.19 s, 96.08 MB). All four
  packages run in system_server (`android:process="system"`), so each row shows that one process. Not a bug. The
  briefing for later boots shouldn't suggest "End task" on those rows.
- Diagnostics (`com.google.android.factory.diagnostics`) opened on its battery page and stayed open 2.5 minutes. It
  loaded `libcpu_diag.so` (its CPU card). No crash.
- info.txt: the battery reports `state_of_health=88` (charge_full 6169000 of charge_full_design 7000000 µAh; 357 cycles).
  The thermal HAL is running; `dumpsys thermalservice` lists cpu-thermal (type CPU, 62.6 °C), tboard1 (38 °C), tboard2
  (34 °C) and the battery (type BATTERY, 33 °C), Thermal Status 0.
- "Current speed" on the CPU card isn't in the logs; the user's "everything works" covers it. thermal.txt has both clusters
  at 1989 MHz from minute 2.

**Freezer crash: not reproduced, not fixed.** Task Manager was frozen in the background (`am_freeze` at 00:36:45 local)
after the user moved on, and didn't crash. The vendor serviceability service was never frozen in this session: Diagnostics,
in front from 00:36:21, uses it too. Boot 15's crash needs the service frozen while Task Manager still polls it.

**Bluetooth (COMPAT #5): no overruns, with the planes on.**
- gbos-bt's first try worked (5 of 5 boots with CPU 0's limit).
- thermal.txt's UART column is empty at every sample to 311 s (boot 15: `oe:2` at 250 s, `oe:5` at 311 s).
- The kernel log has "Frame reassembly failed (-84)" only during the chip's two setups (firmware download at the baud
  switch, as in every boot). Boot 15 also had them at 197 s and 224 s, alongside its overruns.
- No stack abort. The chip's second setup at 110 s is the hand-over from user 0's Bluetooth process to user 10's: user
  0's ends "cch CEM" (cached, empty) at 00:34:33. Boot 15 had the same hand-over before its abort. Not a crash.
- **Decision (the rule written in boot 15's section):** none, so the planes don't cause the overruns. The planes stay, and
  `GBOS_HWC=client` goes. It goes after the eMMC installer is built, because the installer must come from the unchanged
  boot 16 tree. What made boot 15 lose bytes is unknown, one boot each way. The next image's `rx:` counter tells a busy
  minute from a lossy one.

**Overlay planes (COMPAT #2).** No visual problems. The compositor probe reports 5 minutes after boot completed (about
405 s). The session ended at 359 s, so boot 16 has no pixel-work numbers.

**App compilation (COMPAT #34).** Not reached: gbos-dexopt waits 20 minutes. Boot 16 changed system_ext (the procfs
reader), so the fingerprint changed and artd found the apps' compiled code out of date ("kOatBootImageOutOfDate"). This
boot ran its apps uncompiled.

**App starts, measured (`wm_activity_launch_time`).** Speed is read from the logs, not from how it feels (the user, Dec 9:
the stick is too slow to feel changes).
- Boot 16, about a minute after boot, uncompiled, with Android still verifying apps:
  - Task Manager: 7.65 s;
  - Diagnostics' battery page: 7.66 s;
  - Settings (network page): 12.75 s.
- Baseline for the eMMC: boot 14, 2.5 hours in, after its compile, both cold starts (`am_proc_start` just before):
  - Chrome: 2.02 s;
  - Settings (network page): 3.88 s.
- Compare cold starts of the same activities, after the compile, in a settled session.

**Heat:** cpu-thermal 40–62 °C, no cooling device left 0.

**0 app crashes, 0 ANRs.**

## Two disks: an installed eMMC and a test stick, under QEMU (Dec 10)

After the install, both the eMMC and any test stick carry `super`, `userdata`, `metadata` and `gbos_logs`, and every
later test boot has both disks. Android must take every partition from the disk it booted, the one with KERN-A's GUID
(`androidboot.boot_part_uuid`, filled in by depthcharge), whichever disk Linux finds first. `run_qemu.sh` now attaches
a second disk behind a throwaway overlay (`DISK2=<image>`, `DISK2_BUS=sd|scsi`) and can boot the installed eMMC
through one (`EMMC_OVERLAY=1`). Both tests used the eMMC image from the Dec 8 install test (`build/out/installer/emmc.img`,
installed, booted and updated then; the installer's partition GUIDs are fixed, so a new install has the same ones) and
boot 16's live image.

1. **Test stick booted, installed eMMC inside** (`GUEST=usb WARM=1 DISK2=build/out/installer/emmc.img DISK2_BUS=sd`):
   boot completed at 645 s. Every by-name link points at `sda`. `/metadata` is `sda4`; system's device-mapper table sits
   on 8:3 (`sda3`), userdata's on 8:5 (`sda5`); the logs partition is the stick's. Nothing from `mmcblk0` is mounted (its
   seven partitions are present), and vold lists no disks.
2. **Installed eMMC booted (on the SD card, `mmcblk0` as on the Duet), boot 16 stick attached** (`GUEST=emmc
   EMMC_OVERLAY=1 DISK2=build/out/gbos-duet-usb.img`, the stick on SCSI): `/data` and the logs mounted at 88 s. Every
   by-name link points at `mmcblk0`; system's table on 179:4 (`mmcblk0p4`), userdata's on 179:6 (`mmcblk0p6`),
   `/metadata` on `mmcblk0p5`, the logs on `mmcblk0p7`. Nothing from `sda` is mounted.

Both pass. vold never touches the other disk: our vendor fstab's only `voldmanaged` line is the emulator's
(`/devices/*/block/vdf`). So no "format this drive" offer for a stick left in. It also means USB drives most likely
don't appear in Googlebook at all (COMPAT #17, untested): a later image needs a USB `voldmanaged` entry for that.

**The other two gates before the install (Dec 10):**
- **The installer packs boot 16 exactly.** `build/out/gbos-duet-usb.img` hashes the same as the decompressed boot 16
  archive (`f9e9df27…`), and the installer's PAYLOAD-KERN, -VBMETA and -SUPER hash the same as that image's KERN-A,
  vbmeta and super. Kernel #12 of Dec 9 09:59, as boot 16 ran. The installer's code is unchanged since its Dec 8 QEMU
  tests (install, boot, update, logs, permissive, menu), so the install itself wasn't re-run under QEMU (55 minutes on
  QEMU's SD card); on the Duet it checks every payload's sha256 before writing and reads every partition back.
  `build/out/archive/gbos-duet-installer-20261210-boot16.img.zst`, sha256 `ea5db4ee…e449`.
- **`dev_boot_usb` survives the wipe.** Boot 16's firmware log: depthcharge keeps vboot's nvdata in the SPI flash's
  `RW_NVRAM` area ("FMAP: area RW_NVRAM found @ 554000", "Saving nvdata"), not on the eMMC.

## The installer's first run on the Duet: stopped at the payload check (Dec 10)

The user's photo: depthcharge booted the installer stick, the menu showed (readable, landscape), and the keys worked:
the user chose Install and confirmed with the 2-second power press. Those were the two things QEMU couldn't test.
Then the payload check: PAYLOAD-KERN, -PERM and -VBMETA matched; **"PAYLOAD-SUPER doesn't match: rewrite the stick"**.
`check` runs before `layout`, so nothing was written to the eMMC: ChromeOS is intact. No kernel error lines on the
screen (the installer's console shows `loglevel=4`, so I/O errors at KERN_ERR would have printed), so the read didn't
fail outright: it returned different bytes, or fewer.

My side is clean: the super region of `build/out/gbos-duet-installer.img` and of the decompressed archive the user
downloaded (sectors 331776.., 7168 MiB) both hash `57d67c4c…`, the payload's sum. So the bytes changed between the
download and the installer's read: the write to the stick, the stick, or the installer's reads under our kernel (xHCI and
usb-storage on the Duet; QEMU read through virtio-scsi). Asked the user (Discord, `build/out/briefing-emmc16-check.md`)
for the .zst's sha256, the stick's PAYLOAD-SUPER hashed from ChromeOS (twice if it's wrong), how they wrote the stick,
the stick's model and size, and `install-log.txt`.
- ChromeOS reads `57d67c4c…`: the stick is fine and the installer's read differs, so look at our kernel's USB reads
  (this matters for the live stick too).
- Something else, the same twice: a bad write; rewrite, perhaps to another stick.
- Two different results: the stick is unreliable.

## The PAYLOAD-SUPER mismatch: ChromeOS wrote the old stick's ext4 back over the new image (Dec 10)

**Cause, found from the user's ChromeOS-side check:** a second stick failed the same way. Both had been written with
`zstd -dc … | sudo dd` in ChromeOS. The user then hashed the stick's PAYLOAD-SUPER in ChromeOS in 512 MiB pieces
(`build/out/briefing-emmc16-check2.md`):
- The `.zst` was the right one (`ea5db4ee…e449`).
- Pieces 0 to 12 matched the image.
- Piece 13 read `bcba3b7d…` where the image has zeros (`9acca8e8…`, as in `build/out/gbos-duet-installer.img`).

So ChromeOS reads the same wrong bytes as the installer: the stick holds them, and the installer's USB read is cleared.

**Where piece 13 sits:**
- In PAYLOAD-SUPER: 6656 to 7168 MiB.
- Absolute, on the disk: 6818 to 7330 MiB, since PAYLOAD-SUPER starts at 162 MiB.

**The live stick's layout at that spot** (`build/out/gbos-duet-usb.img`):
- `metadata` starts at sector 14815232, 7234 MiB.
- `userdata` starts at sector 14848000, 7250 MiB.
- Both are labelled ext4, with Linux partition type 8300.
- No other filesystem of the old layout overlaps a checked payload. The old super isn't a filesystem. `gbos_logs` at
  13312 MiB lies past the installer image's end, at 9658 MiB.

**cros-disks mounts ext2/3/4 on removable drives read-write.** Source: platform2 `cros-disks/disk_manager.cc`; ChromeOS
officially supports only vfat, exFAT and NTFS, and keeps ext2/3/4 "for compatibility". So when a stick that held
Googlebook goes into ChromeOS, its `metadata` and `userdata` are mounted. Then:
1. `dd` overwrites the disk underneath them.
2. The filesystems are unmounted, at the latest when ChromeOS shuts down for the restart into the installer.
3. ext4 writes its superblock and journal back at the old offsets, which now lie inside the new PAYLOAD-SUPER's
   zero tail. Both sticks had held Googlebook, so both failed.

**My mistake:** the live-stick steps (`docs/duet-usb.md`) run `sudo umount /dev/sda?*` first. The installer
briefing (`build/out/briefing-emmc16.md`) dropped that line.

**The fix is in the write steps; the installer and the kernel are unchanged.** The new steps
(`docs/emmc-install.md`, "Writing the installer stick from ChromeOS"):
1. Unmount everything.
2. Gate on `grep -E 'sda|removable' /proc/mounts` printing nothing. FUSE mounts don't name the device, hence
   `removable`.
3. `dd`.
4. `lsblk -o NAME,PARTLABEL,MOUNTPOINT`: only GBOS-INSTALL may be mounted.
5. Hash partitions 2 to 8 in ChromeOS. Every payload fills its partition exactly, so a whole-partition sha256 is the
   payload's sum.

**The new image's ext4 payloads are safe from the same thing.** PAYLOAD-META (ext4 "metadata") and PAYLOAD-LOGS (ext4
"GBOS-LOGS") have the ChromeOS reserved type. cros-disks' `udev_device.cc` hides that type, along with ChromeOS
kernel, rootfs, firmware and EFI (`kPartitionTypesToHide`, an exact match on `ID_PART_ENTRY_TYPE`). The source I
read doesn't show that "hidden" also means "not auto-mounted", so step 4 checks it on the Duet.

**Proof asked of the user:** the 16 bytes at 1144 of MiB 7234 and MiB 7250 of `/dev/sda`. That is the ext4 volume
name, if an old superblock was written back there. On the live image, that probe prints `metadata` and `userdata`;
on the clean installer image it prints nothing.

**Dropped:** the follow-ups I had queued for a read fault: a self-diagnosing `check`, dmesg in install-log.txt, and
`usbcore.autosuspend=-1`.

**Outcome (Dec 10): installed.** The user wrote the installer stick with Rufus on Windows instead of ChromeOS's `dd`.
Windows doesn't mount the old ext4 partitions, and Rufus dismounts the drive's volumes, so nothing wrote over the
image. The installer's payload check passed, and the install ran to "install: done". This also confirms that the
installer's reads on the Duet are sound: 9.3 GB were read twice (the check, then the writes and their read-back), with
no mismatch.

## The battery level updates late on battery (Dec 10, the eMMC)

**The report (the user, Googlebook on the eMMC):** the status bar said 89% after a few minutes of use. When the
charger went in, it said 84% at once.

**Cause: the gauge's driver never reports a level change.** In `sbs-battery`, `power_supply_changed()` is called only
in three cases:
- in `sbs_delayed_work`, when the status flips within `poll_retry_count` seconds of an external power change;
- on an SMBus alert;
- on the detect GPIO.

Android's health HAL (`android.hardware.health-service.example`; HealthLoop) updates the level on power_supply
uevents, and otherwise on its own timers:
- On the charger, a 60 s wake alarm. Boot 16's kernel log, all of it on the charger: `healthd: battery l=` every 60 s.
- On battery, a 10-minute wake alarm, plus a 60 s epoll timeout while awake. In AOSP's HealthLoop, as I remember it,
  the timeout runs the periodic update only when no other event arrived, and binder calls into the HAL are events.

Either way, on battery nothing makes Android read the gauge soon after the level drops. The charger's own driver
(`cros-usbpd-charger`) does send a uevent when the charger goes in, which is the jump the user saw.

**Fix, kernel patch 0008:**
- A freezable delayed work reads RelativeStateOfCharge (0x0D) and the status every `level_poll_ms` (30 s;
  `sbs_battery.level_poll_ms` on the command line or in `/sys/module/sbs_battery/parameters/`; 0 turns it off).
- It calls `power_supply_changed()` when either value moved. The uevent makes the HAL read the gauge and notify
  BatteryService.
- It's registered after the power supply, so devm cancels it before the supply goes away. Resume queues it at once:
  ready for sleep, #7.
- The cost: two SMBus words through the EC every 30 s.
- It compiles warning-free (W=1). QEMU has no SBS gauge, so the test is on the Duet: unplugged, a `healthd: battery
  l=` line in the kernel log within 30 s of each change.

**Correction to the boot 16 audit:** its logcat starts at the RTC's time (Dec 9 16:32) and jumps 8 hours when the
network time arrives. The logged session was about 7 minutes, not 8 hours; COMPAT is corrected.

## The first start from the eMMC (boot 16e, Dec 10)

Logs: the installer's Copy logs, `build/duet-logs/emmc16-20261210-024131`. One boot, about 22 minutes.

- **Starts and runs from the eMMC.** First start, with /data formatted: SurfaceFlinger "Boot is finished" at 168 s.
  `mmc0: new HS400 MMC card`, and the eMMC logged no storage errors. Super's four filesystems mount from dm-0..3;
  metadata is p5 and gbos_logs p7.
- **Speed: not measured yet.** gbos-dexopt waits 20 minutes, the session ended at ~22, and there was no restart, so
  the stick-versus-eMMC cold starts still need a session after the compile.
- **Battery (COMPAT #4), confirmed on the Duet.** `healthd: battery` lines:
  - on battery: 96, 105 and 157 s at 89%, then nothing until 845 s;
  - at 845 s, the charger plugged in (`chg=u`): 84%;
  - on the charger: every 60 s.
  That is the stale level the user saw. Kernel 0008 sends a uevent on every level change.
- **Bluetooth (#5):** two stack aborts in LE scanning. `packet/iterator.cc:134 ... NumBytesRemaining() > 0` from
  `LeAdvertisingReportRawView::GetResponses`: an advertising-report event shorter than it says. With 12
  `Frame reassembly failed (-84)`, that points to bytes lost on the UART, as boot 15's overruns did. The keyboard
  kept working; the stack restarts.

## Chrome 159 kills itself at start: no GL fallback without Vulkan (Dec 10)

**The user's report:** after updating Chrome from the Play Store, it crashed.

**Boot 16e's logs:**
- The image's Chrome 150 (`/product/app/Chrome`) ran fine at 10:26.
- 159.0.8154.58, installed a few minutes later, died at each of 7 starts with `Fatal signal 5 (SIGTRAP)`, after
  `[FATAL:content/browser/gpu/gpu_data_manager_impl_private.cc:387] GPU process isn't usable. Goodbye.`
- Its GPU process (`privileged_process0`) was still alive when the browser died, and went down with it.
- Both versions log the same GPU start-up:
  1. ANGLE's Vulkan display fails (`Internal Vulkan error (-3)`: the Duet has no Vulkan driver, and its features
     are withdrawn).
  2. `trying next display type`: GLES on Mesa.
  3. `Failed to create and initialize Vulkan implementation` (gpu_init).
  4. A Landlock rule error for `/data/cache/com.android.chrome`.

So 159 changed what the browser does next, not what the GPU process does.

**Chromium's source at both tags** (`content/browser/gpu/gpu_data_manager_impl_private.cc`, read through a web-fetch
agent; it had no line numbers):
- "GPU process isn't usable. Goodbye." is `IntentionallyCrashBrowserForUnusableGpuProcess()`. It's reached from
  `FallBackToNextGpuMode()` when the fallback-mode stack is empty. On Android that stack never holds SOFTWARE_GL or
  DISPLAY_COMPOSITOR.
- **150:** `InitializeGpuModes` pushes HARDWARE_GL unconditionally on Android, then HARDWARE_VULKAN if
  `IsUsingVulkan()`. `UpdateGpuFeatureInfo` falls back from VULKAN when Vulkan is reported disabled, and lands on
  GL.
- **159:**
  - HARDWARE_GL is pushed only if `supports_gpu_mode_hardware_gl_`, which the constructor sets on Android to
    `!base::FeatureList::IsEnabled(features::kSkipVulkanBlocklist)`.
  - `UpdateGpuFeatureInfo` prunes the stack of unsupported context types, then falls back if the current mode is
    unsupported.
  - With `kSkipVulkanBlocklist` on, the stack is [VULKAN]. Vulkan reported disabled leaves nothing:
    "Goodbye", ~30 ms after the GPU process sets up its sandbox, as logged.
- Where `kSkipVulkanBlocklist` is defined, its feature string and its default weren't found in the files read
  (content_features, gpu_finch_features, gl_features). Most likely a field trial turns it on for mica's model.
- The GPU blocklist (`software_rendering_list.json`) has no Android entry matching Mali-G72 / Panfrost / Mesa in
  either version, so GL itself isn't blocked.

**Fix (graft.sh, gbos-system.rc, Duet only):** at post-fs-data, init writes `/data/local/chrome-command-line`
(0644) with `_ --disable-features=SkipVulkanBlocklist,Vulkan`.
- `CommandLineInitUtil` (159) reads `/data/local/<file>` at every start. The `/data/local/tmp` copy is used only
  for a debug app or an eng/userdebug `Build.TYPE`, and ours is `user`.
- With both features off, the stack is [GL] and Chrome starts on GL without the failing Vulkan attempt.
- If the feature string were wrong, Vulkan off alone empties the stack at start: the same crash, nothing worse.
- Command-line flags override field trials.

**Still to do:**
- Enforcing (#12) needs apps allowed to read the file. It's created as `system_data_file` under `/data/local`.
- The file's effect can be checked under QEMU with boot 17's image: chrome://version shows the command line.
- The Duet result needs 159 installed again.

**Follow-up (Dec 10):**
- **The feature names are confirmed.** `SkipVulkanBlocklist`, `DefaultANGLEVulkan` and `VulkanFromANGLE` are string
  literals in the image's own Chrome 150 (`TrichromeLibrary.apk`'s `libmonochrome_64.so`). The file now disables
  all four: SkipVulkanBlocklist, Vulkan, DefaultANGLEVulkan and VulkanFromANGLE. That also skips ANGLE's failing
  Vulkan display.
- **info.txt** now records the file's mode, owner, SELinux label and contents. A file that was never written and a
  flag that's ignored then look different in the next logs.
- **The Bluetooth UART column in thermal.txt was empty** in boot 16 and 16e. That means no errors, not a broken
  probe: `/proc/tty/driver/serial` prints `oe:`/`fe:`/`brk:` only when non-zero. From boot 17 the column always has
  `rx:`.
- **info.txt's "Bluetooth UART now"** (tx ~72 KB, rx ~870 B) is taken when gbos-bt finishes, so it isn't a session
  total.
- **16e's 12 `Frame reassembly failed` came with no overruns or framing errors counted.** So the bytes went missing
  somewhere the 8250 doesn't count, perhaps in the DMA receive path. That's for #5.

## Remote access: adb over an SSH tunnel (boot 17 build, Dec 10)

The user approved remote access (Dec 10): the build host tests and updates the Duet itself. Design and parts:
`docs/remote-access.md`. In short: the Duet (`androidboot.gbos.remote=1`) runs Dropbear's static `dbclient` as
`nobody` and holds one reverse forward to the build host, whose `gbos-tunnel` account can do nothing else. The host's
`127.0.0.1:15555` reaches the Duet's adbd, which now listens on the Duet's loopback only and checks keys
(`ro.adb.secure=1`, the build host's key in `/product/etc/security/adb_keys`). The VM's login hardening was left as it
is (the user's choice, option D). The host's address and the keys stay in `~/.config/gbos-duet/`, never in the repo.

Tested in QEMU, the Duet's image (`GUEST=usb ADBTCP=0 SELINUX=enforcing`), so adb reached the guest only through the
tunnel:
- `ro.adb.secure=1` at runtime (no ramdisk `prop.default` sets it first), `listen_addrs tcp:localhost:5555`,
  SELinux enforcing. The build host's key was accepted without a dialog; `adb root` works, and the tunnel carried the
  restarted adbd.
- **First problem: a failed try is a crash to init.** Started with adbd, early in boot, the tunnel had no network
  ("Network is unreachable"), exited, and init restarted it. init counts every exit of a non-oneshot service as a
  crash, and after five before boot completes (or within 4 minutes) it sets `sys.init.updatable_crashing`. apexd
  answered with "Native process 'gbos-tunnel' is crashing. Attempting a revert", then "Revert failed : Revert
  requested, when there are no active sessions". With a staged Play system update it would have reverted it and
  restarted. **Fix:** `gbos-tunnel.sh`, a loop that never exits (30 s between tries, backing off to 2 minutes), started
  only once boot has completed. Retested: up 5 s after boot completed.
- **Second problem: QEMU's host is a "local network" address.** The tunnel timed out to `10.0.2.2` while a root `nc`
  connected. uids 0, 1000 and 2000 got through; 2900 and 9999 (with the `inet` group too) didn't. netd's permission
  map gives `PERMISSION_ACCESS_LOCAL_NETWORK` to root, system, shell and a few system uids only: Android 17 keeps
  everyone else off private addresses. `nobody` reached a public address (1.1.1.1:443) fine, and the Duet's target is
  the host's public address. **Fix:** QEMU guests use the host's public address too (the host reaches itself there),
  on their own port, 15556. That's the Duet's exact path, pinned host key included.
- **Reconnects:** killing the host's side of the tunnel (`pkill -u gbos-tunnel sshd`): back in 35 s, adb worked again.
- **The off switch, and a mistake in my test.** Settings' USB debugging switch goes through AdbService:
  `adb_enabled` 0 → `ctl.stop adbd` → the `gbos-system.rc` trigger stopped the tunnel, and UsbDeviceManager stored
  `persist.sys.usb.config` as empty. A restart then came back with adb on, which I first put down to the empty value
  not surviving (commit 8b68f2f says so). Wrong: `run_qemu.sh` had lost `OVERLAY_KEEP=1`'s code in the GUEST=emmc
  rework (Dec 8, only its comment stayed), so every `GUEST=usb` boot was a first boot on fresh data. The giveaway:
  "Could not load single persistent property file" at boot, and 27-minute boots. Restored now.
  - The change made for it stays, as it doesn't depend on that value: the choice is kept in
    `persist.gbos.remote.adb` (`on`/`off`), recorded when the USB config changes after boot has completed and
    applied at the next `zygote-start`. Unset, at the first start of a build with remote access (boot 16 had stored
    `none`), means on. `persist.sys.usb.config` isn't a value to rely on: on a debuggable build AOSP's init turns an
    empty or `none` value into `adb` when it loads the defaults (`update_sys_usb_config`), which is also why the
    build.prop default of `none` I'd tried was dropped.
  - Retested with the data really kept: off stayed off across a restart (adbd and the tunnel stopped; a 6-minute
    start instead of 27). Switching it on again from the guest brought adbd and the tunnel back in 10 s, and the
    choice read `on` 21 s later. Whether the empty value alone would survive a restart is untested: our rules
    overwrite it.
- **QEMU only: AdbService took 8.5 minutes to act on the switch.** Its settings observer fired at once, but the
  change waits in `android.fg`, which was busy rebinding Play services' location services (ServiceWatcher, "chose new
  implementation") on the emulated CPU. The Duet's boot 16e had the same burst, 128 rebinds each in its first two
  minutes after boot, then none: Play services settling, not ongoing load.
- Serial console note: `settings` from the serial shell fails under enforcing ("Failed transaction"):
  system_server may not write the command's output to `/dev/gsh.o`. Redirect it to `/dev/null`.

## Boot 17 on the Duet: remote access works; adbd's mDNS leak (Dec 10)

The user installed boot 17 with the installer's Update and reported "Updated and chrome works". The build host
connected through the tunnel 186 s after the Duet booted: `ro.adb.secure=1`, the stored choice `on`,
`persist.sys.usb.config=adb` (the rule that overrides boot 16's stored `none` worked), `adb root` works. Chrome 159
from the Play Store starts with the flags file (`--disable-features=SkipVulkanBlocklist,Vulkan,...`).

**mDNS.** adbd registers `_adb._tcp` whenever it listens on TCP, loopback included, and Android 17's system_server
(AdbDebuggingManager → `MdnsAdvertiser`) advertised it on Wi-Fi with adbd's serial-derived name, port 5555. Nobody
can connect (adbd is on 127.0.0.1 only), but it tells the local network a debuggable device is there. adbd has no
switch for it (its strings: only `persist.adb.tradeinmode`). Fix: a DROP rule in netd's `oem_out` chain for
outgoing UDP 5353 packets containing `_adb` (xt_string, in the Duet's kernel), IPv4 and IPv6. Added by hand, it
dropped 18 announcements (9 + 9) after an adbd restart; `gbos-mdnsguard.sh`, run by gbos-system.rc once netd runs,
adds it from the next image on (untested there).

## Charge limit: the framework, the missing service, and the EC's sustainer (Dec 10, boot 17)

The user switched on the 80% charge limit (Settings › Battery); the battery went on charging past 80%.

**The chain.** Settings Intelligence's charging-optimization screen (user 10) calls
`com.android.server.desktop.power.IDesktopSettingHealthService/default`, `setChargingPolicy(int)` (code 1; 2 = on,
anything else = off), and writes `Settings.Secure charge_optimization_mode` (1 on, 0 off). DesktopPowerService's
DesktopChargingOptimizationController (desktop-services.jar) then calls
`com.android.desktop.power.IDesktopPowerChargeControl/default`, found with plain `ServiceManager.getService` on every
call, with `setChargingStrategy(ChargingStrategy)`: a union of `SustainParams {lowerPercent, upperPercent}` (tag 0)
and `reducedRateMilliamps` (tag 1). The bounds are constants: 80/80 on, -1/-1 off. It also reacts to the setting
itself (about 12 s after `settings put`), and at boot reads the last active user's setting. On the Duet it logged
"IDesktopPowerChargeControl HAL not available" / "Reconnection to HAL failed": there's no such service.

**mica's service can't be reused.** `vendor.google.desktop.charge-control-hal.qcom` (Rust) writes
`/sys/class/qcom-battery/charge_control_en`, `/sys/class/power_supply/battery/charge_control_{start,end}_threshold`
and `usb/input_current_limit`, and converts levels through `vendor.google.desktop.health.IDesktopHealth`
("calculateRawCapacityFromDisplaySoc"): Qualcomm's battery driver and another mica service. The kernel's
`cros_charge-control` driver exposes the same thresholds from the ChromeOS EC but depends on `ACPI_BATTERY`.

**The EC can.** krane's EC (RW `krane_v2.0.2771`) reports EC_CMD_CHARGE_CONTROL versions 1 and 2 (`GET_CMD_VERSIONS`
mask 0x6); version 2 is the battery sustainer (mode, lower, upper; GET and SET). It has no charge-current command
(0x00A2: invalid) and no display-SoC command (0x0137: result 1, invalid command). With the battery at 89%, a limit
of 95, 92, 90 or 89 kept it charging; 88, 87 and 85 made the EC switch to mode 1 (idle) within 25 s, and the
battery read "Discharging", -0.3 A idle and -1 A while animating. So the EC's levels match the battery's own reading,
which is what Android shows (sbs-battery capacity), within 1%. In idle the Duet runs from its battery until the level
falls below the lower bound, then charges again: plugged in at the limit it reads "Discharging" and moves between
about 79 and 81%. ChromeOS's sustainer does the same.

**gbos-charge** (`tools/gbos-charge.c`, vendor.sh step 9e) implements IDesktopPowerChargeControl (version 1, hash
`aba939fd…5a725`) with libbinder_ndk, built without the NDK as gbos-thermal is. SustainParams 1–99 → EC sustainer at
those levels; anything else → sustainer off (-1/-1); reducedRateMilliamps → logged and ignored. Its command line
(`get`, `set L U`, `off`) drives the EC by hand. Tested live from `/data/local/tmp` with `test-service` (no VINTF
mark: run from /data it loads the system's libbinder, so the binder has system stability and servicemanager takes it
with no manifest): "Sending SustainParams to HAL: lower=80, upper=80" → "charge limit 80-80%: EC result 0", the EC
idled; `setChargingPolicy(1)` → "lower=-1, upper=-1" → sustainer off, charging resumed; on again → idle. Two
behaviours seen: a process started from an adb shell sits in adbd's cgroup and dies when adbd stops (moved to the
root cgroup for the live copy); and after the service restarts, the framework's first call fails with
`DeadObjectException` (it kept the old binder), and the next call reconnects. In the image the service is
VINTF-marked, declared in `com.android.desktop.power.charge_control.gbos.xml` and run by init from /vendor: untested.
For SELinux enforcing: system_server's `find` on this name is denied today (`default_android_service`), so it needs a
service_contexts entry and the HAL a domain with /dev/cros_ec.

## Animation speed, boot 17: the GPU is saturated (Dec 10)

The user: "Animations feel very sluggish (this was since the start ...), most likely because this gpu is weak".
Measured over adb while they were away (no input for 17 minutes). The workload (`scripts/duet-anim-bench.sh`): 3
rounds of the notification shade (`cmd statusbar expand-notifications`/`collapse`), Settings opened (`am start -W`)
and closed (Back), and the app list (`KEYCODE_ALL_APPS`/Escape); SurfaceFlinger timestats and gfxinfo cleared
before each run. 31–33 s per run.

| Run | SF frames (GPU-composited) | avg GPU per composite | composites > 16 ms | late presents | shade: median / janky | launcher median | Settings median |
|---|---|---|---|---|---|---|---|
| baseline 1 (cold) | 939 (889) | 8.1 ms | 43 | 192 | 61 ms / 59% | 14 ms | 23 ms |
| baseline 2 | 898 (877) | 7.6 ms | 51 | 124 | 48 ms / 52% | 8 ms | 14 ms |
| `uclamp.min` 50, top-app + foreground | 891 (880) | 7.7 ms | 56 | 120 | 48 ms / 51% | 8 ms | 11 ms |
| window blurs off | 921 (913) | 7.6 ms | 50 | 123 | 48 ms / 50% | 9 ms | 11 ms |
| GPU governor `performance` (800 MHz) | 921 (900) | 7.5 ms | 49 | 121 | 46 ms / 52% | 8 ms | 10 ms |

**Composition.** Every layer is CLIENT with transform `ROT_270`: the panel scans out portrait, the UI is landscape,
and MT8183's OVL planes can't rotate by 90°, so SurfaceFlinger's RenderEngine composites every frame on the GPU (the
open question in COMPAT #2 since boot 15, answered). 7.5 ms is about what a Mali-G72 MP3 needs to blend four
full-screen 1920×1200 layers. With the shade open the layers are: taskbar, NotificationShade (full screen), status
bar, launcher (full screen), wallpaper. No blur on any of them.

**The shade.** SystemUI's NotificationShade window (framestats, 77 frames, medians): 5.7 ms drawing on the UI thread,
13.9 ms issuing draw commands (9.9 of them waiting for a free buffer), 23.7 ms from swap to GPU completion; 78 ms
from vsync to completion. The CPU side is short; the time is the GPU's, which is shared and in order, so the 24 ms
includes waiting behind SurfaceFlinger's and the launcher's jobs. panfrost's per-client counters (`profiling` on)
had SystemUI and SurfaceFlinger keeping the GPU busy back to back, at 0.8 cycles per ns: 800 MHz while jobs run.
SystemUI's main thread was on a Cortex-A53 in 76% of samples during the animation, but the boost that moves it to
the A73s changed nothing, nor did blurs off or a fixed GPU clock. The power HAL's touch boost (GPU floor 800 MHz) is
not in this test (`cmd statusbar` isn't input); the fixed-clock run covers what it would do.

**What would help.** Taking app layers off the GPU: hardware planes need buffers that are already in the panel's
orientation. The kukui LineageOS port patches HWUI to pre-rotate in GL (`debug.hwui.gl_prerotation`), so its planes
scan out app layers directly and the compositor's 7.5 ms per frame (and the buffer back-pressure behind it) goes.
Our HWUI is the emulator image's binary: that needs HWUI built from source, a project of its own. Shorter animations
(0.5× scales) halve the time spent in the slow ones, but that's the user's call.

## Memory and app switching, boot 17 (Dec 10)

The user asked for a faster CPU. It already runs at its top speed whenever there's work: both clusters top out at
1.989 GHz with no higher step (raising it would mean raising the voltage: not done), they idle at 793 MHz, and nothing
used the CPU while idle (load 0.48). They never throttled: the first trip is 68 °C, and 52 °C was the most seen under
the animation test. All measured over adb while the user was away. What follows is how the CPU's time gets used.

**Compilation is complete.** The boot image (`boot.oat`, 13 MB, speed-profile) and system_server (`services.jar`,
speed) were compiled on the Duet by odrefresh at its first eMMC start, for its cores (`a53,crc,-lse`); every app checked
(SystemUI, launcher, Settings, Chrome, GMS) is speed-profile. Fully compiling Settings (`-m speed`) made its cold start
no faster: 1406, 1469, 1395, 1408 ms as shipped; 1539, 1431, 1500, 1486 ms with speed; 1340–1473 ms back on speed-profile.
Not shipped.

**CPU sets.** The emulator's vendor leaves every cpuset at 0-7, so background work competes with the app on the A73s.
With four busy loops in the background cgroups, Settings started cold in 2015, 1825, 1858 ms with background on 0-7,
and 1397, 1790, 1641 ms on 0-3; 1359, 1472, 1534 ms without the load. A lower `cpu.shares` for background (52) on top:
1523, 1747, 1528 against 1510, 1825, 1738 ms, within the noise. Shipped: background, system-background and restricted
on 0-3 (vendor gbos.rc, as the kukui port does), applied live too.

**Memory.** 4 GB, 2.9 GB zram (lz4), swappiness 60, MGLRU on. 47 minutes after boot, 1.3–1.6 GB was in swap; since
boot, 4.3 GB swapped in and 4.4 GB of file pages re-read (`workingset_refault_file`), mostly early (memory PSI was
0 at the time; 22 s of stall in total). The largest processes:
- **Dell SupportAssist** (`com.dell.supportassist.alos`), installed by the Play Store at setup because the Duet presents
  itself as mica: 12 processes in user 10 (agent, file_upload, iot, asset_management, dtm, diagnostics, ...), 75–105 MB
  RSS each. Useless on a Lenovo, and built to report device data to Dell. Uninstalled for user 10 (`pm uninstall
  --user 10`; the Play Store can reinstall it): 0 processes afterwards, swap use about 170 MB lower; MemAvailable
  unchanged (Android refills freed memory with cached apps). Check later that Play didn't put it back.
- **Two users' Google services.** The desktop runs a headless system user (0) beside the user's (10), and Play
  services (persistent, main, unstable), Android System Intelligence (`as`, `as.oss`), the media provider and
  `desktop.alai` each run in both: about 750 MB RSS in user 0's copies. Not tried: removing them from user 0 may break
  system functions (location, backup, updates). A candidate, with care.
- mica's other OEM packages (`com.dell.diagnostics`, `com.dell.luxsharerma`, `com.qti.dcf`,
  `com.qualcomm.qti.poweroffalarm`) don't run: no cost.

**Swappiness: inconclusive.** `scripts/duet-switch-bench.sh`, nine apps opened in turn twice (18 starts) per setting,
in the order 60, 100, 150, 60: median start 459 / 436 / 422 / 421 ms, p90 1081 / 705 / 756 / 665 ms, file re-reads
393 / 196 / 114 / 151 MB, swap-ins 1189 / 871 / 991 / 776 MB. The repeat at 60 was as good as 100 and 150, so the
first run's numbers were the Duet settling; and 16 of 18 starts were hot in every run, so the workload didn't
pressure memory once warm. The kill counts of those runs are invalid (the log buffer wrapped; fixed since). Left at 60.
A heavier workload (more and larger apps) could still show a difference.

## Sleep: the first suspends, live on boot 17 (Dec 10, 08:45–09:10 UTC)

Boot 17 had never suspended: two wake locks held it from boot, ours (`gbos-no-suspend`, graft.sh, for the USB stick)
and the emulator's (`emulator_wake_lock`, from `init.setup.ranchu.sh`, released only when
`ro.boot.qemu.allowsuspend=1`). The user was at the Duet for the test; each step was announced on Discord first.
The test scripts are now `scripts/duet-suspend-test.sh`.

**Staged (`/sys/power/pm_test`), each stage resumes by itself after ~5 s:** freezer, devices, platform and processors
all suspended and resumed (write returned 0, Wi-Fi back each time). `core` was refused once: `alarmtimer` returned
-16 (EBUSY) because an Android alarm was due within 2 s. Not a driver fault.

**Forced deep suspend with the screen on** (`echo mem > /sys/power/state`, started by a volume-down press): it went
all the way down (CPUs 1-7 off through PSCI, "Checking wakeup interrupts") and resumed cleanly, but after 0.6–1.5 s,
"Resume cause unknown". An `s2idle` attempt was refused by `alarmtimer` (-16) like the core stage. With the screen
on Android always has a wake-up alarm due within seconds (`dumpsys alarm`: the network stack's
`Dhcp6AddrRegTracker.wlan0.KICK` alone had 70 wake-ups), and the RTC wakes the Duet for it. The test was the wrong one,
not a failure. (The first key watcher never fired: `getevent -l | while read` sees nothing, because getevent buffers
into a pipe; `getevent -lc 4` in a loop works.)

**Real sleep, Android driving it** (both locks released by hand, screen off with the power key, on battery):

| Suspend | Asleep | Woken by |
|---|---|---|
| 1 | 44 s | IRQ 198, `mt6358-irq` (the PMIC: its RTC, for an Android alarm) |
| 2 | 16 s | `mt6358-irq` |
| 3 | 12 s | `mt6358-irq` |
| 4 | 61 s | `mt6358-irq` |
| 5 | 102 s | IRQ 167, `chromeos-ec`: the power key |

A key on the Bluetooth keyboard didn't wake it (the user: "as expected"); the power key did. After the resume:
Wi-Fi authenticated 1 s after "suspend exit" (so the tunnel returned), the Bluetooth keyboard's HID link reconnected
by itself, `gbos-charge get` still read the sustainer at 80-80, and the kernel logged no driver errors (the
`msdc_track_cmd_data` lines on the SDIO bus come with every Wi-Fi power-up, awake too). The battery current read by
healthd right after each resume was about -15 mA, against -150 to -560 mA awake with the screen off: a hint, not a
measurement, of the draw asleep.

**Plugged in, Googlebook has its own rule:** with a charger online, the screen going off logs
`DesktopPowerService: Screen OFF while plugged in: acquiring screen-off wakelock for 1585000ms` and holds the
partial wake lock `DesktopPowerService:ScreenOff` (system_server) for ~26 minutes, then sleeps: ChromeOS's idea of a
longer delay on AC. `gbos-sleep.sh` holds `gbos-on-ac` on top, so the Duet stays awake on AC while the work is
remote; the user's choice (Dec 10) is to keep that while the project runs and then sleep on AC like ChromeOS, which
only needs `persist.gbos.sleep.on_ac=1` or dropping the lock. On the same screen-off, `DesktopPowerService` logs
"Skipped screen state notification: Desktop Health HAL is null": another of mica's HALs the image lacks:
`vendor.google.desktop.health.IDesktopHealth/default` (desktop-services.jar). DesktopPowerService also logs
"Skipped syncing Charge Limit" and "Skipped syncing Battery Saver Mode" for it, and would pull the battery's time to
shutdown from it. The charge limit doesn't need it (it works through `IDesktopPowerChargeControl`, gbos-charge); what
the screen-state and battery-saver calls do on mica (EC power hints?) is not known. A later item.

**The power key:** `mShortPressOnPowerBehavior=6` (`SHORT_PRESS_POWER_LOCK_OR_SLEEP`, from mica's framework
config): the first press with the screen on locks (shows the lock screen), a press on the lock screen turns the screen
off. Like a laptop, not like a tablet. It could be overlaid (`config_shortPressOnPowerBehavior`); the user keeps Googlebook's
behaviour (Dec 10).

**Live until the next restart:** `gbos-sleep.sh` from the tree runs from `/data/local/tmp` (root cgroup); it logged
"sleep allowed: super on /dev/block/mmcblk0p4" and "plugged in: staying awake". Both boot-time locks are released.


## Cameras: the plan (Dec 10)

COMPAT #20. The Duet has two cameras: rear `ov8856` (8 MP, 4-lane CSI-2, on `i2c2` at 0x10, with a `dw9768` focus
motor at 0x0c), front `ov02a10` (2 MP, 1 lane, `i2c4` at 0x3d, mounted at 180°). Mainline has both sensor drivers and
the focus motor's; 6.12's (and 6.18's) `mt8183-kukui-krane.dtsi` has their power rails and EEPROMs but no sensor,
SENINF or capture nodes, and no driver for MT8183's camera interface. Two ports exist, both GPL-2.0:

- **github.com/alpha-liu-01/android_device_google_kukui** (commit 815516f, Nov 14; Apache-2.0, kernel parts GPL-2.0),
  `bringup/camera/` and `docs/camera.md`: SENINF (the CSI-2 receiver) and **CAMSV**, which DMAs the raw Bayer
  frames to memory without MediaTek's ISP; an MT8183 compatible for the existing `phy-mtk-mipi-csi-0-5` PHY driver;
  an `ov8856` Bayer-order fix; the subdev streams API switched on in `videodev` (else both sensors land on one CAMSV
  node); DT nodes for sensors, PHYs, SENINF and two CAMSVs. Their result on krane sku176: both sensors bound, raw
  frames (rear 1632×1224 GRBG, front 1600×1200 RGGB), then **Android photos and video through libcamera 0.7.1**: the
  simple pipeline with the software ISP, debayering on the GPU (`DebayerEGL`, ~25 ms a frame, ~31 fps), the camera
  HAL `camera.libcamera.so` under Lineage's `android.hardware.camera.provider-service.lineage`.
- **github.com/Tinnci/mt8183-isp50-port** (commit 2471430, Nov 27): ChromeOS 5.10's ISP 5.0 pass 1 + SENINF
  forward-ported to 6.18, on postmarketOS with libcamera's software ISP. Pass 1 is driven through the SCP
  (`SCP_IPI_ISP_*`), the coprocessor the video decoder needs too. The colour work is still libcamera's software ISP:
  MediaTek's pass 2, 3A and tuning live in ChromeOS's closed camera HAL, which no port has.

**Chosen: kukui's CAMSV route**, proven on Android on this exact model, independent of the SCP. Their bug list
(docs/camera.md) and where each fix lives:
- in their prebuilt libraries (`device/google/kukui/camera/prebuilt/`, 8 files, 41 MB: `libcamera.so`,
  `libcamera-base.so`, `camera.libcamera.so`, `ipa_soft_simple.so`, `soft_ipa_proxy`, `libexif`, `libjpeg`, `libyuv`):
  frame-duration limits reported, "Adjusted" configs accepted, SIGPIPE ignored, the JPEG blob mapped to its full
  size, zero timestamps replaced, minigbm's two-fd buffers read through `cros_gralloc_handle`, NV12 offsets, R/B swap
  with libyuv, the magenta-line `floor()` fix;
- in config we'd copy: `/vendor/etc/libcamera/configuration.yaml` (`software_isp.mode: gpu`), `camera_hal.yaml`
  (rear = back, front = front, rotation 0), the tuning files `ov8856.yaml`/`ov02a10.yaml` (saturation 1.8),
  `ro.hardware.camera=libcamera`, `/dev/dma_heap/system` usable by the camera group (their `ueventd.kukui.rc`), the
  camera features;
- in their kernel patch: the `mtk_vcodec_enc` `data_offset` fix (recording only).

**What our system lacks for their HAL:** `libcamera_metadata.so` in the vendor (only `/system/lib64` has it; their
HAL links the platform's copy on purpose: its own copy didn't match the framework's struct), and the provider
service, which isn't in their repo: it is in their v7 release's vendor (the 1.1 GB zip). Their libcamera links only
libc, libdl, libm, libEGL and libGLESv2 (libc++ static). Our stack matches theirs where it counts: minigbm gralloc
(`cros_gralloc_handle`), Mesa EGL, `/dev/dma_heap/system` (no `reserved` heap; they moved off it anyway).

**Steps:**
1. Kernel (boot 19): their SENINF/CAMSV drivers and `kernel-camera.patch` onto ACK 6.12 (6.18 → 6.12: the
   pad-based `v4l2_get_link_freq()` goes back to the control-handler form; check the PHY driver and the streams
   API in 6.12), sensors and focus motor on, DT nodes rebased onto 6.12's krane dts, and
   `bringup/kernel/dw9768-power-while-streaming.patch`. info.txt lists the i2c clients, `/dev/v4l-subdev*`, the
   video4linux names and the media graph, so the probe result needs no one at the Duet.
2. HAL live over the tunnel first (as with gbos-charge): the prebuilts, the provider from the v7 zip and a vendor
   copy of `libcamera_metadata.so`, run from `/data/local/tmp` or bind-mounted; `scripts/symcheck.py` against our
   vendor first; the provider's camera AIDL version against the system's compatibility matrix. Into `vendor.sh`
   (fetched by `sources.sh`, pinned by sha256, never committed) once photos work.
3. Scope of the first version: preview and photos on both cameras, fixed focus. Recording (the encoder, codec2,
   `media_profiles_V1_0.xml`) comes with hardware video decode (COMPAT #19, #35), which needs the same codec2 work.

**Also in their tree, for the animation speed (FINDINGS "Animation speed, boot 17"):**
`patches/external_drm_hwcomposer_mdp3_rotation.patch` (32 KB) teaches drm_hwcomposer to rotate 90°/270° layers with
the MDP3 rotator (a V4L2 mem-to-mem device) before scan-out, so they stop falling back to the GPU
(`IsClientLayer`: `rotate90 && !CanPreRotate`); `patches/frameworks_base_hwui_gl_prerotation.patch` (15 KB) is the
HWUI side. Our drm_hwcomposer is Cuttlefish's prebuilt APEX, so using the first means building drm_hwcomposer.
