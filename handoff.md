# Googlebook OS on Lenovo Chromebook Duet — Handoff

Dec 4, 2026 · @myat (first written Nov 2)

## Project stopped (Dec 10, 2026)

The user stopped the project after using boot 18 on the Duet. Googlebook works on the Duet but stays laggy: SystemUI
dropped 63% of its frames (median 36 ms, p90 97 ms) because the Mali-G72 is saturated, partly by rotating every frame
for the sideways panel (~7.5 ms), and Googlebook's desktop UI is built for much faster laptops (FINDINGS
"Animation speed, boot 17"). The build host is being wiped; only this repository remains.

- **On the Duet's eMMC:** boot 18 (charge limit, sleep, the mDNS fix, background cpusets; all checked on the Duet).
  Its remote access points at a build host that no longer exists: turn it off with Settings > Developer options >
  USB debugging. The tunnel pins the old host's key, so it can't connect to anyone else at that address.
- **Built but never sent:** boot 19 (cameras: kernel patches 0009-0011, vendor.sh step 9f), QEMU-checked only.
- **Not in git, lost with the host:** the images (build/out/archive), the downloads (dl/), the Duet's logs
  (build/duet-logs), and the secrets in ~/.config/gbos-duet (tunnel keys, Discord webhook). To rebuild:
  `scripts/sources.sh all`, `scripts/kernel.sh all`, then graft, hybrid, vendor, rebuild, build_usb, build_installer
  (README); remote access needs new tunnel secrets (docs/remote-access.md).
