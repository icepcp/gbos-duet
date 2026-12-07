# Googlebook OS on the Lenovo Chromebook Duet

Research and build scripts for running Google's Googlebook OS (Android 17 desktop) on the
Lenovo Chromebook Duet (`krane`, MediaTek MT8183, Cortex-A73/A53, 4 GB).

**Status: the live-USB image boots to Googlebook's setup wizard on a real Duet (Dec 6): display, touchscreen,
Wi-Fi and the hardware keys work. Under QEMU on an ARMv8.0 CPU it reaches the Googlebook desktop.**
The real Googlebook framework, SystemUITitan and NexusLauncher run on `-cpu cortex-a72` (the Duet's ISA level)
with zero illegal instructions and reach `sys.boot_completed`, also in a 4 GB guest like the Duet's: about 1.3 GB
used at the desktop, with no memory pressure.
To try it on a Duet, see [`docs/duet-usb.md`](docs/duet-usb.md).
See [`notes/FINDINGS.md`](notes/FINDINGS.md) for the full log and [`handoff.md`](handoff.md) for where to pick up.

## The problem and the trick

- The ARM Googlebook images (Dell `mica`, HP `quartz`) are compiled for **Cortex-A55 / ARMv8.2**.
  LSE atomics and `ldapr` are inlined everywhere, including `linker64`, libc, libutils and libbinder.
  The Duet's cores are **ARMv8.0**, so every process would SIGILL.
- Google's Android Studio **"Google APIs Desktop" arm64 image (API 37.1)** is the same Android release,
  built for generic ARMv8.0.
- The JNI boundary matches: all 5,195 native methods the emulator's libraries register exist, with
  identical signatures, in mica's Java framework (`notes/jni/`).
- So the build is a **hybrid**:
  - **Native layer:** the emulator's (ARMv8.0).
  - **Java layer:** Googlebook's (`services.jar`, `desktop-services.jar`, framework-res, apps,
    overlays). Java runs on any CPU.

## Pipeline

Run on an ARM64 Linux box (developed on Ubuntu 22.04, Neoverse-N1, no KVM). The project is
expected at `~/gbos-duet`. `scripts/sources.sh` does steps 1 and 2 (packages, downloads with checksum checks,
unpacking, read-only mounts). It's idempotent, so run `scripts/sources.sh mount` again after a host reboot.

