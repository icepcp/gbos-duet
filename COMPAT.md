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
| 4 | Dec 6 ~05:18 | Dec 5 17:51 | **Setup wizard, usable.** Display, touch, Wi-Fi, volume and power keys work | Photo of the screen only |
| 5 | planned | see "Next boot" | | `GBOS-LOGS` |

## Features, ranked

| # | Feature | Status | Evidence | Next step |
| --- | --- | --- | --- | --- |
| 1 | **adb security** | **Broken** | `ro.adb.secure=0`, no keys: anyone on the same network gets a root shell over :5555 (checked in QEMU, Dec 6) | Require keys; the user's key goes on the stick's FAT partition |
| 2 | **Graphics speed** (GPU) | **Missing** | Everything renders on the CPU (SwiftShader under ANGLE). Panfrost is in the kernel, there's no Mesa for Android | Graft the kukui port's Mesa 25.3 Panfrost build, then drm\_hwcomposer's `generic` backend (needs the min-fb-size patch) |
| 3 | **Speaker and microphone** | **Untested**, almost certainly not working | The audio HAL is the emulator's (ranchu), and nothing sets the MT8183 mixer routes | Test the hardware path directly (routes + tone), then point a HAL at the card |
| 4 | **Battery level and charging** | **Untested** | Kernel `sbs-battery` + patch 0003; the HAL reads `/sys/class/power_supply` | Check the status bar while plugging and unplugging the charger |
| 5 | **Bluetooth** | **Broken** | Kernel modules not loaded (no `AF_BLUETOOTH`). The HAL aborts (`FD_SET: file descriptor -1`) every time Bluetooth is switched on (QEMU, Dec 6). `/dev/rfkill` denied | Load `hci_uart`/`btqca` (via ueventd modalias), fix `/dev/rfkill` permissions, check that the HAL takes `hci0` |
| 6 | **Google sign-in, Play Store** | **Untested** | Setup reached on the Duet; not taken past it yet | Go through setup on the Duet |
| 7 | **Sleep (suspend)** | **Missing** on purpose | Off on the live USB: deep suspend cuts the stick's power (kukui port) | Needs the eMMC install (#9) |
| 8 | **Auto-rotate, ambient light** | **Missing** | The kernel has the cros-ec IIO sensors; Android has no sensors HAL (the emulator's was removed) | The kukui port's IIO sensors sub-HAL |
| 9 | **Install to the eMMC** (replace ChromeOS) | **Missing** | Live USB only | After 1–8; installer plus the same partition layout on `mmcblk0` |
| 10 | **Brightness** | **Untested** | PWM backlight built in; drm\_hwcomposer drives it | Brightness slider |
| 11 | **Power button: sleep screen, power menu** | Keys **Work** (boot 4); actions **Untested** | | Short press and long press |
| 12 | **SELinux** | **Broken** (permissive) | Permissive; our services run as `su`; QEMU shows `unlabeled` on parts of `/system` | Real policy for our services, then relabel, then enforcing |
| 13 | **CPU power and heat** | **Missing** in part | cpufreq and thermal built in; no SVS, no power or thermal HAL | SVS patches (kukui), Cuttlefish/AOSP thermal and power HALs |
| 14 | **Wi-Fi** | **Works** (boot 4) | Connected in setup on a first boot | Watch for the first-boot SDIO timeout the kukui port saw |
| 15 | **Touchscreen** | **Works** (boot 4) | Correct orientation (IDC files) | – |
| 16 | **Display** | **Works** (boot 4) | Setup wizard on the panel | Check whether patch 0002 (DRM master takeover) was used: dmesg "takes DRM master over"; drop it if it never is |
| 17 | **USB-C devices** (hub, Ethernet, storage) | The stick **Works**; the rest **Untested** | | Boot 5, through the user's hub (PD, HDMI, USB): the USB keyboard in Android, charging through the hub |
| 18 | **External display over USB-C** | **Untested** | IT6505 bridge in the kernel (patch 0001); 1080p30/720p60 at most | Boot 5: a monitor on the hub's HDMI port |
| 19 | **Hardware video decode** | **Missing** | Needs SCP firmware, MTK vcodec drivers and a Codec2 HAL | After GPU |
| 20 | **Cameras** | **Missing** | No upstream driver in 6.12; the kukui port has them working on 6.18 with a backport | Late |
| 21 | **Crash recovery (Rescue Party)** | Off on purpose | `persist.sys.disable_rescue=true` during bring-up | Turn back on before daily use |
| 22 | **System updates** (A/B, OTA) | **Missing** | "Error getting bootctrl v1.0 module": no boot-control HAL | After the eMMC install |
| 23 | **The Duet's boot time** | **Low priority** (user, Dec 6) | The user is fine with it. The first boot compiles the boot image and apps, because mica's precompiled code targets the A55 and is dropped; a real Googlebook ships it precompiled | `boot_progress` from `GBOS-LOGS` records it anyway; precompiling for ARMv8.0 is shelved unless QEMU warm boots fall short |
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

## Next boot (5): proposed Dec 6, not built yet

**Primary goal: an instrumented baseline.** Confirm that the logs reach the stick on real hardware, and take a full
hardware and software survey of the Duet in one boot, so this file rests on Duet facts instead of QEMU guesses.
This boot also gives the baseline boot time.
- **Success:** `GBOS-LOGS/boot-00001_*` has `kernel.txt`, `logcat.txt`, `hwcheck.txt` and
  `props-boot-completed.txt`, and Googlebook reaches the setup wizard as on boot 4.
- **Failure:** no boot folder (the log saver didn't run, or the boot died before Android), or a regression from
  boot 4.

**What the image adds** (QEMU-tested before it ships):
1. **`hwcheck.txt`**, gbOS86's per-boot hardware report adapted to an ARM device-tree machine. It replaces their
   PCI/DMI checks with:
   - DT devices that have no driver, and deferred probes (`devices_deferred`), plus probe failures and missing
     firmware from dmesg;
   - ALSA cards, PCMs and mixer controls; input devices; IIO sensors with a few readings; power supplies;
     backlight; DRM connectors and modes; Wi-Fi, Bluetooth and rfkill; thermal zones; cpufreq; USB devices; lsmod;
   - the Android side: HALs (`lshal`), services that are not running or keep restarting, battery and display
     state, boot timing (`boot_progress` events);
   - whether patch 0002's DRM master takeover happened.
2. **Self-tests after boot completes:** a 3-second tone through the speaker, with the MT8183 routes set, and a
   5-second microphone recording saved as `mic.wav`. They run once per boot and can be turned off in `gbos.cfg`.
   They test the hardware path, not yet Android's audio.
3. **Bluetooth:** the kernel modules load and `/dev/rfkill` is opened to the Bluetooth stack.
4. **adb needs a key:** the build host's key, plus any key placed in `GBOS-LOGS/adb_keys`.
5. **`gbos.cfg` on `GBOS-LOGS`:** boot options (self-tests, module options, extra properties) that can be
   changed from ChromeOS's Files app without rewriting the stick.
6. **Unchanged on purpose:** nothing that changes boot speed, so the timing is a clean baseline.

**Secondary tests (all by touch):**
1. **Speaker:** a tone after boot. Heard or not? Later, play `mic.wav` in ChromeOS: does it have your voice?
   (Talk during the first minute after the setup screen appears.)
2. **Bluetooth:** in setup or Settings, switch Bluetooth on. Does it list nearby devices?
3. **Battery:** does the status bar show a level? Does it change to charging when you plug in, and back when you
   unplug?
4. **Brightness:** does the slider in quick settings dim the screen?
5. **Power button:** a short press turns the screen off and on; a long press opens the power menu.
6. **Setup:** how far does it get (Wi-Fi, Google sign-in, Play)? Where does it stop?
7. **Timing:** the time from choosing the USB boot to the setup screen (the logs have the rest).
8. **Your USB-C hub** (PD, HDMI, USB), once the setup screen is up:
   - **USB keyboard** on the hub: does typing work in Android, e.g. in the Wi-Fi password field?
   - **Charger** on the hub's PD port: does the battery icon switch to charging?
   - **Monitor** on the hub's HDMI port: does anything appear on it (a mirror or a second screen)? Unplug it
     again before the other tests if the Duet's own screen misbehaves.
9. **A Bluetooth device:** if Bluetooth turns on and lists devices, pair a mouse, keyboard or headphones.
   Headphones also test Android's audio path.

**Checklist:**
1. On the Duet, in ChromeOS's console (VT2, logged in as `chronos`), with the stick and the USB keyboard on the
   hub:
   ```
   cd ~/Downloads
   scp <you>@<build-host>:gbos-duet/build/out/gbos-duet-usb.img.zst .
   sha256sum gbos-duet-usb.img.zst          # must match the sha256 given with the build
   lsblk -d -o NAME,SIZE,TRAN,MODEL         # the stick is the "usb" one, e.g. sda. Never mmcblk0: that's ChromeOS
   sudo umount /dev/sda?* 2>/dev/null       # ChromeOS mounts GBOS-LOGS on its own
   zstd -dc gbos-duet-usb.img.zst | sudo dd of=/dev/sda bs=4M conv=fsync status=progress
   lsblk /dev/sda                           # six partitions, sda1 to sda6
   ```
   Use whichever decompress step worked for you last time if `zstd` isn't there. The image is new from the
   partition table up (super grew to 7 GiB), so it's a full write this once.
2. On the Duet: power on and choose **Boot from external disk** in the developer screen's menu (volume keys
   move, power selects).
3. Do the secondary tests.
4. **Shut down from the power menu**, not by holding the power button. That also tests the clean shutdown of the
   log partition.
5. Power on, let ChromeOS start (internal disk), sign in, open **Files › GBOS-LOGS**. Zip the `boot-*` folder
   (right-click › Zip selection) and send the zip here with your answers to the tests.

**Recovery:**
- **Nothing on screen, a hang, or a reboot loop:** hold power for 10 s, power on, and let ChromeOS start (it's
  never touched).
- **Then look in Files › GBOS-LOGS.**
  - If a `boot-*` folder exists, Android started: send it.
  - If there's none, the kernel died before Android. The kernel's own record survives a warm reboot in pstore:
    run `duet-logs.sh` in VT2 with the USB keyboard (`docs/duet-usb.md`, "If it doesn't come up") and send
    its `summary.txt`. A photo of the screen also helps.
- **Going back to the boot 4 image:** the Dec 5 17:51 image wasn't kept. From now on every image is archived on
  the build host.