- **If anyone resumes:** the biggest open speed item is rotating on the display side instead of the GPU (the kukui
  port's drm_hwcomposer MDP3 rotation patch, FINDINGS "Cameras: the plan"). The alternative the user was offered:
  the kukui LineageOS port itself (Android 16, made for this tablet; no Google Play by default).

## TL;DR

Porting Googlebook OS to the Lenovo Chromebook Duet (MT8183, Cortex-A73/A53, 4 GB) looks feasible. Under QEMU, on an
emulated ARMv8.0 CPU (the Duet's ISA level), the real Googlebook framework now boots all the way to the desktop.

- **Goal:** a flashable Googlebook OS image for the user's Duet (codename krane), booted in ChromeOS developer mode.
- **Done:** feasibility research, plus a QEMU build that boots the real Googlebook framework, SystemUITitan and
  NexusLauncher to `sys.boot_completed` on `-cpu cortex-a72`, with zero illegal-instruction crashes. With setup skipped,
  the Googlebook desktop and taskbar render. With 4 GB (as on the Duet), about 1.0 GB is used at the setup wizard,
  and about 1.3 GB at the desktop, with near-zero memory pressure and no low-memory kills. A cold boot takes about
  21 minutes under TCG; a warm boot with saved data takes about 8 and lands on Googlebook's login screen.
- **Fixed since Nov 2:** the boot blocker was two Googlebook lazy HALs that `DesktopRepairModeService` waits for, not
  one. Both are grafted from mica and run (see Boot blockers). Several pipeline bugs were also fixed, including an
  unsigned framework-res.
- **Live USB for the Duet (Dec 4–5):** `build/out/gbos-duet-usb.img.zst`, built by `kernel.sh` + `build_usb.sh`,
  instructions in `docs/duet-usb.md`. ChromeOS stays on the eMMC.
  - **Kernel:** our own ACK 6.12 kernel with the MT8183/krane drivers built in.
  - **Composer:** drm\_hwcomposer instead of the virtio-only ranchu HWC3.
  - **Boot image:** a depthcharge FIT signed with the developer keys; init finds the stick by
    `androidboot.boot_part_uuid`.
  - **Tested:** under QEMU, booting the image file as the Duet would (see Build pipeline).
  - **Not tested:** depthcharge itself and the MT8183 drivers, which only the Duet can test.
  - **On the Duet so far (Dec 5–6):** attempt 1 wrote the `.zst` raw ("no bootable system"); attempt 2 loaded the
    kernel and rebooted; attempt 3's logs showed the kernel running without interrupts (`MTK_IRQ` was off, see
    Gotchas) and panicking when init couldn't find the stick. Fixed, plus `scripts/dtcheck.py` against the next
    such gap. The next image also has fixes taken from the kukui LineageOS port (DRM master, touch rotation,
    keyboard top row, Bluetooth firmware, battery uevents; `notes/FINDINGS.md`).
  - **Attempt 4 (Dec 6, image of Dec 5 17:51): Googlebook's setup wizard on the Duet, usable.** Touchscreen,
    volume and power keys work; Wi-Fi lists networks (it has never connected: COMPAT #14). Since then, every
    boot's kernel log and logcat are meant to be saved on the stick (partition `GBOS-LOGS`, readable from
    ChromeOS), and `dlkm_loader` no longer runs under our kernel.
  - **Attempt 5 (Dec 6 09:13, image of 08:33): the Mali GPU works** (Mesa Panfrost; "much smoother"). Battery,
    charging through the hub's PD port and the power button work. Wi-Fi stays "Saved". **The logs were lost**:
    the logger stopped right before making the boot folder (COMPAT #24). Boot 6 drops the GPU's CPU fallback
    and makes the logger restart and report its steps.
  - **Attempt 6 (Dec 6 10:47, image of 10:20, "boot6b"): Wi-Fi connects** (WPA3, after `sae_pwe=2` and `pmf=1`).
    **Setup can't finish:** online, Google's checkin sees a Dell mica on its factory build and requires an update
    nothing here can install, and setup offers no way past it (COMPAT #26). **The logs vanished again**, this
    time with the logger proven to have run all session (pstore console): nothing written through the mounted
    FAT reached the stick, while Android's ext4 `/metadata` on the same stick kept its writes (COMPAT #24).
    Privacy policy and Terms (web pages) make the screen flicker (COMPAT #25). Boot 7 lets setup skip the network
    (`ro.setupwizard.require_network` removed from product in `graft.sh`), makes `GBOS-LOGS` ext4 with a copy on
    `/metadata` and read-back probes, and drops the Wi-Fi bring-up logging.
  - **Attempt 7 (Dec 6 14:26, image of 12:42): setup finishes** (Wi-Fi skipped) **and the logs survive** (ext4:
    the whole session, every read-back probe "ok"). HDMI works. Wi-Fi connected after setup; ~3 min later SystemUI
    crash-looped: SIGILL (`ldaprb`) in mica's TensorFlow Lite, loading the back gesture's model, which Google's
    servers switch on once online (COMPAT #25; boot 6's "flicker" was very likely the same). Also the emulator's
    MultiDisplayProvider flooding logcat. Boot 8 swaps in TFLite 2.11.0 built for ARMv8.0 (Maven Central), drops
    MultiDisplayProvider, and removes the logs' `/metadata` backup and probes (ext4 works).
  - **Attempt 8 (Dec 6 16:12, image of 15:27): stable online for ~8 h.** SystemUI ran the back gesture's model on
    the ARMv8.0 TFLite (COMPAT #25 fixed); back swipe, Google sign-in and the Play Store work. Broken: web pages in
    Chrome (its GPU process crash-looped on the emulator's SwiftShader Vulkan, #28), the brightness slider (the
    composer couldn't write the root-owned backlight, #10), Bluetooth (no controller: GKI's 8250 core had no ports,
    so the UART never probed, and the modules weren't loaded, #5). The user's Bluetooth keyboard works only in
    ChromeOS. Boot 9 drops Vulkan on the Duet, chowns the backlight, adds `8250.nr_uarts=4` and loads `hci_uart`,
    and carries the 8b hardware list (#27) and the removal of `bt_vhci_forwarder`.
- **Not done:** audio and sensors HALs, suspend, install to eMMC.
  SELinux is still permissive.

## Key findings

The stock Googlebook image cannot run on the Duet's CPU. The working approach is a hybrid: the native layer from Google's ARMv8.0 Android Desktop emulator image, plus Googlebook's Java layer, which runs on any CPU.

1. **The real Googlebook images are built for ARMv8.2.** Dell mica (build 16471258) and HP quartz both set `cpu_variant=cortex-a55`. 962 of the 2484 system/vendor ELFs contain inlined LSE atomics and `ldapr`, including `linker64`, bionic libc, `libutils` (`RefBase::incStrong`) and libbinder. The Duet's A73/A53 cores are ARMv8.0, so every process would crash with an illegal instruction (SIGILL).
2. **The other three Googlebooks are x86.** lapis (ASUS), moonstone (Acer) and ruby (Lenovo) don't help.
3. **One image is ARMv8.0-clean:** Android Studio's "Google APIs Desktop (Preview)" arm64 system image, API 37.1 (build CLE3.260929.004, `desktop_generic-userdebug`).
   - Its LSE instructions all sit in outline-atomics helpers behind a runtime check.
   - It booted on QEMU `-cpu cortex-a72` (no LSE) with zero SIGILLs.
   - It's the same Android release, but plain AOSP desktop: no Googlebook shell or services.
4. **Googlebook OS is a forked framework, not just apps.**
   - Mica's `services.jar` is 35 MB, against 26 MB in the emulator.
   - It adds `desktop-services.jar` (7 MB) to system\_server.
   - Grafting the apps alone failed: system\_server couldn't find the class `DesktopDeviceStatePolicy$Provider`.
5. **The JNI boundary matches.** The emulator's native libraries register 5,195 JNI methods, and every one has an identical signature in mica's framework, services and framework-graphics jars. Mica adds only 21: brotli, ukey2, trusttoken and `ProfileDetectionService`.
6. **The hybrid runs.** Emulator native libraries plus mica's Java framework, apps and overlays booted system\_server and desktop-services for 30+ minutes with no crashes, until the watchdog issue below.
7. **Mica's Rust code is ARMv8.0-clean.** That includes `libdesktop_power_jni` and the VPD HAL. Rust dylibs are toolchain-hash-specific, though, so they must ship with their own libstd and companion dylibs.

## Boot blockers (fixed Dec 4)

`DesktopRepairModeService` (in `desktop-services.jar`) blocks boot phase 520 on two lazy AIDL HALs that the emulator
image lacks. With either one missing, system\_server's watchdog kills it.

1. `readPostManufacturingConfig()` calls `ServiceManager.waitForService("vendor.google.desktop.vpd_executor.IVpdExecutor/default")`.
   - **Fix:** `vendor.sh` adds mica's Rust HAL `vendor.google.desktop.vpd_executor.vpd-executor`, its VINTF fragment,
     its stock init rc and the 7 Rust dylibs the emulator vendor lacks.
   - It then calls `getValue(RO_VPD, "post_manufacturing_config")`. That fails on QEMU (no VPD), and the exception is
     caught.
2. `removeRepairPartitionIfNotKept()` then calls `RepairPartitionUtil.removePartition()`, which calls
   `waitForService("com.google.android.desktop.ISuperPartitionUtils/default")`.
   - **Fix:** `graft.sh` adds mica's system\_ext HAL `super-partition-utils` plus `libsuper_partition_utils_aidl_V1.dylib.so`.
   - On boot it runs `lpmodify remove /dev/block/by-name/super super_partition_utils_repair`, which succeeds as a no-op.

Two things made the Nov 2 attempt fail, besides the missing second HAL:

- **SELinux:** both binaries keep mica's file labels (`vpd_executor_exec`, `super_partition_utils_exec`), which the
  emulator policy doesn't define. init then refuses `ctl.interface_start` with "Could not get process context", even in
  permissive mode, so the lazy HAL never starts. Both rc files now get `seclabel u:r:su:s0`. Since Dec 7 the files'
  own labels are valid too: `vpd_executor_exec` is defined in `sepolicy/gbos.cil` and super-partition-utils is
  `system_file`, so init may execute them when enforcing.
- **Not the cause:** the Rust dylibs. Mica's and the emulator's export identical symbols (same toolchain), and mica's
  Rust code is ARMv8.0-clean. The separate `/vendor/lib64/gbos` dir and `LD_LIBRARY_PATH` wrapper are gone.

Other blocking `waitForService` calls in `desktop-services.jar` only run on demand: the ARC/Chrome data importers, and
`AppTunerMonitor`, which is gated by `ro.desktop.app_tuner.supported` (mica doesn't set it). All its other HAL lookups
use `waitForDeclaredService`, which returns null when the HAL isn't in VINTF.

## Environment and layout

All work lives on an Azure ARM64 VM (Ubuntu 22.04, Neoverse-N1, 31 GB RAM, about 248 GB disk), under `~/gbos-duet`. It had 8 cores on Nov 2 and 4 on Dec 4, when the machine was replaced and everything was rebuilt from the scripts. There's no `/dev/kvm`, so QEMU runs in slow software emulation (TCG).

| Path | What it holds |
| --- | --- |
| `notes/FINDINGS.md` | Running log of every finding, in more detail than this doc |
| `notes/jni/` | `dexnatives.py` (dex native-method parser) and the `emu.txt` / `mica.txt` JNI lists |
| `scripts/` | Build pipeline, lpunpack/lpmake, ISA scanners, QEMU launcher, guest shell helpers |
| `keys/` | AOSP public test keys: platform, testkey, shared, media, networkstack |
| `dl/mica.raw`, `dl/super/` | Dell mica recovery disk and its extracted super partitions |
| `dl/emu/arm64-v8a/` | Unpacked emulator image (`super/`, `kernel-ranchu`, `ramdisk.cpio`) |
| `dl/cf/` | Cuttlefish arm64 image (source of SwiftShader `vulkan.pastel.so`) |
| `build/stage/` | Staged system, system\_ext, product, vendor trees (SELinux xattrs kept) |
| `build/parts/`, `build/out/` | Packed ext4 images; `disk.raw`, `initrd.img`, `serial.log`, sockets, screenshots |
| `build/out/gbos-duet-usb.img[.zst]` | The Duet live-USB image (`build_usb.sh`); `build/out/usb/` keeps its kpart, FIT and `.its` |
| `kernel/duet.config`, `kernel/cmdline-duet.txt` | Duet kernel config fragment and kernel command line (in git) |
| `kernel/patches/*.patch` | Applied to the ACK tree by `kernel.sh config`. 0001: the krane's IT6505 DP bridge + DPI (external display). 0002: Android's graphics group may take DRM master (drm\_hwcomposer vs minigbm on mediatek-drm). 0003: sbs-battery returns ENODATA for the RunTimeToEmpty read that Krane's EC tunnel refuses |
| `kernel/dtcheck-known.txt` | Reviewed list of krane DT nodes that have no driver in our build, with reasons (`scripts/dtcheck.py`) |
| `kernel/ack/`, `kernel/out/` | ACK android16-6.12 source and build output (not in git; `kernel.sh` fetches and builds) |
| `docs/duet-usb.md` | How to put the Duet in developer mode, write the stick, boot it, and read logs after a failed boot |
| `dl/fw/` | linux-firmware Wi-Fi (QCA6174 SDIO) and Bluetooth (QCA6174 UART) files for the Duet |

| Download | Source | SHA-256 |
| --- | --- | --- |
| Dell mica recovery 16471258 | [dl.google.com](https://dl.google.com/device/recovery/mica-user/16471258/recovery.zip) | cb68dd6d…a645d7 |
| Emulator Desktop API 37.1 arm64 r01 | [dl.google.com](https://dl.google.com/android/repository/sys-img/android-desktop/arm64-v8a-37.1_r01.zip) | sha1 146d3b4b…10b89 |
| Cuttlefish arm64 16373615 | [ci.android.com](https://ci.android.com/builds/submitted/16373615/aosp_cf_arm64_only_phone-userdebug/latest/aosp_cf_arm64_only_phone-img-16373615.zip) | 051caf80…c85c18 |
| kukui LineageOS port v7 (Mesa Panfrost source) | [github.com](https://github.com/alpha-liu-01/android_device_google_kukui/releases/download/lineage23-v7/lineage-23.2-kukui-20261113o.zip) | 09422400…a92d26 (its vendor.img: 0af521ee…34bce) |
| HP quartz recovery 16560795 | [dl.google.com](https://dl.google.com/device/recovery/quartz-user/16560795/recovery.zip) | (compared only, raw deleted) |

`scripts/sources.sh` installs the packages, downloads and checks the images, unpacks them and mounts them. The loop mounts under `/mnt/gb`, `/mnt/emu` and `/mnt/cf` don't survive a reboot: run `scripts/sources.sh mount` before re-running the build.

## Build pipeline

After `scripts/sources.sh`, these scripts run in order and turn the downloads into a bootable QEMU disk. Each is idempotent over `build/stage/`.

0. `scripts/vendor.sh` stages the vendor partition:
   - The emulator's vendor, plus SwiftShader `vulkan.pastel.so` from Cuttlefish and guest-rendering props.
   - fstab by partition name, static-IP adb networking (QEMU only), and the ranchu sensors and fingerprint HALs removed.
   - Mica's VPD executor lazy HAL (see Boot blockers).
   - drm\_hwcomposer (Cuttlefish's vendor APEX) in place of ranchu HWC3, `client` backend. It is plain KMS, so the
     same vendor drives virtio-gpu and mediatek-drm.
   - `gbos-logsave` (`vendor/bin/gbos-logsave.sh`, started in `on init`): wherever the stick's `gbos_logs`
     partition exists (the Duet, `GUEST=usb`), it writes each boot's dmesg, logcat, pstore and props there. See
     "Inspecting the guest".
   - `dlkm_loader` and the zram modprobe from `init.ranchu.rc` only for `androidboot.gbos.target=qemu`: they load
     the emulator kernel's modules, which fail under ours.
   - **GPU (Dec 6):** the kukui port's Mesa 25.3 Panfrost GLES driver (`/mnt/kukui/vendor`, from `sources.sh`) in
     `/vendor/lib64/egl` and `libgallium_dri.so`. `ro.hardware.egl` comes only from the command line
     (`androidboot.hardwareegl`): `mesa` on the Duet (`kernel/cmdline-duet.txt`), `angle` under QEMU (`run_qemu.sh`
     swaps it; `EGL=mesa` keeps Mesa, and SurfaceFlinger then aborts: no Mali). Boot 5's per-boot selector and CPU
     fallback were removed once the GPU worked. Details: FINDINGS, "GPU: Mesa Panfrost".
   - Real-hardware pieces, which are inert under QEMU:
     - The Ethernet feature, so EthernetService does DHCP.
     - Wi-Fi and Bluetooth firmware (the BT NVM under the name the DTS asks for), and our kernel's modules in
       `/vendor/lib/modules/gbos`.
     - Input config: IDC files that turn the Goodix touchscreen/pen by 270 degrees like the display, and a keylayout
       for the keyboard cover's top row (`Vendor_18d1_Product_503c.kl`, built from `Generic.kl`).
     - `gbos.rc`: density from the command line; on the Duet, Wi-Fi module loading and a no-suspend wakelock.
     - `persist.sys.disable_rescue=true`, so a crash loop on the Duet stays up for adb instead of rebooting.
     - Most of these came from the kukui LineageOS port's findings on krane (`notes/FINDINGS.md`).
     - Duet-only and QEMU-only init steps are keyed on `androidboot.gbos.target`: `duet` in `kernel/cmdline-duet.txt`,
       `qemu` in `run_qemu.sh`'s default command line. `gbos-net`'s static IP only runs for `qemu`, so on the Duet
       the hub's NIC gets DHCP from EthernetService.
1. `scripts/graft.sh` builds the base tree in `build/stage/`:
   - **system:** the emulator's.
   - **system\_ext:** the emulator's, with AOSP SystemUI, Launcher3, Settings and GoogleSdkSetup swapped for mica's SystemUITitan, SettingsGoogle, NexusLauncherRelease, SetupWizardDesktop and friends, plus mica's permission, sysconfig and overlay files.
   - **product:** mica's whole partition, keeping the emulator's `etc/selinux`.
   - **super-partition-utils:** mica's system\_ext lazy HAL (see Boot blockers).
   - **Signing:** re-signs build-key APKs with AOSP test keys and patches `plat_mac_permissions.xml`.
2. `scripts/hybrid.sh` puts mica's Java layer onto the staged system partition:
   - `system/framework` jars and framework-res, with all preopt code dropped.
   - Mica's `etc/classpaths` protobufs.
   - App `oat/` folders removed.
   - `libdesktop_power_jni` plus its Rust dylibs.
   - Mica's extra permission and sysconfig files, minus the strict-signature list.
   - framework-res re-signed with the AOSP test platform key, and the cert checked.
3. `scripts/rebuild.sh` packs each `build/stage/<p>` into ext4 under `build/parts/`, then calls `build_qemu_disk.sh`.
   A partition is repacked only when its staged tree changed (fingerprint of names, sizes, mtimes, modes, owners,
   links and SELinux labels in `build/parts/<p>.manifest`; `FORCE=1` repacks all). Usually that's vendor alone, so
   a rebuild takes seconds instead of 1.5 minutes. The default disk:
   - Builds `super` with `lpmake.py`.
   - Writes a single GPT disk with vbmeta, super, metadata and userdata partitions.
   - Builds an initrd whose fstab points at `/dev/block/by-name/*` and contains the host adb key.
   - To skip the first-boot dexopt (about 25 minutes on 4 cores), shut the guest down cleanly and run
     `scripts/save_data.sh`. Then pass `KEEP_META=$PWD/build/out/keep-meta.img KEEP_DATA=$PWD/build/out/keep-data.img`
     to `rebuild.sh`. Use absolute paths, and always use the two images as a pair (userdata is metadata-encrypted).
4. `scripts/run_qemu.sh` boots it: `MEM=4096 setsid scripts/run_qemu.sh &` (setsid forks, so the shell returns at once).
   - Machine: `virt`, `-cpu cortex-a72` (ARMv8.0, no LSE), one vCPU per host core (`SMP=`), virtio-gpu 2D.
   - Graphics: ANGLE on SwiftShader, composed by drm\_hwcomposer's `client` backend.
   - The default disk uses the emulator's kernel and `initrd.img`. `GUEST=usb` boots the live-USB image instead (below).

**Duet live USB** (after the steps above):

5. `scripts/kernel.sh` fetches ACK android16-6.12 into `kernel/ack/`, installs the Rust toolchain ACK pins (rustc 1.82.0
   via rustup in `~/.cargo`, plus bindgen), and configures it: `gki_defconfig` plus
   `kernel/duet.config`. It then builds `Image`, the krane DTBs and the Wi-Fi modules into `kernel/out/`.
   - Incremental rebuilds take minutes; from scratch, about 35 minutes on 4 cores.
   - `kernel/patches/*.patch` are applied to the ACK tree first, once each (`git apply`). 0001 adds the IT6505 DP
     bridge and enables DPI, for an external display. 0002 lets drm\_hwcomposer take DRM master over from
     minigbm (both use `card0`, because mediatek-drm has no render node). 0003 keeps Krane's battery uevents
     flowing. 0002 and 0003 come from the kukui LineageOS port, with 0002 narrowed to the graphics group.
   - The config step fails if `olddefconfig` drops any option the fragment asks for, or any `gki_defconfig` option
     outside a short allowlist of toolchain and debug extras (`ok_drop` in `kernel.sh`). That's how the missing
     ashmem was caught.
   - `kernel.sh toolchain` alone (re)installs rustc and bindgen. `all` runs fetch, toolchain, config and build.
   - Run `vendor.sh` and `rebuild.sh` again after a kernel build, so `/vendor/lib/modules/gbos` matches the new kernel.
6. `scripts/build_usb.sh` writes `build/out/gbos-duet-usb.img` (14 GiB) and `.img.zst`:
   - First, `scripts/dtcheck.py` checks both krane DTBs against the kernel: every enabled node with a `compatible`
     needs a driver string in the Image or a module, or an entry in `kernel/dtcheck-known.txt`. Otherwise the
     build stops. That catches missing SoC drivers that QEMU can't (MTK\_IRQ, PWRSEQ\_SIMPLE).
   - The partitions come from `build/parts` and `initrd-gbos.img`; the kernel from `kernel/out`.
   - Partition 6, `gbos_logs`, is an empty ext4 (FAT32 until boot 7; label `GBOS-LOGS`, `LOGS_MB`, default 1 GiB) at the end of the
     disk, for `gbos-logsave`. userdata stays partition 5.
   - **Reproducible layout (Dec 6):** super has a fixed size (`SUPER_MB`, default 7 GiB; the partitions need about
     5.7 GiB), so metadata, userdata and gbos\_logs keep their offsets when system or vendor grow. The mkfs calls
     use fixed UUIDs, hash seeds and timestamps (`E2FSPROGS_FAKE_TIME`). Two builds from the same parts differ
     only in the GPT's random GUIDs and KERN-A's FIT timestamp, which the guest never writes. `build/out/usb/state.txt`
     records what a saved QEMU first boot depends on: the partition table, the metadata and gbos\_logs filesystems,
     and the system, system\_ext and product fingerprints. Vendor, system\_dlkm and the kernel aren't in it.
   - The kpart is a FIT (lz4 Image, uncompressed ramdisk, both krane DTBs), signed with the vboot developer keys
     from `vboot-kernel-utils`.
7. `GUEST=usb setsid scripts/run_qemu.sh &` boots that image file the way the Duet would:
   - Same kernel, ramdisk and command line. Only the console moves to ttyAMA0, and `%U` is filled in.
   - The disk is on virtio-scsi, like a USB stick.
   - A first boot formats userdata, so it takes as long as a cold boot.
   - It runs on a qcow2 overlay (`build/out/usb-test.qcow2`), so the image stays pristine for writing to a stick.
     Each run starts a fresh overlay, so it's always a first boot. `OVERLAY_KEEP=1` resumes the last one instead.
   - **Warm boots (`WARM=1`, Dec 6):** after a cold boot reaches `boot_completed`, `scripts/qemu_stop.sh` shuts the
     guest down from inside and `scripts/qemu_warm_save.sh` keeps the overlay as `build/out/warm/usb-warm.qcow2`,
     with a copy of `state.txt`. `WARM=1 GUEST=usb setsid scripts/run_qemu.sh &` then starts a new overlay on top
     of that saved first boot, as long as `state.txt` still matches. New vendor files and a new kernel show
     through, because the guest never writes super. The boot image and app compilation are already done, along
     with the userdata format and the setup of the encryption key. When the state doesn't match, it says what
     differs and boots cold. Changes to system, system\_ext or product need a cold boot and a new save.
   - `scripts/qemu_wait.sh '<guest shell condition>' [timeout] [poll]` waits until the condition holds in the
     guest (over the serial shell), e.g. `'[ "$(getprop sys.boot_completed)" = 1 ]'` or
     `'pidof gbos-hwcheck'`. Run it in the background and stop QEMU as soon as the change is verified.
   - **Two guests at once (Dec 8):** `QRUN=<dir> ADBPORT=5556 VNC=2 [OVERLAY=<file>] scripts/run_qemu.sh` puts the
     second guest's sockets, serial log and clean-stop marker in `<dir>`; `gsh.py`, `qemu_wait.sh` and
     `qemu_stop.sh` take the same `QRUN` (they find their QEMU by its serial-socket path, not by name). Worth it when
     one guest waits on I/O (the eMMC tests). Never edit `qemu_wait.sh` while one runs: bash reads scripts as it goes.
   - **The installed eMMC:** `scripts/test_installer.sh install|update|logs|permissive` runs the installer's test
     mode (QEMU sd-card as the eMMC, `build/out/installer/emmc.img`); `GUEST=emmc scripts/run_qemu.sh` boots that
     disk from the sd-card (mmcblk0, as on the Duet; too slow to finish a first boot), `EMMC_BUS=scsi` from
     virtio-scsi (fast). `build/out/installer/emmc-installed.img` is a copy of the last fresh install.
8. On the Duet: follow `docs/duet-usb.md`.

**Inspecting the guest:**

- `python3 scripts/gsh.py '<cmd>' 200` runs a command as root over `build/out/serial.sock`. Only one client can be connected at a time.
  - The command's output goes to `/dev/gsh.o` (tmpfs) first and is printed after a marker, so it can't interleave
    with the console's echo of the command.
  - Under heavy load, or with big output such as a full logcat, the serial shell can still stall: use adb for those.
- `adb connect 127.0.0.1:5555` works once `gbos-net` sets a static IP. It goes offline whenever system\_server restarts.
  Under `GUEST=usb` (target `duet`) there's no `gbos-net`: EthernetService gets the address from QEMU's DHCP, and
  the same `adb connect` works once Android is up.
- **The stick's log partition** (`GBOS-LOGS`, mounted at `/mnt/vendor/gbos_logs` in Android from boot 10; boots 7-9 used
  `/mnt/gbos_logs`, which vold's start-up sweep of `/mnt/` can take away: boot 9 lost its logs that way). From the host, after QEMU has
  stopped, copy it out of the overlay with `qemu-img dd -f qcow2 -O raw bs=1M skip=13312 count=14336
  if=build/out/usb-test.qcow2 of=logs.raw`, then `sudo mount -o loop,ro`. qemu-img's `count` counts from the
  start of the image, not from `skip`; the offset is partition 6's start in MiB (`sgdisk -i 6`).
- `echo "screendump $PWD/shot.ppm" | socat - UNIX-CONNECT:build/out/mon.sock` grabs the screen. Convert it with PIL.
- **On the Duet, every boot:** `GBOS-LOGS` on the stick has the boot's `kernel.txt`, `logcat.txt*`, `info.txt`,
  `props-boot-completed.txt` and the previous boot's pstore (`docs/duet-usb.md`, "Logs on the stick"). The user
  can open it in ChromeOS's Files app. Over Wi-Fi: `adb connect <duet-ip>:5555`.
- **On the Duet:** after a failed USB boot, `scripts/duet-logs.sh`, run as root from ChromeOS's VT2, collects pstore,
  `/var/spool/crash`, the firmware event log and more into Downloads, with a `summary.txt`. The user fetches it
  from GitHub with `curl ... | sudo bash` (`docs/duet-usb.md`), so it must be pushed first. Logs from the user go in
  `build/duet-logs/` (gitignored).
- `scripts/poll_boot.sh` waits until SystemUI starts, `boot_completed` is set, or system\_server hits a fatal error. It also shows the two Googlebook lazy HALs and honours `INT=<seconds>`.
- `scripts/symcheck.py <elf> <libdir>...` checks statically that a grafted binary's libraries and symbols resolve. Run it before spending a boot cycle.
- To reach the desktop without the setup wizard, run as root: `settings put global device_provisioned 1; settings put --user 10 secure user_setup_complete 1; pm disable-user --user 10 com.google.android.desktop.setupwizard; pm disable-user --user 10 com.google.android.setupwizard`. The main user is 10 (headless system user).
- Stop the VM with `pgrep -x qemu-system-aar | xargs kill`. Don't use `pkill -f`, which kills your own shell.

## Gotchas learned

Each of these cost a boot cycle; check them before changing the pipeline.

| Area | Gotcha | What works |
| --- | --- | --- |
| Signing | The emulator uses Google dev-keys, not AOSP test keys | Re-sign all build-key APKs on both sides (cert prefixes are mapped in `graft.sh`) |
| Signing | Re-signing networkstack (`e0d4…`) crashes system\_server with "Signature mismatch" | Leave it alone: it shares a UID with apps inside APEXes (tethering, cellbroadcast) |
| Signing | `preinstalled-packages-strict-signature.xml` pins certificates | Delete it from staged system |
| SELinux | Mica's product sepolicy was compiled against a different platform policy | Keep the emulator's `product/etc/selinux`. Our additions go into vendor (`sepolicy/`); the Duet still boots `androidboot.selinux=permissive` |
| SELinux | init loads `precompiled_sepolicy` and ignores the CILs while the sha256 companions match (they do) | `sepolicy.sh compile` (vendor.sh step 10) compiles on the host with upstream secilc 3.10 and sets the two Android header bits upstream lacks |
| SELinux | vendor_init (vendor `.rc`, vendor `build.prop`) may not set system properties or hold wake locks; permissive only logs it | Such settings go in system_ext's `gbos-system.rc` (`graft.sh`) |
| SELinux | init rejects a vendor `.rc` property trigger that vendor_init may not read ("unexported property trigger"; permissive only logs a `user_avc` from init). `ro.boot.*` and `vendor.*` are always allowed | Triggers on system properties such as `init.svc.<platform service>` go in system_ext's `gbos-system.rc` |
| SELinux | Permissive mode logs one denial per (domain, target type, class): boot 10 showed 1 of mica's 9 unnamed system_server services | Judge permissive denial lists as kinds, not objects. Name a service or property group from mica's contexts, not from the log; test under `SELINUX=enforcing` in QEMU |
| SELinux | sysfs paths with a probe-time number (`mediatek-drm.8.auto` in boot 11, `.10.auto` in boot 12, same kernel) change from boot to boot, so a genfscon with the number misses | genfscon matches by string prefix (longest rule wins): end the rule before the number (`.../mediatek-drm`). Check every new label in info.txt's labels line |
| Users | Googlebook runs the desktop as user 10; user 0 is a headless system user. `cmd notification post` as the shell posts for user 0, unseen (boot 11) | `su 2000 cmd notification post -u <user> ...` with `am get-current-user`; user 10's shell uid is refused |
| Bluetooth | mica's product `build.prop` carries Google's desktop Bluetooth settings, made for Intel controllers (`device/google/desktop/bluey/bluetooth.prop`): the Microsoft HCI extension (opcode 0xfc1e). The QCA6174 doesn't know it, and the stack aborts on each timeout (boot 12) | Override in `gbos-system.rc`'s Duet early-init (`bluetooth.hci.msft_vendor_opcode 0`): early-init setprops beat build.prop. Check that block's other settings against the stack's real property names before trusting them (the A2DP offload ones there are read by nothing) |
| Bluetooth | Googlebook's Bluetooth APEX dropped `bluetooth.le.disable_apcf_extended_features` (the kukui/trogdor fix for the QCA6174A's APCF reply) | `bluetooth.core.le.vendor_capabilities.enabled=false` (`gbos-system.rc`). Check a stack property's name in its `libbluetooth_jni.so` before relying on it |
| Audio | The emulator's HAL opens the PCM with the app's channel count and doesn't convert; the Duet's mic PCM takes only stereo | The audio policy's input profile lists only what the device takes (stereo, 48 kHz); AudioFlinger converts |
| VINTF | servicemanager refuses a VINTF-stable service no manifest declares ("Could not find ... in the VINTF manifest"); it checks SELinux first, so a denial hides it | System-side services: mica's fragment into `system/etc/vintf/manifest` (`graft.sh`). Test with a reboot. Restarting servicemanager in a running guest left keystore2 and the suspend service abort-looping (Dec 7; the same fragments boot cleanly) |
| Preopt | Mica's oat/vdex is cortex-a55 code (LSE) | Drop all preopt; ART recompiles on first boot (slow under TCG) |
| Rust | Mica and emulator Rust dylibs differ in bytes but export identical symbols (same toolchain, different `-mcpu`) | Add only the dylibs the emulator lacks; never overwrite the emulator's. Check with `symcheck.py` |
| SELinux | Grafted mica binaries keep labels the emulator policy lacks; init won't start them ("Could not get process context"), even in permissive mode | `seclabel u:r:su:s0` in their rc files, and file labels the policy knows (`selabel.py check` fails the build otherwise) |
| HALs | The ranchu sensors multihal and fingerprint HAL abort with no emulator host | Removed their init rc and VINTF manifests from vendor |
| HALs | Googlebook services block boot on lazy HALs that only exist in mica | Graft the HAL (it's started on demand); decompile with jadx to find `waitForService` callers |
| Graphics | The emulator vendor has only gfxstream (host GPU) | `vulkan.pastel.so` from Cuttlefish, `ro.hardware.egl=angle`, `ro.vendor.hwcomposer.mode=client` |
| Disks | virtio-mmio disk order is hard to predict | One GPT disk, with fstab pointed at `/dev/block/by-name/*` |
| Console | The serial shell hangs when a heavy `logcat` runs under load; `sudo` turns `~` into `/root` | Short commands, absolute paths; restart the VM if the console wedges |
| Tooling | Ubuntu's `dexdump` can't parse current hidden-API flags; there's no `lpunpack`/`lpmake` | Use the custom `dexnatives.py`, `lpunpack.py` and `lpmake.py` in `scripts/`; jadx 1.5 decompiles the jars |
| Host | `fs.protected_regular=2`: root can't write a user's file in sticky `/tmp`. This silently left framework-res unsigned | Root-owned temp files under `build/`; `hybrid.sh` now verifies the cert |
| Data reuse | Hand-written `dd` offsets went wrong once and caused a boot loop (init reboots to "bootloader") | Only use `scripts/save_data.sh`, which copies by GPT name and fsck-checks metadata |
| Inspecting | Under TCG, SwiftShader composition saturates the CPU; `dumpsys meminfo` times out even at 240 s | Sum `Pss` from `/proc/*/smaps_rollup` as root |
| adb | After the VM restarts, adb keeps a stale "offline" device | `adb kill-server` before reconnecting |
| Privapp | `ro.control_privapp_permissions=enforce` | Copy mica's privapp-permission XMLs along with its apps |
| Graphics | Ranchu HWC3 refuses every DRM driver but `virtio_gpu` | drm\_hwcomposer from Cuttlefish's vendor APEX |
| VINTF | One HAL declared twice (APEX fragment + vendor manifest) makes the whole device manifest fail to parse; servicemanager then finds nothing and boot stalls before `/data` | Remove the vendor copy (`hwc3.xml`) when a vendor APEX brings its own |
| Kernel | First-stage init treats a listed ramdisk module that fails to load as fatal | `initrd-gbos.img` has no modules; our kernel has virtio and the Duet drivers built in |
| Kernel | `gki_defconfig` uses `CMDLINE_EXTEND` with `kvm-arm.mode=protected` | `CONFIG_CMDLINE=""`, KVM off |
| Kernel | GKI leaves the DMA-BUF system heap, zram and virtio to vendor modules | Built in (`duet.config`) |
| Kernel | ACK 6.12's ashmem is a Rust driver. Without rustc, `olddefconfig` silently drops `CONFIG_RUST` and `CONFIG_ASHMEM`; the system still boots, but every app that makes a shared bitmap crashes ("Failed to create shared Bitmap!", the setup wizard first), leaving a black screen | `kernel.sh toolchain` installs rustc 1.82.0 + bindgen; MODVERSIONS off (RUST needs it off without debug info); the config step now also flags dropped `gki_defconfig` options |
| Boot | `androidboot.boot_part_uuid` only resolves MMC, NVMe or SCSI disks | USB sticks are SCSI; QEMU tests use virtio-scsi |
| Boot | depthcharge's lz4 decoder takes only the frame format with independent blocks, and no compressed ramdisk | `lz4 -12` (checked in `build_usb.sh`); `compression = "none"` on the ramdisk |
| Shell | `pkill -f <pattern>` also matches your own shell's command line | `pgrep -x`, or kill by PID |
| Data | An all-zero userdata partition boot-loops: fs_mgr sees "No magic", tries to mount an existing encrypted fs ("read_key failed in mountFstab"), and init reboots to the bootloader | Put an empty ext4 on it (as `build_qemu_disk.sh` always did); Android reformats it inside dm-default-key on first boot |
| Console | `loglevel=7` for the whole boot sends every Android init message to the console; the UART (or fbcon on the Duet) falls minutes behind and throttles boot | `loglevel=7` only until Android's early-init (`gbos.rc` writes `/proc/sys/kernel/printk` 4), so pstore's console record has the full kernel boot. No `console=ttyS0` on the Duet: nobody reads it without a SuzyQ cable, and at 115200 baud a full log would stall the kernel for seconds |
| Kernel config | `make gki_defconfig`, then merging `duet.config` into that `.config`, kept every "default ARCH_MEDIATEK" symbol off, because the full `.config` already said `is not set`. `MTK_IRQ` (sysirq) was off, so no SoC interrupt worked on the Duet: no USB, so first-stage init timed out on the boot disk and panicked. QEMU can't catch this, since virt has no sysirq | `kernel.sh` merges the two fragments (`gki_defconfig` + `duet.config`) and then runs olddefconfig. `MTK_IRQ=y` is now listed in `duet.config` too |
| Display (Duet) | mediatek-drm has no render node, so minigbm allocates on `card0`. The allocator service opens it first and becomes DRM master; drm\_hwcomposer (system:graphics, no CAP\_SYS\_ADMIN) then can't `SET_MASTER` ("DRM/KMS master access required"), and SurfaceFlinger aborts with "HWC did not hotplug". QEMU never shows it: minigbm uses virtio-gpu's render node | Kernel patch 0002: the graphics group may take master over. Look for "takes DRM master over" in dmesg |
| Bluetooth | The krane DTS asks `btqca` for `qca/nvm_00440302_i2s_eu.bin`: `mt8183-kukui-krane.dtsi` overrides the base `mt8183-kukui.dtsi`'s `nvm_00440302_i2s.bin`. Boots 8b and 9 had the file renamed to the base name (read from the wrong DTS file): "QCA Failed to request file", no controller | Install linux-firmware's `nvm_00440302_i2s_eu.bin` under its own name (`vendor.sh`, boot 10). Check the compiled DTB (`dtc -I dtb`), not one source file |
| Notifications from scripts | `cmd notification post` as root returns 0 and posts nothing | Post as the shell user: `su 2000 cmd notification post ...` (`gbos-bt.sh`) |
| `gsh.py` output | Lines starting with a kernel timestamp are dropped (console noise filter), so `dmesg` output looks empty | Prefix them: `dmesg \| ... \| sed "s/^/> /"` |
| Bluetooth retries | A controller whose first power-on fails is never listed over mgmt and never retried; `HCIDEVUP` doesn't list it either | Unbind and bind the serdev device (`/sys/bus/serial/drivers/hci_uart_qca`); patch 0004 powers ROME off on unbind (`gbos-bt.sh`) |
| Input (Duet) | The panel is portrait-native and the display is turned 270 degrees, but touch isn't turned with it: swipes arrive 90 degrees off (seen by the kukui port) | IDC `touch.orientation = ORIENTATION_270` for `Vendor_27c6_Product_0e30/0e31` |
| SELinux labels | `sed -i` on a staged file replaces it with a new one without the `security.selinux` xattr (and may change its mtime and mode). Permissive mode doesn't notice; enforcing would refuse the file | Edit staged files with `sedl` in `vendor.sh` (restores the label). `vendor.sh` fails if any staged file ends up unlabeled. `graft.sh` sets the product `build.prop`'s label and mtime back by hand |
| Rescue Party | On a userdebug system it only stays off while a USB gadget is connected. The Duet has none, so a crash loop ends in "reboot recovery", which on a Chromebook is a plain reboot: the evidence is lost | `persist.sys.disable_rescue=true` in vendor `build.prop` |
| Logs | ChromeOS's crash reporter takes the failed boot's `dmesg-ramoops` record out of pstore at boot, and without crash-report consent keeps nothing (`/var/spool/crash` stays empty). Only `console-ramoops` survives | Make the console record complete (see Console). `duet-logs.sh` also saves crash\_reporter's lines from `/var/log/messages` and the ramoops settings |
| Logs (Duet) | Nothing Android logs survives where you can read it: dmesg and logcat are in RAM, and `/data` is metadata-encrypted | The stick's own log partition (ext4 since boot 7, FAT32 before), written by `gbos-logsave` (`e2fsck -p` before mounting, a `sync` every 15 s). Boot 7's backup copy on `/metadata` and read-back probes went once ext4 kept everything |
| Logs (Duet's stick) | On boots 5 and 6, nothing written through the mounted FAT32 reached the stick ("Generic External", usb-storage, no caching mode page), while ext4 `/metadata` kept its writes. QEMU can't show this: its disk is virtio-scsi `scsi-hd` | Test storage changes on the Duet with probes (write, `sync`, `echo 3 > drop_caches`, read back) and raw partition copies from ChromeOS, not only in QEMU |
| Vulkan | `ro.hardware.vulkan=pastel` in `vendor/build.prop` offered SwiftShader Vulkan on the Duet; Chrome ran its ANGLE on it and its GPU process crash-looped (pages flicker) | The command line picks the driver: pastel only in `run_qemu.sh`; the Duet has none and no Vulkan features |
| Serial ports (GKI) | `SERIAL_8250_RUNTIME_UARTS=0`: the 8250 core never registers, every MediaTek UART fails with -EINVAL, so no Bluetooth (its chip is on UART1) | `8250.nr_uarts=4` in `kernel/cmdline-duet.txt` |
| Backlight | drm\_hwcomposer (`system:graphics`) can't write root-owned `/sys/class/backlight/*/brightness`; each failure drops a frame (black flash) | `gbos.rc` chowns `brightness` and `bl_power` at early-boot |
| `find /` in a test shell | Walking `/proc` oopsed our kernel in `proc_map_files_readdir` (QEMU) and rebooted it | Search specific paths, never `/` |
| Stick updates and Android's caches | Android notices a changed system only through the combined `ro.*.build.fingerprint` of all partitions (package parser cache, post-update work). Ours never changed, and some changed APKs keep 2009 mtimes | `rebuild.sh` tags vendor's fingerprint with a hash of system, system\_ext and product. A vendor-only change keeps the tag (WARM boots stay warm); a system change makes the next boot a post-update boot, in QEMU too |
| Warm snapshot after an update test (Dec 7) | Two traps in `qemu_warm_save.sh`. (1) Flattening a longer chain with `qemu-img convert -B` copies only the top layer: the layers between are dropped silently. Saving from the update test's chain (overlay → copy of the first boot → boot 9 image) lost the first boot's metadata writes; the next boot found "corrupted xattr block" on sda4 (metadata), went to recovery, then the bootloader, in a loop. (2) An update through qemu-nbd writes KERN-A..super into the overlay, and a saved copy would hide later builds' system | Copy the overlay, then safe `qemu-img rebase -b <image>` (copies whatever differs from the new base), then keep only clusters after the end of super (`--strip` for a saved file). Don't delete a chain's middle layer until a save from it has booted |
| Hardware features | The emulator's vendor declares and simulates a phone's hardware (fingerprint, cameras, UWB, vibrator, phone sensors), so setup offered fingerprint enrollment | `vendor.sh` step 3b: remove the simulations, `gbos-duet-hardware.xml` withdraws the rest; check with `pm list features` |
| Native code in mica's apps | Mica's APKs bundle libraries built for ARMv8.2 that only load on some code paths, e.g. SystemUI's TFLite once Google's servers enable the back gesture's model (boot 7 crash loop). QEMU never reached it | `scripts/apk_isa_scan.sh` scans every library inside every APK; `isa_realhits.sh` separates code from data. Rerun it whenever mica's apps change. Fix by swapping in a same-version ARMv8.0 build (TFLite from Maven) |
| Setup (online) | The device presents itself as a Dell mica on its factory build (`ro.build.fingerprint` from mica's product), so Google's checkin requires an update in setup that nothing here can install: an endless loop | `ro.setupwizard.require_network` removed from product (`graft.sh`): skip the network in setup, add Wi-Fi and the account afterwards |
| Setup under QEMU | With Ethernet and internet, setup checks in at once, but under TCG the guest runs at load 60: setup ANRs and restarts, and doesn't reach the update step in 15 minutes | Read setup's decisions from the log (`SetupWizard` tag) rather than driving it; or find a faster guest |

## Next steps

The per-device plan for all Duet hardware (kernel status, which HAL to use, evidence, order) is in
[`notes/HARDWARE.md`](notes/HARDWARE.md).

QEMU now reaches the Googlebook desktop. What's left in QEMU is cleanup; the main work is Duet hardware.

**Updates (the user asked, Dec 6: "is it possible to make updates work, as there are many good updates"):**
- Google's own OTAs can't apply here: they are A/B payloads for Dell's mica (kernel, vendor, firmware partitions
  for its hardware), checked against mica's exact partitions, and the stick has no A/B slots or boot control.
- **App updates** come through the Play Store once signed in: `graft.sh` re-signs only APKs with the device makers'
  build keys (platform, testkey, shared, media), so Google-signed apps keep their signatures. Platform-signed
  Googlebook parts (SystemUI, Settings, launcher) only change with an OS update.
- **OS updates, our way:** rebuild from Google's newer images: the emulator's desktop system image
  (`sys-img/android-desktop`, our system/vendor base) and a newer Googlebook recovery image (mica, or another
  model such as HP quartz, already newer: 16560795 vs mica's 16471258). Deliver them **without wiping the stick's
  data**: rewrite only KERN-A and super, keep metadata and userdata (the fixed layout was made for this; same
  signing keys, so the data stays valid). Then a newer mica fingerprint may also end setup's required-update loop
  online. Steps: (1) **done in boot 10:** `scripts/duet-update.sh`, a data-keeping stick update from ChromeOS's VT2 (also saves the user from redoing setup on
  every test image); (2) find how to discover newer recovery images; (3) later, KERN-A/KERN-B with depthcharge's
  own try/success flags, for updates from inside Googlebook with a fallback.
- **The test stick may be wiped** (the user, Dec 7): data-keeping updates are a convenience for test boots, not a
  rule. Use a full write when it tests more or keeps things simple: a new partition table, a fresh first boot, or
  the first boot under a new SELinux mode (an update never runs first-boot code: encryption setup, setup wizard,
  app installs).

**QEMU follow-ups:**

- [x] Verify the VPD fix, and fix the second blocker (super-partition-utils).
- [x] Get SystemUITitan and NexusLauncher to render (setup wizard skipped).
- [x] Measure idle RAM with `MEM=4096`.
- [ ] SELinux (COMPAT #12): enforcing on the Duet. Done Dec 7: policy compiled at build time (`sepolicy/`,
  `scripts/sepolicy.sh`), every staged file's label checked, boot 10's denials answered (notes/FINDINGS.md,
  "SELinux"). QEMU boots fully enforcing (Dec 7: no crashes, adb, all our settings applied; mica's system_server
  services and properties named; three VINTF fragments added). Boot 12 (Duet, permissive, Dec 7): the new policy
  loaded; 1385 denial lines (notes/FINDINGS.md, "Boot 12 on the Duet"). Its labels line showed the DRM label's path
  wrong: the `mediatek-drm.N.auto` number changes from boot to boot (8, then 10). Boot 13's policy labels it by
  prefix, plus the wakeup sources, the EC's extcon, the pen battery and the ADC; info.txt's labels line now covers
  those too. **Boot 13 stays permissive** (Bluetooth's full path hasn't run yet; its denials come first). **Boot 14:
  enforcing, as a full write.** Before it:
  - Boot 13's labels line: every path should show its new type, none plain `sysfs`. The sensor hub kept its numbers
    in boots 8, 10, 11 and 12 (`cros-ec-dev.2.auto`, `cros-ec-sensorhub.3.auto`); recheck it each boot anyway.
  - Decide `vendor.desktop.snapshot_collector.*` (mica's system_ext label for its `snapshotservice` domain, which our
    policy lacks: a vendor type `priv_app` may set, or nothing), wpa_supplicant's `user root` (AOSP's rc runs it as
    `wifi` with NET_ADMIN and NET_RAW), and the remaining kinds in FINDINGS' list.
  - Look at `lost` in the first `gbos-audit` line (boot 12: check it).
  - Zero `hal_power_default` denials: libperfmgr retries a denied write every 500 ms forever, flooding the logs
    (notes/FINDINGS.md, "The retry loop, stressed"). Under enforcing QEMU, label the stand-ins in `/dev/gbos-power`.
    Seen under QEMU (Dec 8): the thermal HAL's service and binder calls both ways, and `fwk_stats_service`.
  - The permissive kpart (`kern-a-permissive.bin`) is the way back.
- [x] Bluetooth HAL: started only once gbos-bt.sh has a working controller (boot 12 image), so it can't spin a core
  or block binder calls when there's none. Our scripts and the two mica HALs still run as `su`:
  domains of their own come after that.
- [ ] Optional: copy the mica-only system apps GameControlsInputProcessorService and Protips. Not IppPrintService:
  three of the 22 libraries it needs (`libqpdf`, `libcupsfilters`, `libusb`) use ARMv8.1 atomics; build those for
  ARMv8.0 first (notes/FINDINGS.md, "Printing"). Network printing goes through AOSP's BuiltInPrintService, already
  in the image (untested).
- [x] **Boot 13 image (Dec 7 18:31; booted Dec 8 01:58, logs read Dec 9):** `build/out/archive/gbos-duet-usb-20261207-boot13.img.zst`,
  sha256 `c7f36913…63e2a526`, sources at `3dfe2cf`, briefing `build/out/briefing-boot13.md`. **Bluetooth works**
  (first try with CPU 0's 100 µs wake-up limit; no aborts; the keyboard connected) and **printing works** (network
  printer, Android's built-in print service). The user's crashes came from boot 12's second session on the same
  stick: the battery page's cause is Android's USB service never starting (no `android.hardware.usb.host`
  declared). Notes: notes/FINDINGS.md, "Boot 13 on the Duet"; logs `build/duet-logs/boot13-20261208`.
- [x] **Boot 13b image (Dec 8; booted Dec 9 08:33 on a freshly written stick; logs read Dec 9: Tips and Task Manager
  work, Bluetooth's first try again, the compilation never ran in its 9 minutes; notes/FINDINGS.md, "Boot 13b on the
  Duet"):** `build/out/archive/gbos-duet-usb-20261208-boot13b.img.zst`, sha256
  `8d521aab…20cd8eb7`, sources at `656f2a1`, briefing `build/out/briefing-boot13b.md`. Warm QEMU check passed
  (Task Manager). Contents: mica's serviceability app (Task Manager and Tips crash without it: COMPAT #29),
  the kernel with sdhci-pci and Terminus 16x32, Android's console pinned to 8x16. Warm QEMU check: Task Manager
  opens for user 10 without "Failed to bind". **The battery page still crashes in 13b** (its cause, the missing USB
  service, is fixed in 14). 13b's checks: Tips and Task Manager; Bluetooth's first try again (then drop gbos-bt's
  lower-speed tries); the UART's overrun count in thermal.txt, and whether a key ever repeats by itself (a lost
  key-release); the dexopt result.
- [x] **Boot 14 (Duet, Dec 9 09:09–11:47 UTC; logs `build/duet-logs/boot14-20261209-194932`; FINDINGS "Boot 14 on the
  Duet"):** the user: "everything seems ok". The power HAL, the battery page and app compilation work; cool (41 °C
  average, never throttled); two background crashes from the freezer (COMPAT #29); no Bluetooth keyboard used.
  gbos-dexopt's property fix is in vendor.sh for the next image. **Boot 15's briefing sent Dec 9** (update command at `5309a1b`; it adds
  the Bluetooth key-repeat check and an app-start impression); boot 16's goes after 15's logs.
- [x] **Boot 15 (Duet, Dec 9 12:21 UTC, 6 minutes; logs `build/duet-logs/boot15-20261209-202851`; FINDINGS "Boot 15 on the
  Duet"):** overlay planes work (8.8% of the pixel work off the GPU; no visual problems); Bluetooth aborted once on a
  truncated LE report and the UART overran 5 times (new: watch in 16); Task Manager crashed in use (freezer race,
  COMPAT #29). **Boot 16's briefing sent Dec 9** (update command at `6adcf80`). Next: the freezer fix, the per-layer
  compositor probe, the eMMC install (the user: the stick is too slow to feel speed changes). **Image (rebuilt Dec 9; sent Dec 9 after 13b's logs, update command at `59623bc`):** `build/out/archive/gbos-duet-usb-20261209-boot14.img.zst`,
  sha256 `875f17b8…f58f1a463`, sources at `9ad7ec4` built with `GBOS_HWC=client` (the drm_hwcomposer client backend,
  as before; patch 0006 is in its kernel but does nothing without overlay planes), briefing
  `build/out/briefing-boot14.md` (fill in the duet-update.sh commit when sending). New on Dec 9: `android.hardware.usb.host`
  declared, the battery page's fix (COMPAT #29). Warm QEMU check: the feature listed, UsbService started (`dumpsys usb`
  with its host manager), the power HAL running, 0 crashes, 0 failed node writes. The Dec 8 build (`…20261208-boot14-superseded…`,
  `bb281904…`, sources `b6456b6`) is superseded. Contents: 13b plus the libperfmgr
  power HAL and the formattable `/data`. Still permissive: enforcing waits for 13b's denials (the 13b briefing had
  promised it for 14; the 14 briefing says it moved). QEMU, alone: cold boot 25.8 min, no crashes, the hints move the
  limits; saved as the warm snapshot.
- [ ] **Speed (the user prefers speed to a cool Duet, Dec 8):** in order of payoff for the risk:
  1. Compile the built-in apps after each update on the Duet (COMPAT #34): `cmd package bg-dexopt-job` from a
     gbos service once boot completes, Duet only (QEMU's TCG would take hours); measure app starts before and after.
  2. A power HAL with interaction and launch boosts (COMPAT #13). Dec 8: the kukui port's libperfmgr HAL is
     grafted (vendor.sh step 9b, 005545a): our powerhint.json (touch: little 1716 MHz, big 1989 MHz, GPU 800 MHz
     floors; launch: everything at full speed for up to 5 s; Battery Saver caps the big cores at 1508 MHz and the GPU
     at 500 MHz; no hint: the lowest floors). QEMU: works with stand-in nodes (it has no cpufreq or devfreq); under
     stress a failing write loop costs about 1% of a core but floods the logs, and the Duet's boot 12 logs show all
     five paths exist. Boot 14, alone with the formattable `/data` (one speed change per boot). info.txt answers
     it 5 minutes after boot (running, failed writes, each node's value or MISSING) and again with the hint counts.
  3. Overlay planes in drm_hwcomposer (`generic` backend; QEMU first, then the Duet). The kukui port runs the
     generic backend on krane with `vendor.hwc.drm.scale_with_gpu=true` and a kernel patch,
     `bringup/kernel/mtk-drm-mt8183-min-fb-size.patch` (MT8183's mode_config min width/height 1 instead of 64): the
     status bar is 42 px wide in panel orientation, AddFB2 refused it, and drm_hwcomposer's contiguous client range
     then sent the launcher to the GPU too (their measurement: 91% of the pixel work while scrolling the home
     screen). Our kernel has their sbs-battery fix (patches/0003) but not this one.
     Dec 8: **boot 15's image** = boot 14 + overlay planes: `kernel/patches/0006` (applies to our 6.12.97
     unchanged), vendor.sh step 6 `vendor.hwc.backend_override=generic` + `vendor.hwc.drm.scale_with_gpu=true`
     (our Cuttlefish drm_hwcomposer has both), and info.txt's compositor lines (per-layer composition, the GPU's
     share of the pixel work, refused framebuffers). QEMU: works (notes/FINDINGS.md, "Overlay planes"); the gain
     needs the Duet. `build/out/archive/gbos-duet-usb-20261209-boot15.img.zst`, sha256 `c94d1f53…71b81fcc`, sources
     at `9ad7ec4` (rebuilt Dec 9 on the new boot 14, with USB host; warm QEMU check: generic backend, 0 failed
     commits, 0 refused framebuffers, UsbService and the power HAL up, 0 crashes); briefing `build/out/briefing-boot15.md` (fill in COMMIT; send after boot 14's
     logs). An installer for a validated boot 14 builds from `9ad7ec4` with `GBOS_HWC=client`; for boot 15, from
     the same tree without it (the switch goes once 15's planes work on the Duet).
     Boot 15 stays as built (Dec 9): its vendor fingerprint tag equals 14's (`gfa5bcb5a`, `build/build1[45]b.log`), so
     Android sees no update between them, the apps 14 compiles stay compiled, and the planes are the only change the
     user can feel. Anything touching system, system_ext or product changes the tag (and throws compiled code away).
  4. Hardware video decoding (COMPAT #35): a large job.
- [x] **Boot 16 (Duet, Dec 9 16:32 UTC, 6 minutes; logs `build/duet-logs/boot16-20261210-004022`; FINDINGS "Boot 16 on
  the Duet"):** the user: "everything works". Task Manager lists the open apps; Diagnostics shows battery health (88%)
  and the CPU temperature (our thermal HAL); 0 crashes, 0 ANRs; 0 UART overruns with the planes on, so the planes stay
  and `GBOS_HWC=client` goes (after the installer is built from this tree). The freezer crash wasn't reproduced (not
  fixed). Too short for the compositor and compile probes. **Next: the eMMC install of exactly this image** (below).
  The build notes as they were:
- [x] **Boot 16 (after 15): Task Manager's open apps and Diagnostics' battery health and CPU temperature** (the
  user, Dec 9; COMPAT #29, #13; FINDINGS, "Task Manager's open apps, Diagnostics' battery health..."). In the
  image: mica's procfs reader with mica's SELinux domain (graft.sh, sepolicy/gbos.cil); kernel patch 0007 (sbs
  `state_of_health`); our thermal HAL, `tools/gbos-thermal.c` (vendor.sh step 9c, replaces the example APEX). QEMU
  checked by hand before the build (thermal path and health property with fake trees). Built Dec 9 (`build/boot16b-build.log`; archived as
  `gbos-duet-usb-20261209-boot16.img.zst`, sha256 `b2274cb0…7e2b`); briefing `build/out/briefing-boot16.md` (fill in
  COMMIT; send after boot 15's logs). QEMU cold boot: 0 system_server crashes; the thermal HAL init-started in
  hal_thermal_default, AIDL 3 connected, no fake thresholds; opening Task Manager made init start the procfs reader
  (domain procfs_reader, 0 "Waited one second") and Task Manager listed the running apps with CPU and memory. Warm
  save updated. Warm boot with a planted battery and planted zones: Diagnostics showed 93 %, 5000 mAh and 80.1 °C on
  screen. The only system-side change since boot 13's staged system is the procfs reader (git diff 3dfe2cf..: graft.sh;
  the rest is vendor-side, already in 14 and 15). It includes boot 15's planes: if 15's planes fail, rebuild with `GBOS_HWC=client`. It changes system_ext, so the fingerprint tag changes and apps compile again.
  Left for a later image: the colour mode set to Natural (the per-frame SurfaceFlinger line; boot 15's briefing asks
  about colours first), and gbos-bt's retry ladder pruned to try 1 (`sh -n` the staged script; leave try 1 alone).
- [ ] **SELinux enforcing pass, prepared while 14 and 15 run:** policy for boots 13 and 13b's remaining kinds (COMPAT
  #12), checked under enforcing QEMU, where `Access denied finding property` names the `vendor_default_prop` reads.
  A boot of its own later.
  A real thermal HAL and SVS save heat and power, not time: after those.
- [ ] (Boot 13 image.) The Cell Broadcast apps are removed, and AOSP's CellBroadcastLegacyApp with them: no modem. On the Duet they had done no
  harm (boot 11: no crash). Under QEMU load, though, their service ANR'd in the network stack's process, which got
  the network stack killed and system_server restarted ("Lost network stack"; notes/FINDINGS.md, "SELinux" section).
  QEMU check: the packages are gone, and networkstack and telephony stay quiet.
- [ ] (Boot 13 image.) mica's repair-mode app is removed (boot 12: it crashed twice more) (COMPAT #29). Boot 11's only app crashes
  were its boot receiver, on users 0 and 10, asking Dell's serviceability service for the VPD. QEMU check: no
  system_server trouble from DesktopRepairModeService, and Settings opens.

**Duet bring-up (live USB):**

- [x] Kernel: ACK android16-6.12 + MT8183/krane drivers built in (`kernel.sh`, `kernel/duet.config`).
- [x] Composer that isn't tied to virtio: drm\_hwcomposer, `client` backend. It honours the panel's `rotation`.
- [x] depthcharge image: a FIT with explicit nodes, a vboot developer-key kpart, a KERN-A partition, and the disk
  found by `androidboot.boot_part_uuid=%U` (`build_usb.sh`).
- [x] The same image boots under QEMU with our kernel and the Duet command line (`GUEST=usb`).
- [x] **First boot on the Duet** (`docs/duet-usb.md`): done Dec 6, the setup wizard with touch, Wi-Fi and the
  keys working. Still to check on hardware (dmesg and logcat are in `GBOS-LOGS` now): the keyboard cover, patch
  0002's "takes DRM master over", the first-boot Wi-Fi timeout on later first boots. The trouble spots listed
  before the boot were:
  - DSI panel or backlight bring-up: a black screen, but pstore shows Android running.
  - minigbm's "mediatek" dumb-buffer path, or drm\_hwcomposer on mediatek-drm. The DRM master clash is handled
    by patch 0002, untested on hardware.
  - USB stick enumeration timing before first-stage init: init waits for the boot partition UUID.
  - Touchscreen orientation (IDC from the kukui port's findings, untested here) or keyboard-cover input.
- [x] Wi-Fi: works (Dec 6), connected during setup on a first boot. If `wlan0` is ever missing on a first boot:
  the SDIO firmware download timed out during the first-boot disk writes (kukui port); unbind/bind
  `ath10k_sdio`, or reprobe it from `gbos.rc` after boot.
- [ ] Bluetooth: boot 10 (Duet) loads the NVM and completes setup, then the first long reply (Read Local Supported
  Commands, ~71 bytes) never arrives whole and `hci0` never comes up (FINDINGS, "Boot 10 on the Duet"). Boot 11: a
  re-probe at 3 Mbaud works (`gbos-bt`). Boot 12: the HAL starts once the chip is up and the stack takes it, then
  aborts 22 times: 15 on mica's Microsoft HCI extension setting (boot 13: off), 7 on lost bytes. Boot 13 tests
  whether CPU 0's deep idle states cause the loss (FINDINGS, "Boot 12 on the Duet": how to read the result). Then
  pairing and the keyboard.
- [x] Chrome on the Mali (boot 9: no Vulkan) and brightness (boot 9: backlight chown): both work (the user, boot 9).
- [ ] Dell's service apps (repair mode, Tips, Task Manager) crash binding `VendorServiceabilityService`: stub or disable.
- [x] Audio: the speaker works (boot 10); the mic works in Chrome (boot 11) and Google Recorder (boot 12). It was far too quiet: the DMIC has no codec gain and the
  emulator HAL adds none (boot 11: a kernel capture gain, ×16 like the kukui port). The emulator policy's FM tuner and
  telephony inputs show up as a phantom "external microphone" (boot 11: removed).
- [x] Sensors: auto-rotate and adaptive brightness work (boot 10): the emulator's multihal with the kukui port's IIO
  sub-HAL, our identity axis map.
- [ ] GPU: Panfrost is in the kernel. Needs Mesa (GLES/Vulkan via PanVK) for Android, built for ARMv8.0, and
  the drm\_hwcomposer `generic` backend with overlay planes. The kukui port's Mesa 25.3 build is a graft
  candidate.
- [ ] Suspend: blocked on the live USB (wakelock in `gbos.rc`). Test on eMMC.
- [ ] Install to eMMC, replacing ChromeOS (approved by the user, Dec 7; design in `docs/emmc-install.md`). Dec 8: the
  prototype exists (`scripts/build_installer.sh`, `installer/init`, `tools/gbos-keys.c`). QEMU tests
  (`scripts/test_installer.sh`, `GUEST=emmc scripts/run_qemu.sh`; notes/FINDINGS.md, "The eMMC installer under
  QEMU"): Install, first-stage boot from the eMMC and Copy logs work. The first run's `/data` was 8 MiB (fix: `/data`
  formattable, zeroed userdata payload, 005545a). Rerun: all five work (install; boot to the desktop with a 17 GiB
  `/data`, on virtio-scsi since QEMU's SD card is too slow for a whole first boot; Copy logs; Update, data kept;
  Permissive), and the menu with real key presses (`test_installer.sh menu`: a short press on Install cancels, a
  2.5 s one starts it). Every driver the installer needs is built in. The first start after an install has a long
  black screen (format + first boot): the install briefing must say up to 15 minutes, don't power off.
  Build the installer in the same build as the validated live image, at its commit: its fstab guard reads the
  current stage, and its KERN-A comes from the current kernel tree. **Dec 10: built from boot 16** (validated by the
  user), `build/out/archive/gbos-duet-installer-20261210-boot16.img.zst`, sha256 `ea5db4ee…e449`, payload hashes equal
  to boot 16's partitions; the two-disk boots pass under QEMU both ways; `dev_boot_usb` is in the SPI flash (FINDINGS,
  "Two disks"). Briefing `build/out/briefing-emmc16.md` (no repo command in it), **sent Dec 10** after the advisor's
  review: a Windows download check first (step 0), the installer's no-menu fallback, no sleep yet, the speed test after
  a restart. **First run on the Duet (Dec 10):** booted, menu and keys work; stopped at the payload check
  (PAYLOAD-SUPER doesn't match; nothing written), on two sticks. **Cause: my write steps.** ChromeOS had the old live
  stick's ext4 `metadata`/`userdata` mounted during `dd`, and their write-back landed in the new super's zero tail. The
  briefing had dropped the `umount` line (FINDINGS "The PAYLOAD-SUPER mismatch"). Rewrite steps with an unmount gate
  and a ChromeOS-side check of all seven payloads were sent (`build/out/briefing-emmc16-rewrite.md`, also in
  docs/emmc-install.md). Every future stick-writing briefing carries the unmount gate. **Installed Dec 10:** the user
  wrote the stick with Rufus instead; the check passed and the install finished. Next: the first start from the eMMC,
  the cold starts after a restart and the logs via Copy logs (`build/out/briefing-emmc16-after.md`, sent). After the install: the user's logs
  come through the installer's Copy logs onto its exFAT partition (Windows); compare Chrome's and Settings' cold starts
  after the compile with the stick's (2.02 s, 3.88 s, boot 14). The next live image (boot 17) builds from the current
  tree: no `GBOS_HWC` switch, the dexopt property fix, the UART `rx:` counter, kernel 0008 (battery level
  uevents: the level updated late on battery, the user, Dec 10). Boot 16e (first eMMC start, Dec 10, `build/duet-logs/emmc16-20261210-024131`): starts from the eMMC; the battery gap
  confirmed; Chrome 159 dies at start (no GL fallback without Vulkan, `kSkipVulkanBlocklist`): fixed in the tree by
  init writing `/data/local/chrome-command-line` (graft.sh; check chrome://version under QEMU when boot 17 is built).
  Speed after the compile still unmeasured (no restart yet). Two Bluetooth aborts on a cut-short LE report (UART). **Boot 17 (built Dec 10):** remote access, the main item
  (docs/remote-access.md; QEMU-tested on the Duet's image under enforcing: FINDINGS "Remote access"), plus the Chrome
  flags file, kernel 0008, the dexopt fix and the UART `rx:` counter. Installer image
  `build/out/archive/gbos-duet-installer-20261210-boot17.img.zst` (sha256 `6fb9e74f…6b5930a`), installed with the
  stick's Update mode; briefing `build/out/briefing-boot17.md`. The user's decisions (Dec 10): the VM's login stays
  as it is (option D, no fail2ban or key-only); I may install updates and do what the goal needs through the tunnel
  without asking; **every restart of the Duet is announced on Discord first** (they choose the internal disk at the
  developer screen). After their update: `adb connect 127.0.0.1:15555`; check the `Remote access:` line in info.txt, that adbd
  doesn't announce itself by mDNS (`getprop init.svc.mdnsd`, logcat; the name is an identifier), the "USB debugging
  connected" notification (`dumpsys notification`), and `/data/local/chrome-command-line`;
  Chrome 159 after its Play update (the user opens it twice); measure cold starts myself (`wm_activity_launch_time`,
  after a restart announced on Discord). Then sleep (boot 18). QEMU note: `OVERLAY_KEEP=1` (GUEST=usb) works again; its
  code was lost Dec 8, so GUEST=usb boots between Dec 8 and 10 were all first boots.
  **Boot 17 on the Duet (Dec 10, 07:35 UTC):** updated, Chrome works (the user), remote access works (I connect
  through the tunnel; `adb root`). Found and fixed in the tree since (untested in an image): adbd's mDNS announcement
  on Wi-Fi (`gbos-mdnsguard.sh`), and the charge limit, which did nothing (`tools/gbos-charge.c`, vendor.sh 9e;
  FINDINGS "Charge limit"). **Live on the Duet until its next restart:** the `_adb` DROP rule, and
  `/data/local/tmp/gbos-charge test-service` (root cgroup) holding the EC at 80/80, the user's setting. After any
  restart before the next image: run `gbos-charge get` first (does the EC keep 80/80 across a reboot?), then
  `cd /data/local/tmp; setsid ./gbos-charge test-service </dev/null >/dev/null 2>&1 &`, move its pid to
  `/sys/fs/cgroup/cgroup.procs`, and call `service call com.android.server.desktop.power.IDesktopSettingHealthService/default
  1 i32 2` twice (the first gets DeadObject). Until the next image, turning the limit off in Settings only works
  while that copy runs. Animations: the user finds them sluggish; measured GPU-bound (shade about 20 fps), and
  uclamp, blurs off and a fixed GPU clock changed nothing (FINDINGS "Animation speed, boot 17";
  `scripts/duet-anim-bench.sh`). The structural fix is hardware planes via HWUI pre-rotation (kukui's patch), a
  project of its own. Next image's checks: `vendor.gbos-charge` running and "registered", the framework's "Sending
  SustainParams" reaching it, `iptables -L oem_out` with the `_adb` rule, no apexd "is crashing". The USB-debugging
  notification is still unchecked (`dumpsys notification --noredact | grep -iE "adb|debugg"`).
  **Speed and sleep (Dec 10, later):** the user wants everything worked on. Live on the Duet now, besides the above:
  background cpusets on 0-3 (also in the tree); Dell SupportAssist uninstalled for user 10 (check Play didn't
  reinstall it). Tried and dropped: full compile, swappiness (inconclusive), uclamp, blurs off, GPU at 800 MHz
  (FINDINGS "Memory and app switching", "Animation speed, boot 17"). Sleep is in the tree, untested
  (`gbos-sleep.sh`, `androidboot.qemu.allowsuspend=1`; COMPAT #7). Next: a live suspend test with the user at the
  Duet (asked on Discord): `pm_test` stages first (freezer → core), then `deep` with the RTC armed at ~90 s; the
  user presses a Bluetooth key, then the power key, at ~20 s; console_suspend off, pm_print_times and
  pm_debug_messages on, run detached with setsid. After resume: display, touch, Wi-Fi, the Bluetooth UART, audio,
  `gbos-charge get`, the tunnel's return. If it hangs: after their restart, relaunch gbos-charge, the `_adb` rule and
  the cpusets, and read pstore. The result decides boot 18 (deep or s2idle, driver fixes, autosuspend at all); then a
  QEMU check (gbos-charge registers and the framework reaches it, `_adb` in oem_out, gbos-sleep says sleep stays off
  with gbos-no-suspend held, cpusets 0-3, no apexd "is crashing"). Also asked: plugged in, stay awake (the default
  in the tree) or sleep like ChromeOS.
  **Sleep tested live (Dec 10, 09:05 UTC): works** (FINDINGS "Sleep: the first suspends"; COMPAT #7). Deep suspend on
  battery, woken by the power key; the Bluetooth keyboard can't wake it. Plugged in: stay awake while the project runs,
  then sleep like ChromeOS (the user). Live now: both boot-time wake locks released, the tree's `gbos-sleep.sh` running
  from `/data/local/tmp` in the root cgroup.
  **Boot 18 built and QEMU-checked (Dec 10, 09:35 UTC):** `build/out/archive/gbos-duet-installer-20261210-boot18.img.zst`,
  sha256 `eb438eda…bebabc` (`build/boot18-build.log`, 7.5 min). QEMU (GUEST=usb, data kept, permissive, adb through the
  tunnel on 15556): the charge service registers at boot and Settings reaches it ("charge limit 80-80%", the EC call
  fails there: no EC); the `_adb` rule is in oem_out (v4 and v6); gbos-sleep says "not a Duet", only gbos-no-suspend
  held; the three cpusets are 0-3; no crashes, no tombstones. The QEMU main log buffer is 256 KB and rotates within
  minutes: look for a service's boot lines early, or retrigger them. After the user installs it: `gbos-charge get` and
  `logcat -s gbos-charge` (the boot restore should send 80-80), gbos-sleep's lines, the `_adb` rule, the cpusets, then
  the info.txt sleep block. **Next: cameras (boot 19)**, kukui's CAMSV route: see FINDINGS "Cameras: the plan".
  **Boot 19 (cameras), Dec 10, in progress:** kernel patches 0009-0011 (SENINF/CAMSV, ov8856/dw9768 fixes, krane DT
  nodes) and duet.config build the camera drivers as modules. **`kernel/out` now holds the camera kernel: a respin of
  boot 18 would include it.** vendor.sh step 9f installs kukui's camera stack from `/mnt/kukui/vendor` (the v7 vendor
  that sources.sh already fetches for Mesa): libcamera + HAL + IPA + proxy, Lineage's AIDL provider with the V1
  interfaces, configs, tuning, the camera features; ueventd gives video/media/subdev nodes to group camera and the
  system DMA heap 0666; `gbos-camera.sh` loads the drivers synchronously at early-boot and waits (Duet only, 10 s
  max) for both sensors to bind, because libcamera enumerates cameras once at provider start and servicemanager can
  lazy-start a declared provider early. Live iteration once installed: bind-mount a fixed file over its `/vendor`
  path (check `/proc/<pid>/mountinfo` of the provider), then `setprop ctl.restart vendor.camera.provider`; kernel
  drivers: rmmod/insmod rebuilt modules (signing isn't enforced). Send boot 19 only after boot 18 is confirmed on the
  Duet. Still open from earlier: the portrait animation measurement (needs the screen on and unlocked).
  **Boot 19 built and QEMU-checked (Dec 10, ~10:30 UTC):** `build/out/archive/gbos-duet-installer-20261210-boot19.img.zst`
  (`.sha256` beside it; `build/boot19-build.log`). Camera modules load, the provider runs (hal_camera_default), 0 devices
  in QEMU, no crashes; boot 18's checks pass again. Not sent: the user hasn't installed boot 18 yet (the Duet was still
  on boot 17, tag gab6df512). Write its briefing from briefing-boot18.md once boot 18 is confirmed.
  The installer image must come from a live image with the formattable `/data` (the builder checks).
  - An installer stick written from Windows (volume-key menu), the eMMC with its own partition IDs and a KERN-B,
    and a QEMU test of the whole path first. Everything ChromeOS's VT2 does for us today needs its replacement
    before the wipe (the doc's table).
  - Developer mode stays on. Optionally set GBB flags (needs write protection off via SuzyQ/CCD) to skip the
    developer-mode screen and its 30 s delay, or sign with your own keys.
- [ ] External display over USB-C (DP alt mode, any USB-C to HDMI adapter or dock): the IT6505 bridge and DPI are
  in the DTBs (`patches/0001`, from ChromeOS via postmarketOS, which reports it working on krane with 6.12). The
  DPI tops out at a 100 MHz pixel clock, so the kernel only offers modes up to 1080p30 / 720p60. Android side
  untested: drm\_hwcomposer hot-plug of a second display, and Googlebook's handling of it. No audio over it yet.
- [ ] Trim RAM: zram tuning, preinstalled Google apps.
- [x] **adb off the network on the Duet (boot 10 image, QEMU-checked Dec 7).** It had no authorization
  (`ro.adb.secure=0`, `ro.debuggable=1`) and, on boots 6–9, listened on tcp:5555 over the Duet's Wi-Fi: with no USB
  gadget adbd falls back to the network by itself. Now, without `androidboot.gbos.adbtcp=1`: USB config "none",
  `ranchu-adb-start` (adb_enabled=1) doesn't run, and `service.adb.listen_addrs` is `vsock:5555`; with it (QEMU),
  `tcp:5555,vsock:5555`. `run_qemu.sh ADBTCP=0` boots the Duet's way (use the serial shell then). Still open: real
  keys (`ro.adb.secure=1`); vsock loopback lets local apps reach adbd if someone switches USB debugging on.
- [x] Cleanup, done Dec 6 in `vendor.sh`: `init.ranchu.rc` started `vendor.dlkm_loader` at early-init even under
  our kernel (the Duet, and `GUEST=usb`). It tried the emulator kernel's modules from `/vendor/lib/modules` and
  `/system/lib/modules`, which all failed with "Exec format error" (`struct module` size mismatch), then aborted
  with a tombstone-style backtrace on the console, about 6 s in on the Duet (the user's photo). The `modprobe zram.ko`
  next to it failed the same way (zram is built in). Both now run only for `androidboot.gbos.target=qemu`.

## Working with the user (Dec 6)

The user doesn't watch the Claude Code session. **Every request for a Duet boot, a test, an answer or any other
action goes to their Discord** with `scripts/notify.py <file>` (or stdin): it splits at Discord's 2,000-character
limit and turns mentions off. The webhook URL is a secret and stays out of the repo, which is public:
`~/.config/gbos-duet/discord-webhook` (mode 600) on the build host, or `$GBOS_WEBHOOK`.

The user replies in the Claude Code session. Logs come as files: they copy boot folders from `GBOS-LOGS` (in
ChromeOS: `/media/removable/GBOS-LOGS/boot-*`) with scp into `build/duet-logs/` on the build host and say so in the
session. (No watcher on that folder, at the user's request.)

A pre-boot briefing (goal, success and failure, tests, checklist, recovery; `COMPAT.md`, "Next boot") goes out in
full, with the image's sha256 and how to reply.

**Once a new feature works on the Duet, remove the old one it replaced** (the user, Dec 6, after boot 5's GPU:
"once the new feature works, remove the old feature"). A fallback is scaffolding for the first test; keep only what
another target really needs (QEMU has no Mali, so it renders with ANGLE: that's QEMU's renderer, not a fallback).

**`gsh.py` hides kernel-log-looking lines:** it drops every output line that starts with `[   12.345]`, because the
serial console mixes kernel messages into the command output. `dmesg | grep ...` through it prints nothing; strip
the timestamp first (`sed 's/^\[ *\([0-9.]*\)\] /\1 s: /'`) or read a file the guest wrote.

## Iteration speed: proposals (Dec 6)

Measured: vendor + repack + image take about 4 minutes on the build host. A QEMU first boot takes about 23 minutes.
The user downloads a 2.2 GB `.zst` and writes 14 GiB to the stick. super is 5.7 GB of ext4 (product 3.6 GB,
system 1.5 GB, system\_ext 352 MB, vendor 242 MB). As EROFS the same content is much smaller: mica's own EROFS
product is 1.9 GB, system 1.0 GB.

**Build, flash, test loop:**
1. **`gbos.cfg` and hooks on the FAT partition** (gbOS86's `gbos.cfg` + `deploy_stick.sh` idea). Boot options,
   mixer routes, module options, props and small scripts change from ChromeOS's Files app with no reflash. Most
   hardware experiments (audio routes, BT, sensors probing) fit this. Boot 5 had `gbos.cfg` with one setting (the
   GPU), removed with the GPU fallback in boot 6; bring it back when an experiment needs it.
2. **Write only what changed: block deltas (next, after boot 5).** The image is now reproducible (fixed super
   size, mkfs ids, GPT GUIDs and FIT timestamp; see "Duet live USB" step 6), so two builds differ only in the MiB
   blocks that really changed: KERN-A and the parts of super holding a changed partition, plus super's LP
   metadata. `mkdelta` on the build host would list those blocks and pack them (zstd, which the user's ChromeOS has: `zstd -dc | dd` wrote boot 4's stick); a
   `duet-update.sh` in VT2 would check that the stick holds the expected base build, then `dd` each block in
   place. For a vendor or kernel change that's tens of MB to copy and a few hundred MB to write, instead of 2.2 GB
   and 14 GiB, and the stick's `/data` (setup, Wi-Fi) survives, as after an OTA. A wipe (zeroing metadata, which
   makes Android format userdata again) stays an option. This replaces the earlier idea of moving vendor out of
   super onto its own GPT partition, which needed an architectural change. Boot 5 needs one full write, because
   its layout is new.
3. **EROFS (lz4hc) for system, system\_ext, product and vendor:** super goes from about 5.7 GB to about 3 GB, so
   less to copy and write for a full image. Lower priority now that deltas cover the common case.
4. **Flash from the Duet itself:** that's already how the user writes the stick (ChromeOS VT2, `dd`, image copied
   over with scp; `docs/duet-usb.md`). They have a USB keyboard and a USB-C hub (PD, HDMI, USB).
5. **QEMU test tiers (done, Dec 6):** a cold boot is about 1,370 s, of which about 1,100 s is first-boot
   compilation: odrefresh builds the boot image for 340 s, and dexopt verifies every app for 760 s. Warm boots
   (`WARM=1`, see "Duet live USB" step 7) skip both: **measured, a warm boot reaches `boot_completed` at 362 s
   of guest uptime** (zygote at 59 s, system\_server 112 s, boot animation done 344 s), against 1,368 s cold. Tiers: *smoke* (stop as soon as the change shows, often
   under 2 minutes); *warm* (needs `boot_completed`); *cold* only when system, system\_ext or product change.
   The user gets the image after the smoke test, and the full test runs while they download and flash it.
   KVM doesn't help: it only accelerates guests of the host's own architecture. This host is arm64 without
   `/dev/kvm`, the cloud offers KVM only on x86\_64 VMs, and an x86\_64 host with KVM would still emulate the
   arm64 guest with TCG. More cores on this Arm VM do help (MTTCG, dex2oat threads).
6. **`scripts/triage.py`:** turns a `GBOS-LOGS` boot folder into a de-duplicated error list and diffs it against
   the last boot's, so COMPAT.md updates take minutes.
7. **Archive every hardware-tested image**, so a known-good fallback always exists.

**The Duet's boot time** (measure on boot 5 first). **Low priority:** the user said on Dec 6 that the Duet's boot
time isn't an issue; what they wait on is QEMU tests (see loop item 5). A real Googlebook ships its boot image and
system\_server code precompiled (mica's `system_a.img` has `framework/arm64/boot*.oat`), so precompiling for
ARMv8.0 would match real devices; it's shelved unless warm QEMU boots fall short (`scripts/qemu_harvest_art.sh`
pulls the material from a first boot).
1. Boot 5's `boot_progress` events, `ro.boottime.*` and kernel timestamps give where the time goes.
2. EROFS: less I/O from the stick, which is the slowest part of a live USB.
3. Ship the first boot pre-done: run it under QEMU, then put the resulting userdata and metadata pair in the
   image, as `save_data.sh` does for QEMU. That skips app compilation and first-boot setup on the Duet. **Risk:**
   the metadata-encryption key is wrapped by software KeyMint; whether that blob is portable between QEMU and
   the Duet needs checking.
4. Console: `loglevel=7` prints thousands of lines on the 1920x1200 framebuffer console before Android starts.
   With `GBOS-LOGS` keeping dmesg, the console can go quiet if the timestamps show it costs seconds.
5. CPU governor `performance` until boot completes, as gbOS86 does.
6. GPU (Panfrost + Mesa): the biggest speed-up for everything after boot.
7. The developer screen's 30 s wait only goes with GBB flags (write protection off). That's the user's call;
   not proposed.

## Sources

- [skylartaylor/gbos-vm](https://github.com/skylartaylor/gbos-vm): Googlebook on QEMU/Apple Silicon. It's the model for the Cuttlefish vendor and image tooling.
- [bangprovn/googlebookos-tb710fu](https://github.com/bangprovn/googlebookos-tb710fu): ARM tablet port that reuses the tablet's native vendor.
- [danbyumagic/gbrunch](https://github.com/danbyumagic/gbrunch): x86 port. Its REPORT.md documents the recovery catalog.
- [Google recovery catalog](https://dl.google.com/dl/edgedl/device/recovery/production_recovery.json): lists all five Googlebook images.
- [Android Desktop system-image catalog](https://dl.google.com/android/repository/sys-img/android-desktop/sys-img2-3.xml): lists the API 37.1 arm64 image.
- [gbOS86 / gbos-x86](https://github.com/linuxkid473/gbos-x86) ([site](https://gbos86.com/)): Googlebook OS on Intel laptops. Its boot-time hardware detection (`usb/hwdetect.sh`: modalias coldplug, per-boot `hwdetect.txt`), its `gbos.cfg` boot options on the stick's FAT volume, and its stick deploy tool are the models for `hwcheck`, `gbos.cfg` and the loop proposals above. A local reference copy goes in `src/gbos-x86` (gitignored).
- [AOSP test keys](https://android.googlesource.com/platform/build/+/refs/heads/main/target/product/security/): platform, testkey, shared, media, networkstack.
- [alpha-liu-01/android_device_google_kukui](https://github.com/alpha-liu-01/android_device_google_kukui): LineageOS 23.2 for kukui (Krane tested). Source of patches 0002/0003, the touch IDC, keyboard and Bluetooth findings; see `notes/FINDINGS.md`, "Other Duet projects".
- [postmarketOS: google-krane](https://wiki.postmarketos.org/wiki/Lenovo_IdeaPad_Duet_Chromebook_(google-krane)) and [pmaports MR 6358](https://gitlab.postmarketos.org/postmarketOS/pmaports/-/merge_requests/6358): mainline status on krane; patch 0001 (external display).
