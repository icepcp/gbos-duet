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
| 7 | Dec 6 14:26 | Dec 6 12:42 ("boot7"): setup without a network, `GBOS-LOGS` on ext4 + `/metadata` copy + probes: `.img` sha256 `c56b0075…160c3e40`, `.zst` `a03fad1a…77765553` (archived as `build/out/archive/gbos-duet-usb-20261206-boot7.img.zst`) | **Setup finished** (Wi-Fi skipped). The logs survived (ext4; every probe "ok"). Wi-Fi connected after setup; HDMI works. ~3 min after going online, SystemUI crash-looped (SIGILL in its TFLite library, #25) until the screen stayed black; Restart from the power menu | `build/duet-logs/boot7` |
| 8 | Dec 6 16:12 | Dec 6 15:27 ("boot8"; the 16:31 "boot8b", which adds the hardware list, was announced but not used): TensorFlow Lite for ARMv8.0 in SystemUI, no MultiDisplayProvider, no log backup: `.img` sha256 `467cb892…ea88f61d`, `.zst` `c1712311…2bd852a1` (archived as `build/out/archive/gbos-duet-usb-20261206-boot8.img.zst`) | **Stable online, ~8 h** ("relatively stable now and no issues", the user): SystemUI loaded the ARMv8.0 model library and kept running. Back swipe works; Google sign-in and the Play Store work. Chrome: pages and the tab strip flicker and never show (#28). Brightness slider: a black flash, no change (#10). Bluetooth: crashes when switched on (#5); the user's Bluetooth keyboard works in ChromeOS only | `build/duet-logs/boot8/gbos-logs-20261207-004710` (whole session) |
| 9 | Dec 7 04:30 | Dec 6 18:00 ("boot9"): no Vulkan on the Duet (Chrome on the Mali), backlight writable, Bluetooth driver (UART, modules, rfkill), the hardware list (8b), no `bt_vhci_forwarder`: `.img` sha256 `4a0ca56e…5ec69ab3`, `.zst` `932af28b…83195e6e` (archived as `build/out/archive/gbos-duet-usb-20261206-boot9.img.zst`) | **Chrome pages show; brightness works** (the user). Bluetooth still off, no sound and no recording (the user). The kernel log (pstore) says why: the Bluetooth chip came up on its UART but its NVM file wasn't found under the name the DTS asks for; playback had no route to the speaker ("no backend DAIs enabled for Playback\_1"). **This boot's own logs were lost:** vold's start-up sweep of `/mnt/` unmounted the log partition right after the logger mounted it, so the logs went to RAM (#24) | `build/duet-logs/boot9-20261207` (pstore only; the stick's partition was empty) |
| 10 | Dec 7 08:39 | Dec 7 07:49 ("boot10"; written over boot 9's stick with `duet-update.sh`, the first update that keeps data): `.zst` `2e7d0e78…cb335039` (archived as `build/out/archive/gbos-duet-usb-20261207-boot10.img.zst`) | **Setup, account and Wi-Fi kept through the update** ("works amazingly", the user). **Speaker works; auto-rotate works; adaptive brightness works.** The microphone records too softly, and an "external microphone" is offered that doesn't exist (loud noise). Bluetooth still won't turn on: the chip's setup now completes, then it stops answering (#5). The logs survived on the stick (#24) | `build/duet-logs/boot10-20261207` (stick logs, logcat, pstore) |
| 11 | Dec 7 16:19 | Dec 7 ("boot11", written over boot 10's stick with `duet-update.sh`, data kept): `.zst` `ed3d10f6…accf57d7` (archived as `build/out/archive/gbos-duet-usb-20261207-boot11.img.zst`) | **Mic louder ("much better"), no phantom mic, speaker works** (user). Google Recorder still records silence: it records mono, which the mic's device won't open. Chrome works. Bluetooth: try 1 failed (UART overrun), the re-probe at 3 Mbaud worked, and the UART then carried everything. But the Bluetooth stack crashed 8 times, 7 on the chip's malformed reply to the APCF vendor command, so Android gave up. The old switch for that is gone from this stack. The "Bluetooth ready" notification was posted for user 0, not the desktop's user 10, so the user never saw it | `build/duet-logs/boot11-20261208` |
| 12 | Dec 7 17:55 | Dec 7 ("boot12", written over boot 11's stick with `duet-update.sh`, data kept): `.zst` `b21a9bef…05e44f99` (archived as `build/out/archive/gbos-duet-usb-20261207-boot12.img.zst`) | **Google Recorder records** (user: "recorder app works now"). **Bluetooth still doesn't work** (user). The logs: try 1 failed (frame errors, `oe:608`), the re-probe at 3 Mbaud worked (as hci1, which the HAL takes), the HAL started then and the stack picked it up; the notification was posted for the desktop's user. The stack then set the chip up 22 times and aborted each time: 15 on the Microsoft HCI extension (opcode 0xfc1e, from mica's Bluetooth settings), which this chip doesn't have, and 7 on a reply that lost bytes (each with a frame error 0.12 s after setup). Heat: cpu-thermal 40–63 °C over 6 min, no throttling. Repair mode crashed twice. SELinux: 1385 denial lines (permissive) | `build/duet-logs/boot12-20261208` |
| 12 (again) | Dec 7 18:39 | boot 12's image, its second session (17 min) | **The crashes the user reported (Dec 8) are from this session:** the battery page 3 times (Android's USB service never starts on the Duet: #29), Tips and Task Manager once each (mica's serviceability service missing: fixed in 13b), repair mode 3 times (removed in 13). Bluetooth: tries 1 and 2 lost bytes; try 3, with every core's deep idle states off, worked, and the stack then set the chip up 75 more times (still aborting on the Microsoft extension) with **no lost bytes in any of them** | `build/duet-logs/boot13-20261208` (stick boot 4) |
| 13 | Dec 8 01:58 | Dec 7 ("boot13", written over boot 12's stick with `duet-update.sh`, data kept): `.zst` `c7f36913…63e2a526` (archived as `build/out/archive/gbos-duet-usb-20261207-boot13.img.zst`) | **Bluetooth works** (the user: "Bluetooth worked"): the chip came up on the boot's first try, with CPU 0 kept out of idle states slower than 100 µs; the stack set it up 3 times, no lost bytes, no aborts (the Microsoft extension off); the user's Bluetooth keyboard connected. One UART overrun later, with the keyboard connected (one garbled event, which the stack ignored). **Printing works** (the user): Chrome → Android's built-in print service, a network printer found by mDNS, the job completed. 9 minutes: 0 app crashes, 0 ANRs. Heat: cpu-thermal 42–60 °C, both clusters up to 1989 MHz, no throttling. SELinux (permissive): about 50 kinds of denial, down from boot 12's 1385 lines | `build/duet-logs/boot13-20261208` (stick boot 5) |
| 13b | Dec 9 08:33 | Dec 8 ("boot13b", a fresh write: the stick's log partition starts again at boot 1, setup again): `.zst` `8d521aab…20cd8eb7` (archived as `build/out/archive/gbos-duet-usb-20261208-boot13b.img.zst`) | **Tips and Task Manager work** (the user: "both apps working"): both opened, 0 crashes, the serviceability service bound. Task Manager also waited 164 times, about a second each, for `IProcfsReader`, mica's procfs reader, which we don't ship (#29). **Bluetooth's first try worked again** (2 of 2 boots with CPU 0's limit), 2 setups, no lost bytes, no UART overruns. 9 minutes, so the app compilation (20 minutes after boot) never ran (#34). Heat: a first boot's work took cpu-thermal to 80 °C at 3 min and both CPU clusters throttled one step for that minute: the first throttling seen; 48–65 °C after 5 min. SELinux: the same kinds as 13, plus Task Manager reading `/proc/stat` and first-boot `/data` writes | `build/duet-logs/boot13b-20261209` (stick boot 1) |

## Features, ranked

| # | Feature | Status | Evidence | Next step |
| --- | --- | --- | --- | --- |
| 1 | **adb security** | **Fixed** (boot 10 on the Duet: adbd stopped, USB config `none`, listening on vsock only) | `ro.adb.secure=0`, no keys, so a connection gets a root shell. COMPAT said "closed since boot 6", but boot 8's logs show adbd listening on tcp:5555 over Wi-Fi and advertising itself by mDNS: with no USB gadget, adbd falls back to the network port by itself, whatever our `adbtcp` gate says (FINDINGS, "Boot 8"). Boots 6–9 all have it: use Googlebook on your home network only. Boot 10, without `androidboot.gbos.adbtcp=1` (QEMU `ADBTCP=0`, as on the Duet): adbd stopped, USB config "none", `adb_enabled` 0, listen address vsock only, no TCP listening socket in the guest, and the host's `adb connect` fails. With `adbtcp=1` QEMU's adb works as before | Later, if adb on the Duet is wanted: `ro.adb.secure=1` and the user's key |
| 2 | **Graphics speed** (GPU) | **Works** (boot 5: "much smoother", the user; boot 8's logs: SurfaceFlinger draws with "Mesa, Mali-G72 (Panfrost), OpenGL ES 3.1 Mesa 25.3.3") | Mesa 25.3 Panfrost GLES from the kukui port. Boot 5 picked it per boot with a CPU fallback; the GPU worked, so boot 6 drops the fallback (the user: once the new feature works, remove the old one): the Duet always uses Mesa, QEMU keeps ANGLE | Boot 6: the renderer line in `info.txt`. Later: overlay planes (drm\_hwcomposer `generic` backend, min-fb-size patch), PanVK |
| 3 | **Speaker and microphone** | **Speaker works** (boots 10–12, the user); **microphone works in Chrome** (boot 11) **and Google Recorder** (boot 12, the user: "recorder app works now") | The audio HAL is the emulator's (ranchu): it opens card 0, device 0 for both directions, nothing configurable. Boot 8's logs: the kernel registered the card (`mt8183_mt6358_ts3a227_max98357`, card 0); playback opened device 0 (DL1) with no error, but the switches from DL1 to the speaker amp start off; a recording failed, "cannot open device (0) for card (0)" (no capture device 0). Boot 10: `gbos-audio.sh` sets the speaker route (`I2S3_CH1/2 DL1_CH1/2`) and the DMIC route (`MTKAIF_DMIC` On, `Mic Type Mux` DMIC, `UL3_CH1/2 ADDA_UL_CH1/2`), and links the HAL's recording device 0 to the mic's device 5 (UL3, mono-capable). QEMU has no sound card: only checked that it runs and reports Boot 9's kernel log confirms the speaker side: the user's playback at 886 s got "ASoC: no backend DAIs enabled for Playback\_1, possibly missing ALSA mixer-based routing", i.e. DL1 connected to nothing, which is what the boot 10 routes connect Boot 10 (Duet): `gbos-audio` found the card and set 6 of 6 routes, recording device 0 linked to device 5. The level: the DMIC path has no codec gain (only the analog mics have a PGA), and the kukui LineageOS port multiplies every captured sample by 16 in its HAL for that reason ("The built-in DMIC has no codec gain. Speech peaks far below full scale"); ChromeOS's sound server applies a capture gain too. The emulator HAL we use has no input gain  Boot 11 (Duet): the ×16 capture gain works. Both Recorder recordings failed at "pcm_open failed for nChannels=1 sampleRateHz=48000 ... cannot set hw params: Invalid argument", as did boot 10's two. The mic's PCM (device 5, UL3) opens in stereo only, and the emulator's HAL opens it with the app's own channel count, without conversion, so a mono stream got no device and recorded silence. Chrome records in stereo  Boot 12 (Duet): with the input declared stereo-only, Recorder records (the user) | Done for now; a quality check (levels, the headset jack) later |
| 4 | **Battery level and charging** | **Works** (boot 5) | Kernel `sbs-battery` + patch 0003; the HAL reads `/sys/class/power_supply`. Level shown; charges through the hub's PD port | Charging with the Duet's own charger directly; time-to-full and health later |
| 5 | **Bluetooth** | **Works** (boot 13, the user: "Bluetooth worked"; the keyboard connected) | Boot 8: the user toggled it; the HAL aborted each time (`FD_SET: file descriptor -1`, 10 times) and the stack with it. No controller ever existed: the Bluetooth chip's UART failed to probe (`mt6577-uart 11003000.serial ... error -22`), because GKI's 8250 core has no ports (`SERIAL_8250_RUNTIME_UARTS=0`): it never registers, and every port gets -EINVAL. The modules weren't loaded either. Boot 9: `8250.nr_uarts=4`, `hci_uart` at early-boot, `/dev/rfkill` for the `bluetooth` user, `bluetooth.le.disable_apcf_extended_features=1` (the QCA6174A's vendor-command quirk; kukui port), `bt_vhci_forwarder` removed. QEMU: 4 ports, the modules load, the HAL opens rfkill and waits for `hci0` instead of aborting Boot 9 (pstore): the UART works now and `hci0` registered; btqca loaded the rampatch, then "QCA Failed to request file: qca/nvm\_00440302\_i2s\_eu.bin (-2)", "Failed to download NVM", "Opcode 0x0c14 failed: -110": setup failed. `mt8183-kukui-krane.dtsi` overrides the base name; we had installed the file renamed to the base `nvm_00440302_i2s.bin` (read from the wrong DTS file; the compiled DTB says `_eu`). Boot 10 installs it under its own name Boot 10 (Duet): the NVM loaded under its right name and "QCA setup on UART is completed" (17.99 s); 60 ms later "Frame reassembly failed (-84)" and "Received unexpected HCI Event 0x00", then "command 0x1002 tx timeout" (Read Local Supported Commands, the first command with a long reply, ~71 bytes; the short ones before it went through), a controller dump and a hardware-error reset that never recovered. So `hci0` never finished its first power-on and never appeared to Android; the HAL waited at ~98% of a core (a busy loop) for as long as Bluetooth was on. Compared with the kukui port's working 6.18 kernel: the device-tree node, firmware files, `hci_qca`/`btqca`/`8250_mtk`/serdev code paths and CPU idle states are the same; the 8250 core differs a lot between 6.12 and 6.18. 3 Mbaud is within 0.4% here (2.9885 M: the fractional divider) and RTS/CTS flow control is on, so neither explains it by itself  Boot 11 (Duet): try 1, the boot's own power-on at 3 Mbaud, failed the same way, now with the UART's overrun counter at 1 (`oe:1`): bytes lost at the receiving end, the CPU not emptying the FIFO in time early in boot. Try 2, a re-probe at the same 3 Mbaud, worked, and from then on the link carried everything, long replies included: the stack set the chip up 8 more times, each time complete. The stack itself crashed 8 times: once during try 1, and 7 times on "Waiting for LE_ADV_FILTER(0xfd57), got Unknown OpCode(0x0157)", the chip answering the APCF vendor command with a truncated opcode. Then BluetoothManagerService stopped retrying. The stack had started on its own (BLE for Nearby) with Bluetooth off. `bluetooth.le.disable_apcf_extended_features=1` was set but did nothing: this stack no longer has that switch (it's not in its `libbluetooth_jni.so`). gbos-bt's "ready" notification went to user 0, not the desktop's user 10  Boot 12 (Duet): try 1 failed again; the re-probe worked (registered as `hci1`, which the HAL takes when there's no hci0); the HAL started then and the stack picked it up 0.4 s later. The stack set the chip up 22 times and aborted every time: 15 times on "HCI timeout (MSFT_OPCODE_INTEL)", 0xfc1e, the Microsoft HCI extension, which mica's product build.prop turns on for Google's desktop controllers (`bluetooth.hci.msft_vendor_opcode=64542`); 7 times on Read Local Supported Commands, whose 71-byte reply lost bytes: each of those 7 setups has a frame error 0.12 s after "setup completed", the 15 others none. ChromeOS drives this UART the same way (no DMA; the same device-tree node). Details and the test's reading rule: FINDINGS, "Boot 12 on the Duet" Boot 13 (Duet): with CPU 0 (which takes the UART's interrupt) kept out of idle states slower than 100 µs (`pm_qos_resume_latency_us`), the boot's own power-on worked at once, and the stack's 3 setups lost nothing; with the Microsoft extension off, no aborts; the user's keyboard connected. Before the limit, 0 of 4 first tries had worked (boots 10, 11, 12 and boot 12's second session). That session is the control: tries 1 and 2 lost bytes; try 3, with every core's deep idle states off, worked, and 75 later setups lost nothing. So the lost bytes were the UART's CPU waking too slowly from deep idle. Left: one overrun in boot 13's 5 minutes with the keyboard (a garbled event, ignored)  Boot 13b (Duet): the first try worked again (2 of 2 boots with the limit); 2 setups, no lost bytes, no UART overruns in 9 minutes | Remove gbos-bt's retries at lower speeds and with every core's deep idle off (they never helped; the CPU-0 limit is the fix) in the next image built. If a key ever repeats by itself, that's a lost key-release from an overrun: then move the UART's interrupt off CPU 0, which takes every device interrupt, or lower the UART's receive trigger level |
| 6 | **Google sign-in, Play Store** | **Works** (boot 8) | The user added their Google account and the Play Store opened, online for hours | – |
| 7 | **Sleep (suspend)** | **Missing** on purpose | Off on the live USB: deep suspend cuts the stick's power (kukui port) | Needs the eMMC install (#9) |
| 8 | **Auto-rotate, ambient light** | **Works** (boot 10, the user: auto-rotate turns the right way; adaptive brightness dims) | The kernel has the cros-ec IIO sensors (accelerometer, gyroscope, light). Boot 10: the emulator's AIDL multihal with the kukui LineageOS port's IIO sub-HAL in place of ranchu's (taken from their vendor image at build time; ISA-clean, every symbol resolves), our own axis config (identity: the same 270-degree display frame as theirs), ueventd rules for the IIO nodes. QEMU has no EC: checked only that the service runs without restarts or tombstones and reports no sensors Boot 10 (Duet): IIO devices `cros-ec-accel`, `cros-ec-gyro`, `cros-ec-light` found; the identity axis map is right | – |
| 9 | **Install to the eMMC** (replace ChromeOS) | **Missing** on the Duet; the installer **works under QEMU** (Dec 8); approved by the user (Dec 7) | Live USB only. The eMMC is 116 GiB (`mmcblk0`). The user writes sticks from Windows once ChromeOS is gone  Dec 8, QEMU (32 GiB SD card as the eMMC): Install, booting the result to the desktop (17 GiB /data, formatted on first boot), Copy logs, Update (data kept), Permissive all work. Fixed on the way: /data came out 8 MiB (now formattable, zeroed userdata) | Build the installer stick from the live image the user has validated (14 or later), then the user's install. Untestable in QEMU: depthcharge booting the installer and the Duet's keys (all its drivers are built in) |
| 10 | **Brightness** | **Works** (boot 9, the user) | The slider flashed black at each step and the brightness never changed (the user). drm\_hwcomposer runs as `system:graphics` and the backlight files are root's: 127 writes failed with EACCES (`Failed to set brightness ... (13)`), and each failed command failed its frame (79 `presentOrValidate ... BAD_PARAMETER` during the sweep). Boot 9: `gbos.rc` gives `brightness` and `bl_power` to `system:graphics`, mode 0664, at early-boot (the kukui port does the same) | Duet: no "Failed to set brightness" while sliding; the logger notes the files' owner |
| 11 | **Power button: sleep screen, power menu** | **Works** (boot 5) | Short press turns the screen off and on; long press opens the power menu; Restart from it works | – |
| 12 | **SELinux** | **Works (QEMU)** enforcing; Duet still permissive | Our policy is compiled at build time (`sepolicy/`, `sepolicy.sh`); every staged file's label is checked. QEMU boots fully enforcing (Dec 7): no crashes, adb and all our settings apply. Our scripts and the two mica HALs still run as `su`  Boot 12 (Duet): 1385 denial lines (each kind logged once). Labels fixed for boot 13: the DRM device by prefix (its number changes from boot to boot: `.8.auto`, then `.10.auto`), the device-bound wakeup sources, the EC's extcon, the pen battery, the ADC. Open: mica's snapshot-collector properties (its system_ext policy, which we don't ship), wpa_supplicant running as root, a few lookups of Googlebook-only services  Boot 13 (Duet, permissive): about 50 kinds, none from Bluetooth (the HAL, pairing and the keyboard ran without one), so Bluetooth no longer holds up enforcing. Left: system_server reading the pen's battery `status` (labelled `sysfs_batteryinfo` since boot 13) and the touchscreen's HID `country`; wpa_supplicant's setuid and setgid (it runs as root); mica's snapshot-collector setting `vendor.desktop.snapshot_collector.*`; apps opening the `vendor_default_prop` area (which property isn't logged: enforcing QEMU's `Access denied finding property` lines will name it); lookups of three Google services we don't have (`IDesktopPowerChargeControl`, `IWirelessCharger`, `IGoogleBattery`); init on the stick's `discard_max_bytes` and two debugfs files; traced on `atoms.bin`. Two power-supply `status` files are still plain `sysfs` (the EC's charger, the battery): nothing was denied reading them in permissive, but check them under enforcing | Boot 13 stays permissive: Bluetooth's full path (HAL, pairing, keyboard input) hasn't run yet, and its denials are needed first. Boot 14: enforcing, as a full write, from boots 12 and 13's denials |
| 13 | **CPU power and heat** | **Missing** in part | The kernel side runs: cpufreq (schedutil), the thermal zones and CPU cooling are built in. Android's side is the emulator's: AOSP's example thermal and power HALs (vendor APEXes; boot 11's kernel log shows `vendor.thermal-example`). So Android's thermal status comes from made-up numbers, and its power hints (app launch, touch) do nothing. SVS (voltage scaling): ACK 6.12 has the driver and the MT8183 node, off in our config; the kukui port says it needs two patches first (CCI devfreq, Panfrost OPP notifier)  Boot 12 (Duet): four zones (cpu-thermal, tboard1, tboard2, the battery). Over the first 6 minutes cpu-thermal read 40–63 °C (passive trip 68 °C), both clusters reached 1989 MHz, and every cooling device stayed at 0: no throttling so far  Boot 14's image (Dec 8): the kukui port's libperfmgr power HAL replaces the example one (vendor.sh step 9b): touch raises the floors (little 1716, big 1989 MHz, GPU 800 MHz), an app launch runs everything at full speed for up to 5 s, Battery Saver caps the big cores at 1508 MHz and the GPU at 500 MHz, idle floors unchanged. QEMU (stand-in files for the sysfs nodes): starts, registers IPower v6, gets the hints, writes the limits, no restarts, no crashes. Stress-tested (Dec 8): a failing write loop doesn't hang the system but floods the logs; the Duet's boot 12 logs show all five nodes exist  Boot 13 (Duet, 9 min): cpu-thermal 42–60 °C, both clusters up to 1989 MHz, every cooling device at 0  Boot 13b (a first boot): cpu-thermal 80 °C at 3 minutes and both clusters' cooling devices at 1 for that minute, the first throttling seen; 65 °C and below after 5 minutes | Boot 14 on the Duet: info.txt's power HAL blocks (5 minutes after boot: running, failed writes, each node's value or MISSING; later: the hint counts) and how it feels next to 13b. Then boot 15 (built, QEMU-checked Dec 8; both rebuilt Dec 9 with USB host, #29): overlay planes (drm_hwcomposer's generic backend + the kukui min-fb-size kernel patch); its info.txt compositor lines show the GPU's share of the pixel work. A real thermal HAL and SVS later (heat, not speed) |
| 14 | **Wi-Fi** | **Works** (boot 6) | Connects to the user's WPA3 (SAE) network, 2.4 + 5 GHz under one name, since boot 6 added `sae_pwe=2` and `pmf=1` to the emulator's three-line supplicant config. Before that it had never connected (boot 5: "Saved"; boot 4 only listed networks) | Hotspot and WPA2 not tried; drop the verbose Wi-Fi logging and `net.txt` once logs work again and Wi-Fi stays fine |
| 15 | **Touchscreen** | **Works** (boot 4) | Correct orientation (IDC files) | – |
| 16 | **Display** | **Works** (boot 4) | Setup wizard on the panel | Check whether patch 0002 (DRM master takeover) was used: dmesg "takes DRM master over"; drop it if it never is |
| 17 | **USB-C devices** (hub, Ethernet, storage) | The stick and the hub's PD charging **Work** (boot 5); the rest **Untested** | | The USB keyboard in Android |
| 18 | **External display over USB-C** | **Works** (boot 7: "hdmi works", the user) | IT6505 bridge in the kernel (patch 0001); 1080p30/720p60 at most. Seen on the hub's HDMI port | Resolution and audio over HDMI later |
| 19 | **Hardware video decode** | **Missing** | Needs SCP firmware, MTK vcodec drivers and a Codec2 HAL | After GPU |
| 20 | **Cameras** | **Missing** | No upstream driver in 6.12; the kukui port has them working on 6.18 with a backport | Late. Until then no camera is declared (#27): the emulator's virtual cameras are gone |
| 21 | **Crash recovery (Rescue Party)** | Off on purpose | `persist.sys.disable_rescue=true` during bring-up | Turn back on before daily use |
| 22 | **System updates** (A/B, OTA) | **Missing** (A/B, OTA); **stick updates that keep the data work** (boot 10, the user) | "Error getting bootctrl v1.0 module": no boot-control HAL. New versions come as new images. Setup's update check loops (#26). From boot 10, `scripts/duet-update.sh` (ChromeOS VT2) writes only KERN-A, vbmeta and super and keeps setup, accounts and apps (QEMU: boot 9 with data → boot 10, data kept, post-update boot) | Newer Googlebook builds through it; A/B with a fallback after the eMMC install |
| 23 | **The Duet's boot time** | **Low priority** (user, Dec 6) | About 3 min from the USB boot to setup on boot 5's first boot. The user is fine with it. The first boot compiles the boot image and apps, because mica's precompiled code targets the A55 and is dropped; a real Googlebook ships it precompiled | `boot_progress` from `GBOS-LOGS` records it anyway; precompiling for ARMv8.0 is shelved unless QEMU warm boots fall short |
| 24 | **Logs on the stick** (`GBOS-LOGS`) | **Works** (boot 10 on the Duet: the boot's logs, 17 MB of logcat, kernel log and info.txt, are on the stick) | Boots 5 and 6 lost every write made through the mounted FAT32 partition (cause unknown). Boot 7 made it ext4: the whole session survived, and every probe (start, boot completed, every 10 min, shutdown) read back "ok", on the stick's partition and in the `/metadata` copy. Boot 9: the partition was as built (only `lost+found`) though the logger mounted it and logged all session. vold, when it starts, unmounts every mount under `/mnt/` but `/mnt/vendor`, `/mnt/product`, `/mnt/installer`, `/mnt/androidwritable` (`VolumeManager::start`). The logger starts first and races it; boot 9 lost: the mount went at once and the logs went to a folder in RAM; at shutdown init had nothing to unmount. Boot 10 mounts at `/mnt/vendor/gbos_logs` and says once in the kernel log if the mount ever goes. QEMU: a second vold run by hand swept `/mnt/gbos_test` and left the logs mount; after shutdown the partition, read without journal replay, has the whole boot | – |
| 25 | **SystemUI crash loop once online** (was "web pages flicker", boot 6) | **Fixed** (boot 8) | Boot 7: ~3 min after Wi-Fi connected, SystemUI died every ~2.5 s with SIGILL (`ldaprb`, ARMv8.3) in mica's TensorFlow Lite, when Google's servers enabled the back gesture's model. Boot 8 carries Maven Central's 2.11.0 (ARMv8.0) in `SystemUITitan.apk`. On the Duet, SystemUI loaded it (`nativeloader: Load .../SystemUITitan.apk!/lib/arm64-v8a/libtensorflowlite_jni.so`, online) and the same SystemUI process ran the whole ~8 h session | – |
| 26 | **Finishing setup** | **Fixed** (boot 7 image), offline | Online, setup required an update that can't be installed here (boot 6: the device presents itself as a Dell mica on its factory build). Boot 7 removed `ro.setupwizard.require_network=any`, so Wi-Fi can be skipped; setup reached the desktop. Online setup still loops | A newer mica fingerprint may end the loop (see #22 and the update plan in `handoff.md`) |
| 27 | **What Android thinks the Duet has** | **Fixed** in the boot 8b image (QEMU-checked); not yet seen on the Duet (boot 8 used the 15:27 image), so in boot 9 | Setup offered to enroll a fingerprint (boot 7, the user): the emulator's vendor declares a phone's hardware and simulates it. Android believed in a fingerprint reader, three cameras (a rendered scene), UWB, Thread, a context hub, a vibrator and five sensors the Duet lacks. Now the simulations are gone and `gbos-duet-hardware.xml` withdraws what's missing: the feature list is Wi-Fi, Bluetooth, Ethernet, touch, speaker and mic, accelerometer, gyroscope, light. Boot 9 also withdraws Vulkan (#28) | Camera features return with a camera driver (#20); USB webcams and readers would need detection at boot (gbos86-style) |
| 28 | **Web pages in Chrome** | **Works** (boot 9, the user) | Pages and the tab strip flickered and never showed; the new tab page and the address bar were fine (the user). Chrome's GPU process crashed 14 times in 40 s: Chrome ran its own ANGLE on Vulkan, and the only Vulkan driver was the emulator's SwiftShader (CPU). SwiftShader can't export the sync fds Chrome asks for (`UNSUPPORTED: exportInfo->handleTypes 0x10`), so Chrome closed fd -1 (`Check failed: Bad file descriptor`, SIGTRAP), then null derefs. Boot 9 has no Vulkan driver on the Duet (`ro.hardware.vulkan` empty; the loader reads only that, `ro.board.platform` and `ro.vulkan.apex`) and no Vulkan features, so Chrome and apps use GLES on the Mali. QEMU can't show it: there Chrome draws through the system's own ANGLE (GL) and its GPU process never crashed | Duet: zero "GPU process has crashed"; a page shows. Vulkan for games later: the Mali's PanVK reports only Vulkan 1.0 on Bifrost v6 and must be forced (`PAN_I_WANT_A_BROKEN_VULKAN_DRIVER`, kukui port) |
| 29 | **Google's desktop service apps** (repair mode, Tips, Task Manager, battery settings) | **Works** for Tips and Task Manager (boot 13b, the user: "both apps working"); the battery page **fixed in boot 14's image** (untested); Task Manager's process data needs mica's procfs reader (missing) | Each crashed once or twice (boot 8): "Failed to bind to vendor.google.desktop.serviceability.VendorServiceabilityService", a Dell vendor service our vendor doesn't have. Boot 11: only repair mode crashed, its boot receiver on users 0 and 10 (it reads the VPD through that service). system_server's own repair-mode service logs the missing VPD and carries on  Dec 8: the service is not Dell's but Google's: `vendor.google.desktop.serviceability`, a mica vendor priv-app (Java only, 261 KB, requests no permissions, runs as system) that reads /sys and /proc for CPU, storage, battery, thermal and wireless details (like ChromeOS's cros_healthd). Its permissions are `system|signature`, so the privileged Tips and the platform-signed Task Manager may bind it. The battery page's crash isn't in any log yet (QEMU repro under way)  Boot 13b's image, warm QEMU boot (Dec 8): the app installed from /vendor/priv-app; Task Manager opened for user 10 and kept running, 0 crashes  Boot 13's logs (Dec 9) hold the user's crashes, from boot 12's second session: Tips and Task Manager on the serviceability bind (13b's fix); **the battery page** 3 times in Settings' reverse-charging check, `UsbManager.getDeviceList()` on a null `UsbManager`: Android's USB service never started. SystemServer starts it only when the device declares USB host or accessory support, or on an emulator (`ro.boot.qemu=1`), so QEMU never crashed. Our vendor is the emulator's and declares neither; mica's declares both. Boot 13 itself: none of the three was opened, 0 crashes  Boot 13b (Duet): Tips and Task Manager opened, 0 crashes, no "Failed to bind". Task Manager (as `system_app`) then asked servicemanager for `com.google.android.desktop.procfs_reader.IProcfsReader/default` 164 times ("Waited one second"; `ctl.interface_start` refused: not declared) and read `/proc/stat` itself, which enforcing would deny. The service is mica's system_ext `com.google.android.desktop.procfs-reader` (Rust, lazy, `user system`, `group system readproc`), with a VINTF entry and its own system_ext policy, none of which we ship | Boot 14: the battery page. Then mica's procfs reader for Task Manager: the binary, its Rust libraries (ARMv8.0 check), the VINTF declaration and an SELinux domain |
| 30 | **Audio inputs that don't exist** | **Fixed** (boot 11 image; the user: no more phantom mic) | The emulator's audio policy declared an FM tuner and telephony RX/TX (Telecom listed `telephony_rx` and `fm_tuner` as input devices). The Duet has neither; boot 11 removed them from the audio policy | – |
| 31 | **Printing** | **Works** (boot 13, the user: a network printer, through Android's built-in print service); mica's own service **blocked** (ARMv8.1 libraries) | First listed (Dec 7) as missing, because mica's `IppPrintService` was never copied. mica's print service is `IppPrintService` in system/app, not system_ext, and mica has no AOSP `BuiltInPrintService`. Ours (the emulator's system) has `BuiltInPrintService` (IPP Everywhere and Mopria printers on the network), `PrintSpooler` and `GooglePrintRecommendationService`, so network printing should work as is. `IppPrintService` adds USB and older (PPD) printers, but needs 22 libraries we lack, and three of them (`libqpdf`, `libcupsfilters`, `libusb`) use ARMv8.1 atomics the Duet can't run (FINDINGS, "Printing")  Boot 13 (Duet): Chrome's print dialog found the printer (Android's built-in print service, mDNS discovery) and the job completed. Logged on the side: the print-plugin recommendation service isn't found for the desktop user (harmless) | USB and older printers: mica's service, with those three libraries built for ARMv8.0 |
| 32 | **Linux terminal** (Googlebook's Terminal app: a Linux VM) | **Missing** | The image has the virtualization APEX (`com.android.virt`) and mica's desktop Terminal overlay. Our kernel has KVM off; the Duet's CPUs start at EL2 (boot 11), so the kernel could run VMs. 4 GB of RAM is tight for a VM next to Android | Research: KVM on, the `hypervisor` boot properties, then a Duet test (QEMU can't run VMs inside its emulated CPU) |
| 33 | **Play Protect certification, Play Integrity** | **Untested** | The device presents itself as mica ("XPS Googlebook"), with `ro.debuggable=1` and an orange (unlocked) verified boot state. The basic Play Integrity verdict may pass; the device and strong verdicts need hardware-backed security (see "What the Duet can't have") | Check Play Store › Settings › About › "Play Protect certification"; an integrity-checker app |
| 34 | **Apps compiled ahead of time** (speed) | **Missing** | The 193 built-in packages are never compiled ahead of time: every boot-time dexopt in the Duet's logs (boots 8, 10, 11, 12; reason first-boot or boot-after-ota) used the `verify` filter for all 193, so they run on the interpreter and JIT. Apps from Play are compiled at install (boot 8: the Play Store's update and ChatGPT, `speed-profile`). Real Googlebooks ship apps precompiled; mica's precompiled code is cortex-a55 (LSE), so we dropped it. Android compiles in background maintenance (idle and charging), which never ran in any logged session, and each update throws compiled code away again. The framework itself is compiled (odrefresh: "artifacts are VALID")  Boot 13b: `gbos-dexopt` runs `cmd package bg-dexopt-job` once, 20 minutes after boot (after the Bluetooth test, which needs idle CPUs), on real hardware only (it checks the device tree for `google,krane`; under QEMU it logs "skipped: not a Duet", checked). info.txt records its result and the dexopt status tally (QEMU, uncompiled: 78 `verify`, 5 `unknown`)  Boot 13b: the session lasted 9 minutes, so `gbos-dexopt` (20 minutes after boot) never ran | Boot 14: it runs 20 minutes after boot; its briefing has the user judge the power manager in the first 15 minutes, then again after the compilation. If profiles are too thin for speed-profile to compile much, try `speed` for the apps used most |
| 35 | **Hardware video decoding** | **Missing** | Videos decode on the CPU: the codec list is the emulator's (`c2.android.*` software decoders; the `c2.goldfish.*` ones work only in the emulator), and the kernel's MediaTek decoder driver is off (`drivers/media/platform/mediatek/vcodec`). ChromeOS decodes in hardware on this SoC | The kernel driver with its firmware (MT8183's SCP, from linux-firmware at build time, never committed), then a Codec2 HAL for V4L2 decoders (AOSP's `v4l2_codec2`, which ChromeOS's Android uses). A large job |
| – | Keyboard cover, touchpad | **Out of scope** | The user has no keyboard cover (keylayout stays in, it costs nothing) | – |
| – | Headphone jack | **Out of scope** | Krane has none | – |
| – | USI pen | **Out of scope** | The user has no pen to test with (Dec 6). The kernel side is the same Goodix device as touch | – |

## What the Duet can't have

Limits of the hardware or of how Google ships Googlebook, not bugs we can fix (Dec 7):

- **Hardware-backed security.** A real Googlebook keeps its keys, lock-screen PIN and disk-encryption keys in a
  security chip or a TEE. The Duet has no TEE Android can use. Its own security chip (Cr50) runs Google-signed
  ChromeOS firmware that can't be replaced. So KeyMint and Gatekeeper are software (the emulator's), and the PIN
  isn't rate-limited by hardware. Consequences:
  - **Play Integrity's device and strong verdicts** (#33) need a locked, verified boot and a hardware-backed key. Some
    banking apps and games refuse to run, and Google Wallet's tap to pay needs them too (the Duet has no NFC
    anyway).
  - **Widevine L1** (DRM keys in a TEE) is impossible, so L3 only: streaming apps play in SD at most, and some
    refuse to install or play.
- **Google's own system updates.** Googlebook updates are built for Dell's (or HP's) hardware, partition layout and
  keys. Ours come from rebuilding with Google's newer images (#22), so security patches arrive when we rebuild.
- **Hardware the Duet doesn't have:** fingerprint or face unlock, NFC, cellular, GPS, a headphone jack. (Pen and
  keyboard cover exist for the Duet, but the user has neither: out of scope above.)
- **Hardware-bound speed and AI.** 4 GB of RAM and a 2019 mid-range chip (ARMv8.0) against Googlebooks' newer chips
  and more memory: less multitasking. On-device AI models that need newer hardware or more memory probably won't
  run (untested); cloud features such as the Gemini app don't depend on it.
- **Future Googlebook-only app updates** could use instructions the Duet's CPU lacks. Today's images are clean
  (`apk_isa_scan.sh`); rerun the scan when apps change.

## Errors and warnings in the logs

Sources: boot 4's screen photo (kernel console, about 5–26 s in) and the QEMU logs of the same image. The full
list comes from boot 5's logs.

| Message | Status | Why |
| --- | --- | --- |
| `dlkm_loader: Failed to insmod ...` + abort and backtrace | **Fixed** (Dec 6 06:48 image; confirm on boot 5) | The emulator kernel's modules can't load into ours. Now only runs on the default QEMU guest |
| `goldfish-logcat` restarting every 5 s | **Fixed** (17:51 image) | Emulator-only service, disabled |
| Bluetooth HAL tombstones (`FORTIFY: FD_SET: file descriptor -1`), then `hci_backend_aidl.cc:43 initializationComplete` aborts in the stack (boot 8: 10 each) | **Broken**; fix in the boot 9 image | Feature #5: no controller (the UART never probed, the modules weren't loaded) |
| `Bluetooth: hci0: QCA Failed to request file: qca/nvm_00440302_i2s_eu.bin (-2)`, `Failed to download NVM`, `Opcode 0x0c14 failed: -110` (boot 9) | **Fixed** (boot 10: "QCA Downloading qca/nvm_00440302_i2s_eu.bin") | The file was installed under the base kukui DTS| `Bluetooth: hci0: Frame reassembly failed (-84)`, `Received unexpected HCI Event 0x00`, `command 0x1002 tx timeout`, `crash the soc to collect controller dump`, `Injecting HCI hardware error event` (boot 10) | **Broken** | After setup completes the chip stops answering (#5) |
| `ActivityManager: 98% .../android.hardware.bluetooth-service.default: 8.1% user + 90% kernel` (boot 10) | **Broken** (a side effect) | The HAL busy-waits for `hci0` while Bluetooth is on; goes once `hci0` comes up (#5) |
's name; krane's DTS overrides it (#5) |
| `Playback_1: ASoC: no backend DAIs enabled for Playback_1, possibly missing ALSA mixer-based routing` (boot 9) | **Fixed** (boot 10: the speaker works) | DL1 isn't routed to the speaker amp until `gbos-audio.sh` sets `I2S3_CH1/2 DL1_CH1/2` (#3) |
| `mt6577-uart 11002000.serial` / `11003000.serial: probe ... failed with error -22` (boot 8) | **Fixed** (boot 9 image; QEMU: "Serial: 8250/16550 driver, 4 ports") | GKI's `SERIAL_8250_RUNTIME_UARTS=0`: the 8250 core never registers. `8250.nr_uarts=4`. ttyS0 is the AP debug UART (SuzyQ): init's userdebug console shell runs there, reachable only with the cable |
| `bt_vhci_forwarder: Unable to open /dev/vhci` (boot 8) | **Fixed** (boot 9 image) | The emulator's virtual Bluetooth bridge; removed |
| Chrome `GPU process exited unexpectedly`, `Check failed: . : Bad file descriptor (9)`, SwiftShader `UNSUPPORTED: exportInfo->handleTypes 0x00000010` (boot 8) | **Fixed** (boot 9: pages show, the user) | Feature #28 |
| `drmhwc: Failed to set brightness to N at /sys/class/backlight/backlight_lcd0/brightness (13)`, `Failed to turn backlight on at .../bl_power`, `SurfaceFlinger: presentOrValidate failed ... BAD_PARAMETER` (boot 8) | **Fixed** (boot 9 image; Duet check pending) | Feature #10 |
| `drmhwc: could not create drm fb -22` + `Failed to rm fb` (boot 8: 126, at app launches) | Open (low) | MT8183's DRM keeps the 64×64 minimum framebuffer size; a 42 px status bar buffer fails AddFB2. Harmless with the `client` backend (everything is GPU-composited anyway); the kukui port's `mtk-drm-mt8183-min-fb-size.patch` is needed once drm\_hwcomposer composes with planes |
| `AndroidRuntime: ... Failed to bind to vendor.google.desktop.serviceability.VendorServiceabilityService` (boot 8) | Open (minor) | Feature #29 |
| `Fatal signal 4 (SIGILL) ... (SysUiBg) ... (ndroid.systemui)`, `#00 ... SystemUITitan.apk!libtensorflowlite_jni.so` (boot 7) | **Fixed** (boot 8 image; QEMU-tested) | Feature #25: mica's TFLite uses ARMv8.3 instructions; the back gesture's model loads once Google's servers enable it |
| `MultiDisplayService: failed to open multiDisplay pipe, retry` / `android_emulator_multidisplay_JNI: Error opening multidisplay pipe -104`, ~12,000 a second (boot 7) | **Fixed** (boot 8 image) | The emulator's extra-display app looking for the emulator's host; removed (`graft.sh`) |
| `ueventd: Failed to symlink /dev/block/mmcblk0p10 ... by-name/reserved` | **Expected** | ChromeOS's eMMC has two partitions named `reserved`. Only the per-device link collides; Android never uses the eMMC |
| `Checkpoint: No magic`, `vdc ... restoreCheckpoint ... No magic`, `vdc call failed with error code: 25` | **Expected** | userdata has `checkpoint=block`; no update is pending, so there's nothing to roll back |
| `keystore2 generateKey returned service specific error: -67` | **Expected** | KeyMint `ROLLBACK_RESISTANCE_UNAVAILABLE`: vold asks for rollback resistance first, then retries without. Software KeyMint, as on any device without a secure element (the Duet's cr50 runs ChromeOS-only firmware) |
| `vold: Error getting bootctrl v1.0 module` | Open: feature #22 | No boot-control HAL |
| `Unable to set property 'ro.boottime.init.fsck.data'`, `Could not load single persistent property file`, `logd: Cannot read /data/misc/logd/event-log-tags` | **Expected**, first boot only | userdata freshly formatted. Check they're gone on a second boot |
| `selinux: setxattr failed: /cache: Read-only file system` | Open (low): feature #12 | `restorecon` on a read-only root directory |
| `cutils-trace: Error opening trace file: Permission denied` | Open (low) | A process tries to trace before init opens tracefs to it; who it is isn't known yet |
| `FAT-fs (sda6): Volume was not properly unmounted` | **Expected** after a power-off | The kernel's own dirty flag; `fsck_msdos -p -f` repairs the volume before it's mounted. Shouldn't appear after a shutdown from the power menu: check on boot 5 |
| `avc: denied ... tcontext=u:object_r:unlabeled:s0` (QEMU) | **Fixed** (next image; QEMU-tested) | Files on our rebuilt partitions without SELinux labels, or with types this policy lacks. `selabel.py check` now fails the build on any; none under QEMU enforcing |
| `servicemanager: ... Could not find com.google.android.snapshot.ISnapshot/default in the VINTF manifest` (also `IDrmNetworkService`, `IVideoChatManager`) | **Fixed** (next image; QEMU-tested) | mica's system_server registers three VINTF-stable services the emulator's system manifest doesn't declare. Hidden behind an SELinux denial until Dec 7; `graft.sh` copies mica's fragments |
| `prng_seeder: HWRNG not available within timeout, parking thread` (boot 5 photo) | Open (low) | The Duet has no `/dev/hwrng`: the krane DT has no RNG node, the firmware apparently doesn't offer SMCCC TRNG (to confirm in the logs), and the cr50 TPM (SPI, `google,cr50`) has no driver (`TCG_TPM` off). Processes still get entropy from the kernel (`getrandom`). Fix: `TCG_TIS_SPI_CR50` + `HW_RANDOM_TPM` (GetRandom only; ChromeOS's TPM data untouched) |
| `init: Unable to set property 'ro.hardware.egl'/'vulkan'/'gralloc' ... already set` (boot 5 photo, QEMU too) | **Expected**; only `gralloc` since the boot 9 image (EGL and Vulkan come from the command line) | `vendor/build.prop` (vendor.sh step 1) sets them before any `.rc` runs; `init.ranchu.rc` then tries again from the command line. That's how `ro.hardware.egl=angle` beat the command line until boot 6, which drops it from `build.prop`: boot 6's `kernel.txt` should still have the `vulkan` and `gralloc` lines but not the `egl` one |
| `init.ranchu.rc` `setprop ... doesn't exist while expanding '${ro.boot.qemu.*}'`, `low_ram`, `checkjni`, `angle_feature_overrides` | **Expected** | Emulator-only command-line properties the Duet doesn't pass |
| A ~100 s pause in the console after `keystore2 ... -67` on a first boot (boot 5 photo: 22 s → 120 s) | **Expected**, first boot only | The console shows only warnings by then; the time goes to compiling the boot image and apps (odrefresh, dexopt; ~18 min under QEMU) |
| `BpfLoader-rs: Error when loading .../timeInState.bpf` and `.../dmabufIter.bpf: No such process` (boot 5, QEMU too) | Open (low) | Two optional BPF programs: per-app CPU time (battery stats) and dma-buf accounting. The kernel lacks what they attach to; check which config they need |
| `init: cannot setexeccon('u:r:vendor_sys_qti_display:s0')` (boot 5, QEMU too) | Open (low) | A Qualcomm display helper from mica's partitions; no such domain in our policy, and no Qualcomm display. Remove it in `graft.sh` |
| `healthd: Failed to lookup glob /sys/devices/platform/*gcdd/system_dev_stat: -3` (boot 5, QEMU too) | **Expected** | Googlebook's health HAL looks for a sysfs path on its own hardware |
| `logd: FrameworkListener: read() failed (Connection reset by peer)` (boot 5, QEMU too) | **Expected** | A log client hung up; harmless |
| `SurfaceFlinger: map unknown (BT709 sRGB Full range)/(Unknown RenderIntent) to default color mode` (every Duet boot since 7) | Open (low) | One line per frame while the screen changes, up to 60 a second: about 7% of boot 13's main log. mica's product overlay `FrameworkDesktopOverlay` offers two colour modes, Natural (0) and a vendor mode (256) for mica's own panel; the Duet runs with 256 (`persist.sys.sf.native_mode`). Our display driver doesn't know that render intent, so SurfaceFlinger falls back to the native mode every frame and logs it. The picture is the native one either way. Fix later: Natural as the mode (a setting or our own overlay) (FINDINGS, "Boot 13 on the Duet") |

## Boot 9 (planned Dec 6, run Dec 7): Chrome, brightness, Bluetooth

**Results (Dec 7, the user, and the kernel log in pstore):** Chrome shows pages (#28) and the brightness slider
works (#10). Bluetooth stayed off (#5: the NVM file was missing under the DTS's name), and there was no sound and no
recording (#3: the speaker route; the kernel log names it). The boot's own logs were lost to vold's start-up sweep
of `/mnt/` (#24). All three causes are fixed in boot 10. The plan as it was:


Boot 8 stayed up online for ~8 hours: the back swipe, Google sign-in and the Play Store work (#25 fixed). It left
three things broken: web pages in Chrome (#28), the brightness slider (#10) and Bluetooth (#5), which the user
needs for their keyboard.

**Goals:**
1. **Chrome shows web pages** (#28). Success: a page loads and stays steady, scrolling works; failure: the
   flicker again.
2. **Brightness changes** (#10). Success: the slider dims and brightens, no black flash.
3. **Bluetooth switches on and pairs the keyboard** (#5). Success: Bluetooth stays on and the keyboard types in
   Googlebook. Partial: it switches on but finds nothing, or pairing fails (the logs say how far it got). If it
   switches itself off again, the likely cause is the address (an unconfigured controller the HAL can't see,
   FINDINGS): a known risk with a small fix, not a regression.
4. **Setup without a fingerprint step** (#27; boot 8 used the image before that fix).

**What the image changes from boot 8's** (Dec 6 18:00, "boot9", `.img` sha256 `4a0ca56e…5ec69ab3`, `.zst`
`932af28b…83195e6e`, archived as `build/out/archive/gbos-duet-usb-20261206-boot9.img.zst`):
1. **No Vulkan on the Duet** (#28): `ro.hardware.vulkan` no longer in `vendor/build.prop`; the Duet's command line
   names no driver (QEMU's still names SwiftShader for ANGLE); the four Vulkan features withdrawn.
2. **Backlight** (#10): `brightness` and `bl_power` owned by `system:graphics`, 0664 (`gbos.rc`, early-boot).
3. **Bluetooth** (#5): `8250.nr_uarts=4` on the command line; `hci_uart` (with `bluetooth`, `btqca`, `rfkill`)
   loaded at early-boot; `/dev/rfkill` 0660 `bluetooth`; `bluetooth.le.disable_apcf_extended_features=1`;
   `bt_vhci_forwarder` removed.
4. **Only the Duet's hardware** (#27, from 8b): no fingerprint, cameras, UWB, Thread, context hub, vibrator.
5. **Logs:** `info.txt` records the Vulkan driver, the 8250 ports, the Bluetooth controllers and whether the device
   tree has an address, and the backlight files' owner. `duet-logs.sh` records, from ChromeOS, whether its device
   tree or VPD carries the Bluetooth address (presence and key names only).

Unchanged: the kernel binary, Mesa, Wi-Fi, setup, TensorFlow Lite.

**Tested in QEMU** (warm boot, `GUEST=usb`, the Duet's command line): SurfaceFlinger still on ANGLE/SwiftShader
there; no Vulkan feature; "Serial: 8250/16550 driver, 4 ports"; `hci_uart`, `btqca`, `bluetooth`, `rfkill`
loaded; `/dev/rfkill` `bluetooth:bluetooth` 0660; switching Bluetooth on, the HAL opens rfkill and waits for
`hci0` (QEMU has no controller) instead of aborting; no `bt_vhci_forwarder`; no crashes. Chrome's crash doesn't
happen under QEMU (Chrome uses the system's ANGLE there), so Chrome and the backlight are the Duet's tests.
Seen once while testing: a `find /` over adb walked `/proc` and oopsed the kernel in `proc_map_files_readdir`
(QEMU, root shell); nothing on the device does that, noted in `notes/FINDINGS.md`. The first build's address probes
looked under `/proc/device-tree`, a symlink `find` doesn't follow, so they always said "absent"; they now search
`/sys/firmware/devicetree/base` (QEMU: finds properties there, none through the link).

**Tests:**
1. **Setup:** skip Wi-Fi. Does it offer a fingerprint?
2. **Chrome:** connect Wi-Fi, open a few web pages; scroll. Steady?
3. **Brightness:** move the slider from low to high. Does the screen dim and brighten, without a black flash?
4. **Bluetooth:** switch it on in quick settings. Does it stay on? Then Settings › Connected devices › Pair new
   device, and pair the keyboard (put it in pairing mode). Does it type?
5. Keep using it online for a while (as on boot 8).

**Checklist:**
1. In ChromeOS's console (VT2, as `chronos`), stick on the hub:
   ```
   cd ~/Downloads
   scp <you>@<build-host>:gbos-duet/build/out/archive/gbos-duet-usb-20261206-boot9.img.zst gbos-duet-usb.img.zst
   sha256sum gbos-duet-usb.img.zst          # must be 932af28bd4be3f7a43905961dd20877c42c2dd335ac6bb15fe07693e83195e6e
   lsblk -d -o NAME,SIZE,TRAN,MODEL         # the stick is the "usb" one, e.g. sda. Never mmcblk0: that's ChromeOS
   sudo umount /dev/sda?* 2>/dev/null       # ChromeOS mounts the stick's partitions on its own
   zstd -dc gbos-duet-usb.img.zst | sudo dd of=/dev/sda bs=4M conv=fsync status=progress
   lsblk -f /dev/sda                        # six partitions; sda6 is ext4 GBOS-LOGS
   ```
2. Reboot, developer screen › **Boot from external disk**.
3. Setup and the tests. Writing the stick wipes boot 8's setup and account: set them up again.
4. Power menu › **Restart**, then Ctrl+D into ChromeOS and sign in.
5. In VT2:
   ```
   curl -fsSL https://raw.githubusercontent.com/icepcp/gbos-duet/master/scripts/duet-logs.sh | sudo bash
   scp ~/Downloads/gbos-logs-*.tar.gz <you>@<build-host>:gbos-duet/build/duet-logs/
   ```

**Recovery:** anything stuck for more than about 10 minutes: hold power for 10 s, start ChromeOS, do step 5 anyway.
ChromeOS on the eMMC is never touched. Boot 8's image is the fallback (stable, without these three fixes).

**After this: boot 10**, below.

## Boot 10 (prepared Dec 7): adb closed, updates that keep data, sound, sensors, Bluetooth firmware, logs

**Image** (Dec 7 07:49 build, "boot10", archived `build/out/archive/gbos-duet-usb-20261207-boot10.img.zst`): `.zst`
sha256 `2e7d0e78ee728127b4ef600d7a2936ac8ab728d1e7d76e14497baad5cb335039`, `.img`
`35c38021c47900c846742512b57d020eed40c816e8e939ab624d9772ebc58c79`. Built up through three candidates (rc1 03:32:
items 1, 3, 4; rc2: the sensors HAL; rc3: the Bluetooth address step), a 05:58 build (the info.txt sensor list) and,
after boot 9's results, this one (items 6 and 7); the earlier ones are removed from the archive. System is the same
throughout, so the update results below hold. Auto-rotate is off by default (`accelerometer_rotation` 0, QEMU), so
an unverified axis map can't turn the screen by itself: the briefing turns it on as a test. Briefing:
`build/out/briefing-boot10.md`. `duet-update.sh` as tested: commit `f9cd547388f95a00d377ecdba707b94c1bdd8a82`; the briefing pins its
download URL to that commit (`raw.githubusercontent.com/icepcp/gbos-duet/f9cd547/scripts/duet-update.sh`: GitHub resolves the
short hash, same sha256 as the commit's file, checked Dec 7; the full hash was too long to type) and asks what QEMU couldn't cover: still signed in, Wi-Fi remembered, Chrome and the Play Store open.

**Planned contents:**
1. **adb closed on the Duet** (#1).
2. **Bluetooth address:** if Bluetooth comes up without a usable address, `gbos-btaddr` sets it from the VPD
   (rc3; it does nothing to a configured controller).
3. **The first stick update that keeps setup and the account** (#22): `duet-update.sh` over boot 9's stick,
   instead of a full write.
4. **Speaker and microphone** (#3).
5. **Sensors: auto-rotate and adaptive brightness** (#8), added after the rest (below).
6. **Bluetooth's NVM file** under the name krane's DTS asks for (#5; boot 9's cause).
7. **Logs that survive vold:** the log partition at `/mnt/vendor/gbos_logs` (#24; boot 9's loss).

**QEMU results (Dec 7):** a copy of the saved first boot, on boot 9's image, booted (427 s), got three markers (a
file in user storage, a global setting, a persistent property) and shut down cleanly. `duet-update.sh` then wrote
boot 10 onto that disk through qemu-nbd (7233 MiB, read back and checked, 2 min). On raw images: the result is
byte-identical to boot 10 up to the end of super and to boot 9 after it; an older layout (the 06:48 image) and a
non-USB disk are refused. Then:
- **Data kept:** all three markers there after the update; user storage unlocked.
- **Android saw the update:** vendor fingerprint `16489338.ge1657a24`, the package cache replaced (it's keyed on
  the combined fingerprint), 279 packages as before, `boot_completed` at 368 s.
- **adb closed** with `ADBTCP=0`: adbd stopped, `persist.sys.usb.config` none, `adb_enabled` 0, listen
  `vsock:5555`, no TCP listener, host `adb connect` fails. With `adbtcp=1`: adbd up on `tcp:5555,vsock:5555`.
- **Audio:** `gbos-audio` ran and reported no MT8183 card (QEMU has none).
- SystemUI hit one ANR during the post-update boot (TCG load), as QEMU does under load; no new tombstones.
- **Sensors (rc2):** a cold first boot of rc2 (1321 s, one boot) and a warm boot from it (379 s): the multihal
  with the kukui sub-HAL runs from its first start, no restarts, no tombstones, `dumpsys sensorservice`: "No Sensors
  on the device" (QEMU has no EC). Saved as the warm snapshot.
- **Bluetooth address step (rc3):** `gbos-btaddr` (tools/gbos-btaddr.c, static, ISA-clean) starts after `hci_uart`
  and reported "no controller after 40 s" (QEMU has no Bluetooth UART); warm boot clean, nothing else changed. The
  unconfigured path can't run here (the build host's kernel has no Bluetooth; vhci can't take an address): its mgmt
  encoding was checked against the kernel's `net/bluetooth/mgmt.c` and `mgmt.h`.
- **Boot 9's fixes (07:49 build):** warm boot 381 s. The logger mounted at `/mnt/vendor/gbos_logs`; a second vold
  started by hand (its start-up sweep is the one that took boot 9's mount) unmounted a test mount at `/mnt/gbos_test`
  and left the logs mount, with the logger and its three open files. Init unmounted it at shutdown, and the
  partition read through qemu-nbd with `ro,noload` (no journal replay, the worst ChromeOS could do) has the boot's
  folder: kernel log, 5.5 MB logcat, properties, info.txt. `/vendor/firmware/qca/` has `nvm_00440302_i2s_eu.bin`
  and the rampatch.
- (The first warm snapshot saved after the update test was broken by `qemu_warm_save.sh`, not by the update: see
  handoff's gotchas. The update test itself ran on the intact chain.)

Later: newer Googlebook builds (the update plan in `handoff.md`), Dell's service apps, the frame-buffer size patch, and the hardware report.

**Results (Dec 7 08:39 UTC, the user and the logs):** the update kept everything ("my data still there like before,
works amazingly"). The speaker works, auto-rotate turns the right way, adaptive brightness dims. The microphone is far
too quiet (#3), an "external microphone" that doesn't exist is offered (#30), and Bluetooth still won't turn on (#5).
The stick's logs survived for the first time since boot 8 (#24), and adb was closed (#1).

## Next boot (11): Bluetooth tries, microphone gain, no phantom inputs (Dec 7)

**Image** (Dec 7 09:51 build, "boot11", archived `build/out/archive/gbos-duet-usb-20261207-boot11.img.zst`): `.zst`
sha256 `ed3d10f62fe9d24574ab2785d1a0e6a9fd3f377c56e44b2e711223e6accf57d7`, `.img`
`1a2053eeac6b63bfbd64f3547f3d3371163e681c28c4a0f9316674557fee9edf`. Briefing: `build/out/briefing-boot11.md`.
The first kernel change since Dec 5 (`kernel/patches/0004`, `0005`). Vendor and KERN-A change; system, system_ext
and product don't, so no post-update boot. Written with `duet-update.sh` over boot 10's stick.
1. **Bluetooth (#5):** `hci_uart.qca_oper_speed` (the operating speed for the next setup) and the ROME chip powered
   off on unbind (0004). `gbos-bt.sh` watches the boot's first power-on; if it fails (the driver's injected hardware
   error, or 90 s), it unbinds, sets the next speed and binds: 3 Mbaud again, 3 Mbaud with the deep CPU idle states
   off, 2 M, 1 M, 115200. The first that works stays. Per try: the UART's counters (`oe` overruns, `fe` framing
   errors) and whether the HAL was running. A few minutes, at most ~10 (a try with no error line runs to its 90 s cap); a notification says when it's done. Results in
   info.txt, logcat and the kernel log (tag `gbos-bt`). Our kernel panics on an oops and reboots at once
   (`PANIC_ON_OOPS`, `PANIC_TIMEOUT=-1`): a marker on `/data` (`/data/vendor/gbos-bt-v1.reprobe`) exists only while an
   unbind and bind are under way, and a boot that finds it makes no re-probes, so an oops there can't restart the
   Duet at every boot. The loop was checked on the host with stubs (all six tries failing; a stick with the marker).
2. **Microphone (#3):** `snd_soc_mtk_common.capture_gain` (0005: the MediaTek PCM driver multiplies captured 16-bit
   samples, saturating), set to 16 by `gbos-audio.sh`. Playback now goes through the same new `.copy` callback (a
   plain copy, as ALSA's default), not yet run on the Duet: if the speaker goes silent in boot 11, look there first,
   not at the routes.
3. **Phantom inputs (#30):** the FM tuner and telephony devices, mix ports and routes removed from the audio policy.
4. **info.txt:** the sensor list and PCM names extracted properly (boot 10's lines were noise).

**QEMU (USB guest, warm boot, Dec 7):** the guest ran the new kernel (built 09:21), and KERN-A holds the same Image
(extracted from the built image's FIT: identical). `snd_soc_mtk_common.capture_gain` reads 1 and takes 16;
`hci_uart.qca_oper_speed` reads 0 and takes 2000000. `gbos-bt` at boot (the USB guest has the Duet's command line):
"no QCA Bluetooth UART here (driver: yes, device: none, speed parameter: yes)", and its line reached info.txt; its
kernel-log markers are there for the failure check. Audio policy: the inputs are Built-In Mic and Remote Submix In
(Android's internal capture, as before); audioserver up, no crashes. The notification: `cmd notification post` run as
root is dropped without a word, as the shell user it's posted (and shown once setup is complete; seconds late under
TCG), so `gbos-bt` posts through `su 2000` (found here; the image was rebuilt for it: that one line, which the QEMU guest
never reaches, so no second boot; the command was checked by hand in the guest). The 09:51 build adds the re-probe
guard and the HAL check (`pgrep -f`: the HAL's process name is cut to 15 characters) to `gbos-bt.sh`, again past the
point the QEMU guest reaches; earlier candidates removed from the archive. The partition table is
byte-identical to boot 10's, so `duet-update.sh` keeps the data.
