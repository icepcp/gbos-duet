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
| 6 | Dec 6 10:47 | Dec 6 10:20 ("boot6b"; a 10:01 build without the WPA3 settings was announced, then replaced before use): logs that survive + GPU only + WPA3 settings + Wi-Fi diagnosis: `.img` sha256 `a2b61b1b…c6712e33`, `.zst` `2d5f2325…cdf6d817` (archived as `build/out/archive/gbos-duet-usb-20261206-boot6b.img`) | **Wi-Fi connects** (the home network, WPA3). Setup asks to update; "check for updates" says up to date. Opening Privacy policy or Terms in setup makes the screen flicker (black ~1 s, picture ~3 s, repeating). **No logs again**: the logger made its folder (pstore console) but ChromeOS found `GBOS-LOGS` empty (#24). Restart at 486 s | `build/duet-logs/boot6-crashlog` (`duet-logs.sh`: the whole session's console from pstore) |

## Features, ranked

| # | Feature | Status | Evidence | Next step |
| --- | --- | --- | --- | --- |
| 1 | **adb security** | **Closed on the Duet** (boot 6 image) | Was: `ro.adb.secure=0`, no keys, adbd on :5555, so anyone on the same network got a root shell (checked in QEMU, Dec 6). Now adbd listens on TCP only with `androidboot.gbos.adbtcp=1`, which only `run_qemu.sh` passes. The build host can't reach the Duet anyway | If adb on the Duet is ever needed: keys, the user's key on the stick's FAT partition |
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
| 14 | **Wi-Fi** | **Works** (boot 6) | Connects to the user's WPA3 (SAE) network, 2.4 + 5 GHz under one name, since boot 6 added `sae_pwe=2` and `pmf=1` to the emulator's three-line supplicant config. Before that it had never connected (boot 5: "Saved"; boot 4 only listed networks) | Hotspot and WPA2 not tried; drop the verbose Wi-Fi logging and `net.txt` once logs work again and Wi-Fi stays fine |
| 15 | **Touchscreen** | **Works** (boot 4) | Correct orientation (IDC files) | – |
| 16 | **Display** | **Works** (boot 4) | Setup wizard on the panel | Check whether patch 0002 (DRM master takeover) was used: dmesg "takes DRM master over"; drop it if it never is |
| 17 | **USB-C devices** (hub, Ethernet, storage) | The stick and the hub's PD charging **Work** (boot 5); the rest **Untested** | | The USB keyboard in Android |
| 18 | **External display over USB-C** | **Untested** | IT6505 bridge in the kernel (patch 0001); 1080p30/720p60 at most | A monitor on the hub's HDMI port |
| 19 | **Hardware video decode** | **Missing** | Needs SCP firmware, MTK vcodec drivers and a Codec2 HAL | After GPU |
| 20 | **Cameras** | **Missing** | No upstream driver in 6.12; the kukui port has them working on 6.18 with a backport | Late |
| 21 | **Crash recovery (Rescue Party)** | Off on purpose | `persist.sys.disable_rescue=true` during bring-up | Turn back on before daily use |
| 22 | **System updates** (A/B, OTA) | **Missing** | "Error getting bootctrl v1.0 module": no boot-control HAL. New versions come as new images. Setup's update check loops (#26) | After the eMMC install |
| 23 | **The Duet's boot time** | **Low priority** (user, Dec 6) | About 3 min from the USB boot to setup on boot 5's first boot. The user is fine with it. The first boot compiles the boot image and apps, because mica's precompiled code targets the A55 and is dropped; a real Googlebook ships it precompiled | `boot_progress` from `GBOS-LOGS` records it anyway; precompiling for ARMv8.0 is shelved unless QEMU warm boots fall short |
| 24 | **Logs on the stick** (`GBOS-LOGS`) | **Broken** on the Duet (boots 5, 6); works in QEMU | Boot 6: the console (pstore) shows the logger mounting `sda6` and logging all session, with no I/O, FAT or USB errors and a clean Restart, yet the raw copy of `sda6` is the image byte for byte apart from `fsck_msdos`'s own write. Android's ext4 `/metadata` on the same stick kept its writes, up to 6 s before the reboot. QEMU's disk is virtio-scsi, not usb-storage, so it couldn't catch this (notes/FINDINGS.md) | Boot 7: `GBOS-LOGS` is ext4, a small copy of each boot goes to `/metadata`, and the logger checks that the stick returns what it wrote (`probes.txt`) |
| 25 | **Web pages in setup** (Privacy policy, Terms) | **Broken** (boot 6) | The screen flickers: black ~1 s, picture ~3 s, repeating. No kernel error (GPU, display) on the console. Likely WebView's GPU path on Mesa, or SurfaceFlinger restarting | Needs the logs (#24) |
| 26 | **Finishing setup** | **Blocker** (boot 6) | Once online, setup says an update is available; "Get updates" opens the updater, which says the system is up to date; back in setup, the same screen, with no way past. `ro.setupwizard.require_network=any` rules out setting up offline. The product partition is a Dell `mica` release build (`CL3B.260622.273.R1`, user/release-keys) and the system a generic desktop build (`CLE3.260929.004`, userdebug): so Google's checkin sees a real Googlebook on its factory build and requires an update that nothing here can (or should) install (notes/FINDINGS.md) | Boot 7: mica's `ro.setupwizard.require_network=any` removed, so setup can skip the network step, and with it the checkin and the update check; Wi-Fi and the Google account after setup |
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
| `init: Unable to set property 'ro.hardware.egl'/'vulkan'/'gralloc' ... already set` (boot 5 photo, QEMU too) | **Expected** | `vendor/build.prop` (vendor.sh step 1) sets them before any `.rc` runs; `init.ranchu.rc` then tries again from the command line. That's how `ro.hardware.egl=angle` beat the command line until boot 6, which drops it from `build.prop`: boot 6's `kernel.txt` should still have the `vulkan` and `gralloc` lines but not the `egl` one |
| `init.ranchu.rc` `setprop ... doesn't exist while expanding '${ro.boot.qemu.*}'`, `low_ram`, `checkjni`, `angle_feature_overrides` | **Expected** | Emulator-only command-line properties the Duet doesn't pass |
| A ~100 s pause in the console after `keystore2 ... -67` on a first boot (boot 5 photo: 22 s → 120 s) | **Expected**, first boot only | The console shows only warnings by then; the time goes to compiling the boot image and apps (odrefresh, dexopt; ~18 min under QEMU) |
| `BpfLoader-rs: Error when loading .../timeInState.bpf` and `.../dmabufIter.bpf: No such process` (boot 5, QEMU too) | Open (low) | Two optional BPF programs: per-app CPU time (battery stats) and dma-buf accounting. The kernel lacks what they attach to; check which config they need |
| `init: cannot setexeccon('u:r:vendor_sys_qti_display:s0')` (boot 5, QEMU too) | Open (low) | A Qualcomm display helper from mica's partitions; no such domain in our policy, and no Qualcomm display. Remove it in `graft.sh` |
| `healthd: Failed to lookup glob /sys/devices/platform/*gcdd/system_dev_stat: -3` (boot 5, QEMU too) | **Expected** | Googlebook's health HAL looks for a sysfs path on its own hardware |
| `logd: FrameworkListener: read() failed (Connection reset by peer)` (boot 5, QEMU too) | **Expected** | A log client hung up; harmless |

## Next boot (6): logs that survive, GPU only, Wi-Fi diagnosis, Dec 6

**Primary goal: the logs reach the stick.** Boot 5 proved the GPU but saved no logs, so its Wi-Fi failure can't be
read. This image's logger reports each step on the screen and restarts itself if it dies.
- **Success:** `GBOS-LOGS` has a `boot-00001_*` folder with `kernel.txt`, `logcat.txt`, `net.txt`, and an
  `info.txt` whose last lines name the Mali (`GLES: ... Mali-G72 ... Panfrost ...`). The UI is as smooth as boot 5.
- **Useful partial result:** a folder from a restarted logger (its `info.txt` says "logger start 2"): its
  `kernel.txt` then says how the first one died.
- **Failure:** no folder again. Then the console lines starting with `gbos-logsave:` (a photo) and the Duet's
  crash memory (`duet-logs.sh` after a Restart) say where it stopped.

**What the image changes from boot 5's** (Dec 6 08:33):
1. **GPU only:** Mesa is the Duet's renderer, chosen by the kernel command line. The CPU fallback, its watchdog,
   `gbos.cfg`, `gpu-failed` and `gpu.txt` are gone (the user: once the new feature works, remove the old one).
2. **The logger:** each step goes to the kernel log at a level the screen shows, so expect three lines around
   6–10 s: `gbos-logsave: mounted ...`, `boot 1 ...`, `logging to ...`. It retries making the folder, and init
   starts it again later in the boot if it died.
3. **Wi-Fi, WPA3:** the supplicant now allows WPA3's newer password method (`sae_pwe=2`, hash-to-element as well
   as hunting-and-pecking) and management frame protection (`pmf=1`), as ChromeOS, AOSP's reference configs and
   the kukui port do. The user's network is WPA3 on both bands.
