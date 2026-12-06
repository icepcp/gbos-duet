# COMPAT.md: Googlebook OS on the Lenovo Duet (krane): what works, what doesn't

**The goal:** Googlebook OS as a full ChromeOS replacement on the Duet. The bar is a real Googlebook, where
Bluetooth, audio and the rest just work. **Fixed means the feature works**; hiding an error doesn't count.

**How this file works:**
- **Updated after every hardware boot**, from the boot's logs (the stick's `GBOS-LOGS` partition) and the
  user's report.
- **Ranking:** by how much the item stands between the Duet and daily use as a ChromeOS replacement. Safety comes
  first, then whatever you'd hit in the first minutes of use.
- **Hardware details:** per-component plan and sources in `notes/HARDWARE.md`; investigation history in
  `notes/FINDINGS.md`.

Status words:

| Status | Meaning |
| --- | --- |
| **Works** | Confirmed on the Duet |
| **Works (QEMU)** | Confirmed under QEMU only |
| **Untested** | Built in, never checked on the Duet |
| **Broken** | Tried, doesn't work |
| **Missing** | Not built yet |
| **Expected** | A logged error or warning that is correct behaviour; the reason is given |
| **Fixed** | Was broken, works now (with the image that fixed it) |
| **Out of scope** | No hardware to use it with |

## Hardware boots