1. **Download** (about 20 GB) into `dl/`:
   - [Dell mica recovery 16471258](https://dl.google.com/device/recovery/mica-user/16471258/recovery.zip)
     (sha256 `cb68dd6d…a645d7`)
   - [Emulator Desktop API 37.1 arm64](https://dl.google.com/android/repository/sys-img/android-desktop/arm64-v8a-37.1_r01.zip)
   - [Cuttlefish arm64 16373615](https://ci.android.com/builds/submitted/16373615/aosp_cf_arm64_only_phone-userdebug/latest/aosp_cf_arm64_only_phone-img-16373615.zip)
     (sha256 `051caf80…c85c18`; the page embeds a short-lived signed link, which `sources.sh` scrapes)
2. **Extract and mount read-only:**
   - Unpack the zips. Unsparse Cuttlefish `super.img` with `simg2img`.
   - Split each super partition with `scripts/lpunpack.py <disk> <super byte offset> <outdir>`.
     The emulator's vendor is a separate GPT image (`vendor.img`), not part of its super.
   - Loop-mount read-only at these paths (mica and Cuttlefish are EROFS; the emulator's are ext4, mount with `noload`):

   | Mount | Contents |
   | --- | --- |
   | `/mnt/gb/{system_a,system_ext_a,product_a,vendor_a}` | mica partitions |
   | `/mnt/emu/{system,system_ext,product,vendor}` | emulator partitions |
   | `/mnt/emu/rt` | emulator `com.android.runtime` APEX payload |
   | `/mnt/cf/vendor` | Cuttlefish vendor (source of the drm\_hwcomposer APEX) |
   | `/mnt/cf/vk` | payload of Cuttlefish vendor `com.google.cf.vulkan.apex` |

3. **Build** with the scripts in `scripts/`:

   | Step | Script | What it does |
   | --- | --- | --- |
   | 1 | `vendor.sh` | Emulator vendor + SwiftShader, drm\_hwcomposer (generic KMS), fstab by-name, sensors (multihal + the kukui port's IIO sub-HAL), no fingerprint HAL, adb on QEMU only (off on the Duet), speaker/mic routes, Googlebook VPD HAL, Duet Wi-Fi modules/firmware |
   | 2 | `graft.sh` | Emulator system/system_ext + mica product + Googlebook shell apps + super-partition-utils HAL; re-sign with AOSP test keys |
   | 3 | `hybrid.sh` | Mica Java framework and classpaths onto the emulator native layer; drop ARMv8.2 preopt |
   | 4 | `rebuild.sh` | Pack ext4 partitions (only those whose staged tree changed); `lpmake.py` builds super; `build_qemu_disk.sh` builds one GPT disk + initrd; tags the vendor fingerprint with a hash of system, system\_ext and product so a data-keeping update looks like one to Android |
   | 5 | `run_qemu.sh` | QEMU `virt`, `-cpu cortex-a72` (ARMv8.0, Duet-equivalent ISA); `MEM=4096` like the Duet, `SMP` defaults to host cores |

   For the Duet:

   | Step | Script | What it does |
   | --- | --- | --- |
   | 6 | `kernel.sh` | ACK android16-6.12 + `gki_defconfig` + `kernel/duet.config` + `kernel/patches`: MT8183/krane drivers built in, plus virtio for QEMU. Installs the Rust toolchain ACK needs (ashmem is a Rust driver) |
   | 7 | `build_usb.sh` | 14 GiB live-USB image: vboot-signed FIT kpart (lz4 kernel, krane DTBs, ramdisk) + super, metadata, userdata, and an ext4 log partition. Fixed layout and reproducible filesystems. Stops first if `dtcheck.py` finds a krane device with no driver in the kernel |
   | 8 | `run_qemu.sh` with `GUEST=usb` | Boots that image file under QEMU the way the Duet would (Duet command line, disk on SCSI, found by partition UUID). `WARM=1` starts from a saved first boot (`qemu_warm_save.sh`) and skips about 18 minutes of first-boot compilation |
   | 9 | `duet-update.sh` | Updates a stick in place from ChromeOS VT2 and keeps Googlebook's data: writes only KERN-A, vbmeta and super from the same `.img.zst`, after checking the partition tables match, and reads them back (`docs/duet-usb.md`) |

4. **Inspect** the running guest:
   - `python3 scripts/gsh.py '<cmd>' 200` runs a root shell over the serial console.
   - `adb connect 127.0.0.1:5555` works once networking is up.
   - `scripts/poll_boot.sh` waits for SystemUI, `boot_completed` or a fatal error, and shows the two Googlebook lazy HALs.
   - `scripts/qemu_wait.sh '<condition>'` waits for any guest shell condition; `scripts/qemu_stop.sh` shuts the guest
     down cleanly; `scripts/qemu_warm_save.sh` then keeps a completed first boot for `WARM=1`.
   - Screenshots come from the QEMU monitor (`build/out/mon.sock`, `screendump`).

**Analysis tools:**

- `isa_scan.sh`, `unguarded.sh`, `isa_funcs.sh`: find ARMv8.1+ instructions not behind an outline-atomics guard.
- `symcheck.py <elf> <libdir>...`: static check that a binary's libraries and symbols all resolve, before a boot cycle.
- `notes/jni/dexnatives.py`: list native methods from modern dex files (Ubuntu's `dexdump` can't parse them).
- `cpio_list.py`: unpack concatenated ramdisk cpio archives.
- `duet-logs.sh` runs **on the Duet**, in ChromeOS, after a failed USB boot. It collects pstore, crash reports,
  the firmware event log and the stick's own logs into Downloads, with a `summary.txt` to paste. See
  `docs/duet-usb.md`.
- `notify.py` posts a message to the user's Discord (webhook URL kept outside the repo). See handoff.md, "Working
  with the user".
- On the Duet, the image itself keeps each boot's kernel log and logcat on the stick's `GBOS-LOGS` partition
  (ext4, readable from ChromeOS's Files app).

## Where it is now

Under QEMU the hybrid boots to the Googlebook setup wizard, and with setup skipped, to the desktop: SystemUITitan
plus NexusLauncher's taskbar. Two Googlebook lazy HALs had to be grafted in, because `DesktopRepairModeService`
blocks boot phase 520 on them: mica's VPD executor (vendor) and `super-partition-utils` (system_ext). SELinux is
still permissive, and the grafted HALs run as `su`.

For the Duet there is now a live-USB image. ChromeOS stays on the eMMC.
- **Kernel:** our own (ACK 6.12 with mainline MT8183 support).
- **Composer:** drm\_hwcomposer instead of the virtio-only ranchu one.
- **Rendering:** the Mali GPU through Mesa Panfrost (GLES 3.1) on the Duet; ANGLE on SwiftShader under QEMU.
- **External display:** the USB-C DisplayPort bridge is described in the kernel (from ChromeOS, via
  postmarketOS). Up to 1080p30.
- **Learned from the kukui LineageOS port**, which runs on the same tablet: the display handover between
  minigbm and drm\_hwcomposer (kernel patch), touch rotation, the keyboard cover's top row, the Bluetooth
  firmware name, and battery events. Their findings on audio, sensors, GPU, video and cameras feed the plan
  in `notes/HARDWARE.md`.

On Dec 6 the image booted on the user's Duet (krane sku176) to a usable setup wizard: display, touchscreen,
Wi-Fi, volume and power keys work. Under QEMU it boots exactly as the Duet loads it, through to the same
wizard. See [`handoff.md`](handoff.md),
and [`notes/HARDWARE.md`](notes/HARDWARE.md) for the plan for each piece of Duet hardware.

## References

- [skylartaylor/gbos-vm](https://github.com/skylartaylor/gbos-vm): Googlebook in QEMU on Apple Silicon
- [bangprovn/googlebookos-tb710fu](https://github.com/bangprovn/googlebookos-tb710fu): ARM tablet port
- [danbyumagic/gbrunch](https://github.com/danbyumagic/gbrunch): x86 port and recovery-catalog notes
- [alpha-liu-01/android_device_google_kukui](https://github.com/alpha-liu-01/android_device_google_kukui): LineageOS 23.2 on the Duet and other kukui tablets
- [postmarketOS on the Duet](https://wiki.postmarketos.org/wiki/Lenovo_IdeaPad_Duet_Chromebook_(google-krane)): mainline Linux status

No Google, Dell or HP binaries are included. Everything is downloaded from Google's own servers at build time.