4. **Wi-Fi diagnosis:** verbose Wi-Fi logging (framework and supplicant, into logcat), `net.txt` (Wi-Fi state and
   addresses) and `wifi-dumpsys.txt` (Android's whole Wi-Fi state), both rewritten every minute.
5. **No adb over the network** on the Duet (it was an open root shell to anyone on the same Wi-Fi).

Unchanged: the kernel (its command line now says `hardwareegl=mesa`), Wi-Fi drivers, touch and the rest.

**Tests (by touch, once the setup screen is up):**
1. **Smoothness:** as smooth as boot 5?
2. **Wi-Fi, home network** (WPA3, both bands): try to connect and note the exact message. If it doesn't
   connect, open the network's settings › Privacy › **Use device MAC**, and try again.
3. **Wi-Fi, phone hotspot** (WPA2, 2.4 GHz if the phone offers it): does it connect?
4. **Brightness:** does the quick-settings slider dim the screen?
5. **The hub:** does the USB keyboard type (e.g. the Wi-Fi password)? Does a monitor on its HDMI port show
   anything?
6. **Bluetooth:** switch it on (a crash is expected; it gets logged).
7. **Optional:** a photo of the console if `gbos-logsave:` lines show up.

**Checklist:**
1. On the Duet, in ChromeOS's console (VT2, as `chronos`), stick and USB keyboard on the hub:
   ```
   cd ~/Downloads
   scp <you>@<build-host>:gbos-duet/build/out/archive/gbos-duet-usb-20261206-boot6b.img.zst gbos-duet-usb.img.zst
   sha256sum gbos-duet-usb.img.zst          # must be 2d5f23254d75790fe0f127c5470ae1fecf252df1705ddb9639ed3388cdf6d817
   lsblk -d -o NAME,SIZE,TRAN,MODEL         # the stick is the "usb" one, e.g. sda. Never mmcblk0: that's ChromeOS
   sudo umount /dev/sda?* 2>/dev/null       # ChromeOS mounts GBOS-LOGS on its own
   zstd -dc gbos-duet-usb.img.zst | sudo dd of=/dev/sda bs=4M conv=fsync status=progress
   lsblk /dev/sda                           # six partitions, sda1 to sda6
   ```
   A full write again: it gives a fresh data partition, so nothing from boot 5 (its GPU setting) carries over.
2. Reboot, developer screen › **Boot from external disk**.
3. Do the tests.
4. Power menu › **Restart** (the restart keeps the kernel log in the Duet's memory), then Ctrl+D into ChromeOS and
   sign in (the log script saves into Downloads).
5. In VT2:
   ```
   curl -fsSL https://raw.githubusercontent.com/icepcp/gbos-duet/master/scripts/duet-logs.sh | sudo bash
   scp -r /media/removable/GBOS-LOGS/boot-* ~/Downloads/gbos-logs-*.tar.gz <you>@<build-host>:gbos-duet/build/duet-logs/
   ```
   If the script says it saved somewhere other than `~/Downloads`, use that path for the `.tar.gz`. Then tell me in
   the session, with your answers to the tests.

**Recovery:**
- **The console stays up, or the screen black, for more than about 10 minutes:** hold power for 10 s, start
  ChromeOS, do step 5 anyway (the crash memory is the evidence). To get a working system back, write boot 5's image
  again: `build/out/archive/gbos-duet-usb-20261206-boot5.img.zst`, sha256 `d460ef36…f675b92f`.
- ChromeOS on the eMMC is never touched.

**After this (boot 7):** Wi-Fi from these logs; then the hardware report, speaker and microphone, the Bluetooth
modules and `/dev/rfkill`, and small block updates instead of full writes.