| # | Date (UTC) | Image | Result | Logs |
| --- | --- | --- | --- | --- |
| 1 | Dec 5 | Dec 5 first build | "No bootable system": the `.zst` was written without decompressing | none |
| 2 | Dec 5 | same, written correctly | Kernel loaded, black screen, rebooted | none |
| 3 | Dec 6 00:56 | Dec 5 (MTK\_IRQ off) | Kernel without interrupts; the stick never appeared; panic | `build/duet-logs/20261206-010955` (pstore) |
| 4 | Dec 6 ~05:18 | Dec 5 17:51 | **Setup wizard, usable.** Display, touch, volume and power keys work; Wi-Fi lists networks (it never connected: #14) | Photo of the screen only |
| 5 | Dec 6 09:13 | Dec 6 08:33, logs + GPU: `.img` sha256 `df328615…cda6338`, `.zst` `d460ef36…f675b92f` (archived as `build/out/archive/gbos-duet-usb-20261206-boot5.img`) | **GPU works: "much smoother"** (user). Console, a short black screen, then setup in about 3 min. Battery shown and charging through the hub's PD port; power button short and long press work. Wi-Fi: password entered, stays "Saved". **No logs saved**: the logger stopped right after writing `next-boot.txt` (#24). Not tested: brightness, USB keyboard, HDMI, Bluetooth | Console photos; the log partition (`build/duet-logs/boot5-stick`, `gbos-logs-part.img.zst`): three files, no boot folder |

## Features, ranked

| # | Feature | Status | Evidence | Next step |
| --- | --- | --- | --- | --- |
| 1 | **adb security** | **Broken** | `ro.adb.secure=0`, no keys: anyone on the same network gets a root shell over :5555 (checked in QEMU, Dec 6) | Require keys; the user's key goes on the stick's FAT partition |
| 2 | **Graphics speed** (GPU) | **Works** (boot 5: "much smoother", the user; the logs that would name the renderer were lost) | Mesa 25.3 Panfrost GLES from the kukui port. Boot 5 picked it per boot with a CPU fallback; the GPU worked, so boot 6 drops the fallback (the user: once the new feature works, remove the old one): the Duet always uses Mesa, QEMU keeps ANGLE | Boot 6: the renderer line in `info.txt`. Later: overlay planes (drm\_hwcomposer `generic` backend, min-fb-size patch), PanVK |
| 3 | **Speaker and microphone** | **Untested**, almost certainly not working | The audio HAL is the emulator's (ranchu), and nothing sets the MT8183 mixer routes | Test the hardware path directly (routes + tone), then point a HAL at the card |
| 4 | **Battery level and charging** | **Works** (boot 5) | Kernel `sbs-battery` + patch 0003; the HAL reads `/sys/class/power_supply`. Level shown; charges through the hub's PD port | Charging with the Duet's own charger directly; time-to-full and health later |
| 5 | **Bluetooth** | **Broken** | Kernel modules not loaded (no `AF_BLUETOOTH`). The HAL aborts (`FD_SET: file descriptor -1`) every time Bluetooth is switched on (QEMU, Dec 6). `/dev/rfkill` denied | Load `hci_uart`/`btqca` (via ueventd modalias), fix `/dev/rfkill` permissions, check that the HAL takes `hci0` |
| 6 | **Google sign-in, Play Store** | **Untested** | Setup reached on the Duet; not taken past it yet | Go through setup on the Duet |
| 7 | **Sleep (suspend)** | **Missing** on purpose | Off on the live USB: deep suspend cuts the stick's power (kukui port) | Needs the eMMC install (#9) |
| 8 | **Auto-rotate, ambient light** | **Missing** | The kernel has the cros-ec IIO sensors; Android has no sensors HAL (the emulator's was removed) | The kukui port's IIO sensors sub-HAL |
| 9 | **Install to the eMMC** (replace ChromeOS) | **Missing** | Live USB only | After 1–8; installer plus the same partition layout on `mmcblk0` |
| 10 | **Brightness** | **Untested** | PWM backlight built in; drm\_hwcomposer drives it | Brightness slider |
| 11 | **Power button: sleep screen, power menu** | **Works** (boot 5) | Short press turns the screen off and on; long press opens the power menu; Restart from it works | – |
| 12 | **SELinux** | **Broken** (permissive) | Permissive; our services run as `su`; QEMU shows `unlabeled` on parts of `/system` | Real policy for our services, then relabel, then enforcing |
| 13 | **CPU power and heat** | **Missing** in part | cpufreq and thermal built in; no SVS, no power or thermal HAL | SVS patches (kukui), Cuttlefish/AOSP thermal and power HALs |
| 14 | **Wi-Fi** | **Broken**: lists networks, never connects | The user (Dec 6): no boot has connected to a network; boot 4's "Wi-Fi works" was the network list. Boot 5: password entered, the network stays "Saved". Scanning works, so `ath10k_sdio`, `wlan0` and `wpa_supplicant` are up | Boot 6's logs (`wpa_supplicant`, `WifiService`, `ath10k` in kernel.txt) |
| 15 | **Touchscreen** | **Works** (boot 4) | Correct orientation (IDC files) | – |
| 16 | **Display** | **Works** (boot 4) | Setup wizard on the panel | Check whether patch 0002 (DRM master takeover) was used: dmesg "takes DRM master over"; drop it if it never is |
| 17 | **USB-C devices** (hub, Ethernet, storage) | The stick and the hub's PD charging **Work** (boot 5); the rest **Untested** | | The USB keyboard in Android |
| 18 | **External display over USB-C** | **Untested** | IT6505 bridge in the kernel (patch 0001); 1080p30/720p60 at most | A monitor on the hub's HDMI port |
| 19 | **Hardware video decode** | **Missing** | Needs SCP firmware, MTK vcodec drivers and a Codec2 HAL | After GPU |
| 20 | **Cameras** | **Missing** | No upstream driver in 6.12; the kukui port has them working on 6.18 with a backport | Late |
| 21 | **Crash recovery (Rescue Party)** | Off on purpose | `persist.sys.disable_rescue=true` during bring-up | Turn back on before daily use |
| 22 | **System updates** (A/B, OTA) | **Missing** | "Error getting bootctrl v1.0 module": no boot-control HAL | After the eMMC install |
| 23 | **The Duet's boot time** | **Low priority** (user, Dec 6) | About 3 min from the USB boot to setup on boot 5's first boot. The user is fine with it. The first boot compiles the boot image and apps, because mica's precompiled code targets the A55 and is dropped; a real Googlebook ships it precompiled | `boot_progress` from `GBOS-LOGS` records it anyway; precompiling for ARMv8.0 is shelved unless QEMU warm boots fall short |
| 24 | **Logs on the stick** (`GBOS-LOGS`) | **Broken** on the Duet (boot 5); works in QEMU | Boot 5's logger wrote `README.txt`, `gbos.cfg` and `next-boot.txt` (`2`) at 09:13:08 UTC, then made no boot folder: no directory entry (not even a deleted one) and no log text anywhere on the partition. So it died or stopped right there; the console shows no disk or FAT errors at that time. Cause unknown | Boot 6: the logger reports each step to the kernel log (errors on the console), retries `mkdir`, and init starts it again at post-fs-data and boot completed if it died |
| – | Keyboard cover, touchpad | **Out of scope** | The user has no keyboard cover (keylayout stays in, it costs nothing) | – |
| – | Headphone jack | **Out of scope** | Krane has none | – |
| – | USI pen | **Out of scope** | The user has no pen to test with (Dec 6). The kernel side is the same Goodix device as touch | – |

## Errors and warnings in the logs

Sources: boot 4's screen photo (kernel console, about 5–26 s in) and the QEMU logs of the same image. The full
list comes from boot 5's logs.

| Message | Status | Why |
| --- | --- | --- |
| `dlkm_loader: Failed to insmod ...` + abort and backtrace | **Fixed** (Dec 6 06:48 image; confirm on boot 5) | The emulator kernel's modules can't load into ours. Now only runs on the default QEMU guest |
| `goldfish-logcat` restarting every 5 s | **Fixed** (17:51 image) | Emulator-only service, disabled |
| Bluetooth HAL tombstones (`FORTIFY: FD_SET: file descriptor -1`) | **Broken** | Feature #5 |
| `ueventd: Failed to symlink /dev/block/mmcblk0p10 ... by-name/reserved` | **Expected** | ChromeOS's eMMC has two partitions named `reserved`. Only the per-device link collides; Android never uses the eMMC |
| `Checkpoint: No magic`, `vdc ... restoreCheckpoint ... No magic`, `vdc call failed with error code: 25` | **Expected** | userdata has `checkpoint=block`; no update is pending, so there's nothing to roll back |
| `keystore2 generateKey returned service specific error: -67` | **Expected** | KeyMint `ROLLBACK_RESISTANCE_UNAVAILABLE`: vold asks for rollback resistance first, then retries without. Software KeyMint, as on any device without a secure element (the Duet's cr50 runs ChromeOS-only firmware) |
| `vold: Error getting bootctrl v1.0 module` | Open: feature #22 | No boot-control HAL |
| `Unable to set property 'ro.boottime.init.fsck.data'`, `Could not load single persistent property file`, `logd: Cannot read /data/misc/logd/event-log-tags` | **Expected**, first boot only | userdata freshly formatted. Check they're gone on a second boot |
| `selinux: setxattr failed: /cache: Read-only file system` | Open (low): feature #12 | `restorecon` on a read-only root directory |
| `cutils-trace: Error opening trace file: Permission denied` | Open (low) | A process tries to trace before init opens tracefs to it; who it is isn't known yet |
| `FAT-fs (sda6): Volume was not properly unmounted` | **Expected** after a power-off | The kernel's own dirty flag; `fsck_msdos -p -f` repairs the volume before it's mounted. Shouldn't appear after a shutdown from the power menu: check on boot 5 |
| `avc: denied ... tcontext=u:object_r:unlabeled:s0` (QEMU) | Open: feature #12 | Files on our rebuilt partitions without SELinux labels |
| `prng_seeder: HWRNG not available within timeout, parking thread` (boot 5 photo) | Open (low) | The Duet has no `/dev/hwrng`: the krane DT has no RNG node, the firmware apparently doesn't offer SMCCC TRNG (to confirm in the logs), and the cr50 TPM (SPI, `google,cr50`) has no driver (`TCG_TPM` off). Processes still get entropy from the kernel (`getrandom`). Fix: `TCG_TIS_SPI_CR50` + `HW_RANDOM_TPM` (GetRandom only; ChromeOS's TPM data untouched) |
| `init: Unable to set property 'ro.hardware.egl'/'vulkan'/'gralloc' ... already set` (boot 5 photo, QEMU too) | **Expected** | init already set them from the `androidboot.*` command line; `init.ranchu.rc` tries again with the same values |
| `init.ranchu.rc` `setprop ... doesn't exist while expanding '${ro.boot.qemu.*}'`, `low_ram`, `checkjni`, `angle_feature_overrides` | **Expected** | Emulator-only command-line properties the Duet doesn't pass |
| A ~100 s pause in the console after `keystore2 ... -67` on a first boot (boot 5 photo: 22 s → 120 s) | **Expected**, first boot only | The console shows only warnings by then; the time goes to compiling the boot image and apps (odrefresh, dexopt; ~18 min under QEMU) |
| `BpfLoader-rs: Error when loading .../timeInState.bpf` and `.../dmabufIter.bpf: No such process` (boot 5, QEMU too) | Open (low) | Two optional BPF programs: per-app CPU time (battery stats) and dma-buf accounting. The kernel lacks what they attach to; check which config they need |
| `init: cannot setexeccon('u:r:vendor_sys_qti_display:s0')` (boot 5, QEMU too) | Open (low) | A Qualcomm display helper from mica's partitions; no such domain in our policy, and no Qualcomm display. Remove it in `graft.sh` |
| `healthd: Failed to lookup glob /sys/devices/platform/*gcdd/system_dev_stat: -3` (boot 5, QEMU too) | **Expected** | Googlebook's health HAL looks for a sysfs path on its own hardware |
| `logd: FrameworkListener: read() failed (Connection reset by peer)` (boot 5, QEMU too) | **Expected** | A log client hung up; harmless |

## Next boot (5): GPU and logs, Dec 6

**Primary goal: the GPU.** Googlebook draws with the Duet's Mali-G72 (Mesa Panfrost) instead of the CPU, and every
boot leaves its logs on the stick. QEMU has no Mali, so this boot is the GPU's first real test.
- **Success:** the UI is clearly smoother than on boot 4, and `GBOS-LOGS/boot-00001_*/gpu.txt` says
  `GPU works: Mali-G72 (Panfrost)` (or similar). `kernel.txt`, `logcat.txt` and `props-boot-completed.txt` are there.
- **Useful partial result:** the boot falls back to the CPU by itself. The screen goes black for up to about a
  minute while the framework restarts, then the UI looks like boot 4. `gpu.txt` then says `FALLBACK` and why, with the
  kernel's GPU lines and SurfaceFlinger's log: that's what the next fix works from.
- **Failure:** a black or frozen screen that doesn't recover within about 3 minutes (see Recovery), no boot folder,
  or something that worked on boot 4 stops working.

**What the image changes from boot 4's** (Dec 5 17:51):
1. **GPU:** Mesa 25.3 Panfrost (GLES 3.1), the GLES driver from the kukui LineageOS port, chosen at every boot by
   `gbos-gpu`. If the driver doesn't load, SurfaceFlinger keeps crashing, its renderer isn't the Mali, it never
   reports a renderer within 120 s, or the kernel logs GPU faults, it switches to the CPU, restarts the framework
   (no reboot) and writes `gpu-failed`, so later boots of the same image stay on the CPU. With the GPU, desktop
   window shadows are off (as in the kukui port: on the G72 that pass halves the frame rate).
2. **Logs on the stick** (`GBOS-LOGS`, partition 6), with `gpu.txt` per boot.
3. **`gbos.cfg`** on `GBOS-LOGS`: `gpu=off` turns the GPU off from ChromeOS's Files app, no reflash.
4. **GLES version** advertised as 3.1 (was 3.2, more than either renderer has).
5. The emulator's module loader no longer runs, so boot 4's "Failed to insmod" lines and backtrace should be gone.
6. A fixed, reproducible disk layout (super is 7 GiB), so later images can come as small updates.

Unchanged: the kernel (only its command line's GLES version), Wi-Fi, touch and the rest. **adb is still open as
root to anyone on the same Wi-Fi**, as on boot 4; keys come with boot 6.

**Secondary tests (by touch, once the setup screen is up):**
1. **Smoothness:** swipe between setup screens, pull down quick settings, scroll a list. Smoother than boot 4?
2. **A restart during boot:** did the screen go black for a few seconds and come back (a GPU fallback looks like
   that)?
3. **Battery:** does the status bar show a level, and does it switch to charging with the charger on the hub's
   PD port?
4. **Brightness:** does the quick-settings slider dim the screen?
5. **Power button:** a short press turns the screen off and on; a long press opens the power menu.
6. **The hub:** does the USB keyboard type in Android (e.g. the Wi-Fi password field)? Does a monitor on the
   hub's HDMI port show anything? (Unplug it again if the Duet's own screen misbehaves.)
7. **Bluetooth:** switch it on. A crash is expected (the kernel modules aren't loaded yet); it gets logged.
8. **Setup:** how far does it get (Wi-Fi, Google sign-in, Play)?
9. **Timing:** roughly how long from choosing the USB boot to the setup screen?

**Checklist:**
1. On the Duet, in ChromeOS's console (VT2, logged in as `chronos`), with the stick and the USB keyboard on the
   hub:
   ```
   cd ~/Downloads
   scp <you>@<build-host>:gbos-duet/build/out/archive/gbos-duet-usb-20261206-boot5.img.zst gbos-duet-usb.img.zst
   sha256sum gbos-duet-usb.img.zst          # must be d460ef36e2147b2dbb85b78c8b5083ef2112bc385d0f8f9b5256e97bf675b92f
   lsblk -d -o NAME,SIZE,TRAN,MODEL         # the stick is the "usb" one, e.g. sda. Never mmcblk0: that's ChromeOS
   sudo umount /dev/sda?* 2>/dev/null       # ChromeOS mounts GBOS-LOGS on its own
   zstd -dc gbos-duet-usb.img.zst | sudo dd of=/dev/sda bs=4M conv=fsync status=progress
   lsblk /dev/sda                           # six partitions, sda1 to sda6
   ```
   That's the same `zstd -dc ... | dd` that worked for boot 4. The image is new from the partition table up, so
   it's a full write this once.
2. Reboot, and in the developer screen's menu choose **Boot from external disk** (volume keys move, power
   selects).
3. Do the tests.
4. **Shut down from the power menu**, not by holding the power button.
5. Start ChromeOS, sign in, open **Files › GBOS-LOGS**. Zip the `boot-*` folder (right-click › Zip selection)
   and send it here with your answers.

**Recovery:**
- **Black or frozen screen for more than about 3 minutes** (the GPU "works" but draws nothing, a case the
  fallback can't see): hold power for 10 s, start ChromeOS, open **Files › GBOS-LOGS › gbos.cfg**, delete the `#`
  in front of `gpu=off`, save, and boot the stick again: it draws with the CPU, as on boot 4. Send the first boot's
  folder too. From the console instead (VT2, stick in): `sudo sed -i 's/^#gpu=off/gpu=off/'
  /media/removable/GBOS-LOGS/gbos.cfg`.
- **Hang or reboot loop with no `boot-*` folder:** the kernel died before Android. Run `duet-logs.sh` in VT2
  (`docs/duet-usb.md`, "If it doesn't come up") and send its `summary.txt`.
- ChromeOS on the eMMC is never touched. The Dec 6 06:48 image (logs, no GPU) is archived on the build host.

**After this (boot 6):** the hardware report (`hwcheck.txt`), speaker and microphone self-tests, the Bluetooth
modules and `/dev/rfkill`, adb with keys, ideally as the first small block update. GPU follow-ups:
- the watchdog reads SurfaceFlinger's renderer line from a `logcat` stream into tmpfs (or `dumpsys SurfaceFlinger`)
  instead of `logcat -d` every 2 s, which can miss a line once the ring buffer rotates;
- `gpu.txt` gets a `dumpsys gpu` / `dumpsys SurfaceFlinger` snapshot a minute after boot completes. The success
  check only covers SurfaceFlinger: whether apps load Mesa too (with `ro.hardware.egl=angle` still set) is
  what that snapshot shows.
