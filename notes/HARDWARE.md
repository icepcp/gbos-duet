# Duet hardware: support status and plan

This page covers every piece of hardware in the Lenovo Chromebook Duet (krane, MT8183): what the kernel already
does, what Android still needs, where each driver will come from, and in what order to do the work. The evidence
behind each entry is in "What was checked" at the end. Written Dec 5 2026, before the first boot on hardware, so
every "kernel: built in" entry still means "built in, untested". Updated the same day with what the kukui
LineageOS port found on krane (details in FINDINGS, "Other Duet projects"). **Dec 6:** the first boot on hardware
reached a usable setup wizard; the entries marked **Works (Dec 6)** are confirmed by the user, the rest are still
untested.

## Where the Android-side drivers (HALs) come from

Googlebook's own vendor HALs (mica, a Snapdragon X Googlebook) would be the natural fit: several are written for
Chromebook-style hardware with a ChromeOS EC. Most of them can't run on the Duet's ARMv8.0 cores, though; see
"mica's desktop HALs" below. In order of preference, the sources are:

1. **The Android emulator's vendor image**, which the build already uses. Several of its HALs are generic and talk
   to real kernel interfaces.
2. **Cuttlefish's vendor APEXes** (`/mnt/cf/vendor/apex`), as with drm\_hwcomposer already. Available: audio, wifi,
   bluetooth (`com.google.cf.bt`), health, usb, thermal, power, light, vibrator, gatekeeper/keymint, and a V4L2
   camera provider (`com.google.emulated.camera.provider.hal.v4l2`).
3. **mica binaries that pass `unguarded.sh`**, which must hold for their libraries too.
4. **The kukui LineageOS port's vendor binaries** (github.com/alpha-liu-01/android_device_google_kukui; see
   FINDINGS, "Other Duet projects"). They're built for this exact hardware, as armv8-a, for API 36, and
   Apache-2.0: Mesa Panfrost/PanVK, an IIO sensors sub-HAL, v4l2\_codec2, libcamera. Not yet checked: their
   library dependencies against our vendor, and API 36 vendor code on our API 37 system. They come from the
   1.1 GB release image.
5. **Our own small HALs**, where nothing generic exists. These need a build setup for vendor code, such as a
   partial AOSP checkout. The build host has 4 cores, 31 GB RAM and about 176 GB free.

## Status and plan

Phases: **0** is the first boot on the Duet, **1** daily basics, **2** speed, battery life and the eMMC install,
**3** extras. Sizes are relative.

| Hardware | Chip / interface | Kernel | Android side | Phase, size |
| --- | --- | --- | --- | --- |
| Internal display | DSI panel: BOE tv101wum-nl6 (sku176) or AUO kd101n80-45na (sku0) | Built in. One driver (`panel-boe-tv101wum-nl6.c`) handles both. **Patch 0002** lets drm\_hwcomposer take DRM master from minigbm (mediatek-drm has no render node; without it: "HWC did not hotplug", as on the kukui port) | drm\_hwcomposer (`client` backend). It reads the panel's `rotation = <270>`. **Works (Dec 6):** the setup wizard on the panel. Still to check in dmesg: whether patch 0002's takeover happened | 0, done |
| Brightness | PWM backlight (`backlight_lcd0`) | Built in | drm\_hwcomposer drives `/sys/class/backlight/backlight_lcd0` itself ("Associated backlight backlight_lcd0 with display 0"). Boot 8: every write failed with EACCES (root-owned files, composer runs as `system:graphics`), each failure cost a frame (black flash). **Boot 9 image:** `gbos.rc` chowns `brightness` and `bl_power` at early-boot | 0, verify on boot 9 |
| Touchscreen, USI pen | I2C-HID, Goodix `27c6:0e30` (sku176) / `27c6:0e31` (sku0); finger and pen are separate nodes with the same id | Built in (`I2C_HID_OF`, `HID_MULTITOUCH`) | Native Android HID touch and stylus. **Done Dec 5:** IDC files with `touch.orientation = ORIENTATION_270` (vendor.sh), which the kukui port needed on krane with the same rotated display. **Works (Dec 6)**; pen untested | 0, done |
| Keyboard cover, touchpad | "hammer" (`18d1:503c`) over USB through pogo pins and the onboard GL850G hub (`usb5e3,610`) | Built in (`HID_GOOGLE_HAMMER`). Attach/detach is the `cros-cbas` tablet-mode switch | **Done Dec 5:** `Vendor_18d1_Product_503c.kl` maps the top row (F1–F10) to its keycaps, in the order the kukui port checked on krane. SW\_TABLET\_MODE switches between tablet and desktop | 1, verify |
| Power and volume keys | MT6358 PMIC keys, EC switches, gpio-keys | Built in | Standard keys. **Works (Dec 6)** | 0, done |
| Battery and charging | EC: `sbs-battery` through the EC I2C tunnel, `cros-usbpd-charger` | Built in. **Patch 0003** (from the kukui port): the tunnel's -EIO on RunTimeToEmpty no longer drops every battery uevent | The emulator's `health-service.example` reads `/sys/class/power_supply`. Keep `ro.boot.fake_battery` unset. Charge limits come later (mica's `ec_battery_limits` is clean on its own) | 1, small |
| Wi-Fi | QCA6174A on SDIO | `ath10k_sdio` modules (+`PWRSEQ_SIMPLE` for the SDIO host). Firmware and board file (`LE_Krane` variant) are in `/vendor/firmware`, and `gbos.rc` loads the modules. Known from the kukui port: on a first boot busy writing userdata, the SDIO firmware download times out and isn't retried; unbind/bind `ath10k_sdio` later | The emulator's `android.hardware.wifi-service` + wpa\_supplicant (nl80211). **Works (Dec 6):** connected during setup, on the first boot | 1, done |
| Bluetooth | QCA6174A on UART1 (`serial@11003000`, serdev child `qcom,qca6174-bt`, enable GPIO 120, 32k clock) | `BT`, `BT_QCA`, `BT_HCIUART`(+QCA, serdev) as modules; firmware `qca/rampatch_00440302.bin` and linux-firmware's `nvm_00440302_i2s_eu.bin` under its own name (the name krane's DTS asks for; boots 8b and 9 had it renamed). **Boot 11 image:** `kernel/patches/0004`: `hci_uart`'s `qca_oper_speed` parameter (the speed for the next setup) and the chip powered off when the device is unbound. **Boot 8:** the UART never probed (-EINVAL): GKI's `SERIAL_8250_RUNTIME_UARTS=0` keeps the 8250 core unregistered. **Boot 9 image:** `8250.nr_uarts=4` on the command line, `hci_uart` loaded at early-boot (`gbos.rc`) | The emulator's HAL (AOSP `net_bluetooth_mgmt`) unblocks through `/dev/rfkill` (now 0660 `bluetooth`) and waits for a *configured* `hci0` over mgmt. QEMU: "waiting for hci interface 0", no abort. Duet unknowns: whether the chip keeps its own address (else unconfigured: see FINDINGS, "Boot 8 on the Duet"); APCF quirk handled by `bluetooth.le.disable_apcf_extended_features=1`. Boot 9 (Duet): the UART probed and `hci0` registered; the rampatch loaded, then no NVM file: krane's DTS asks for `qca/nvm_00440302_i2s_eu.bin` (`mt8183-kukui-krane.dtsi` overrides the base kukui name), which boot 10 installs under that name. **Boot 10 (Duet):** the NVM loads and setup completes, then the first reply longer than the UART's FIFO (32 bytes as the 8250 core sees it; Read Local Supported Commands, 71 bytes) loses bytes: "Frame reassembly failed", a 0x1002 timeout, no controller. The UART: 26 MHz clock, no DMA in the DT, RTS/CTS on (`hci_qca` enables it), 3 Mbaud is 2.9885 M (0.38% slow), 2 M and 1 M exact. **Boot 11 image:** `gbos-bt.sh` retries (3 M twice, 3 M with deep idle off, 2 M, 1 M, 115200) and records the UART's `oe`/`fe`/`brk` counters per try | 1, boot 11 |
| Audio | MT8183 AFE, MT6358 codec, MAX98357A speaker amp (`mt8183_mt6358_ts3a227_max98357`; the TS3A227E jack chip is in the card's name, but **Krane has no 3.5 mm jack**) | Built in | Speaker and built-in mic only. **Boot 10 image:** `gbos-audio.sh` (vendor.sh step 7) sets, with `tinymix` at boot, the speaker route `I2S3_CH1 DL1_CH1` and `I2S3_CH2 DL1_CH2`, and the DMIC route `MTKAIF_DMIC` On, `Mic Type Mux` DMIC, `UL3_CH1 ADDA_UL_CH1` and `UL3_CH2 ADDA_UL_CH2` (alsa-ucm-conf's, via the kukui port; names checked in our kernel). The emulator's HAL (7.1, tinyalsa "talsa") hard-codes card 0, device 0 both ways: device 0 is DL1 (speaker); for recording, `/dev/snd/pcmC0D0c` links to `pcmC0D5c` (UL3, Capture\_3; memif VUL2 has mono). If the card isn't card 0 (a USB DAC at boot), the script sets nothing and says so. **Boot 10 (Duet):** the speaker works; the mic records far too quietly: the DMIC path has no codec gain (`PGA Volume` is on the analog mic path). **Boot 11 image:** `kernel/patches/0005` multiplies captured 16-bit samples by `snd_soc_mtk_common.capture_gain` (saturating, in the platform driver's `.copy`), which `gbos-audio.sh` sets to 16 (the kukui port's HAL factor) | 1, boot 11 |
| Accelerometer, gyro (auto-rotate), light | Behind the EC, exposed as IIO by `cros_ec_sensors` / `cros_ec_light_prox` | Built in (`CROS_EC_SENSORHUB`, `IIO_CROS_EC_SENSORS`) | **Boot 10 image:** the emulator's AIDL multihal (kept now) loads the kukui LineageOS port's IIO sub-HAL (`android.hardware.sensors@2.1-kukui-subhal.so`, from their vendor image at build time, `vendor.sh` step 7b) by `hals.conf`. It matches the IIO devices `cros-ec-accel`, `cros-ec-gyro`, `cros-ec-light`, reads `/dev/iio:deviceN`, and maps axes from our `sensor_hal_configuration.xml` (identity, as theirs: same 270-degree display frame). ueventd gives the IIO nodes and buffer/scan controls to system. QEMU: runs clean with no sensors. Rotation and light untested on the Duet | 1, medium |
| External display | DPI, ITE IT6505 DP bridge, USB-C DP alt mode (EC extcon for hot-plug) | **Added Dec 5:** `kernel/patches/0001` + `DRM_ITE_IT6505=y`. The kernel caps modes at a 100 MHz pixel clock: ≤1080p30, usually 720p60 | drm\_hwcomposer hot-plug of a second connector, and Googlebook's handling of it: untested. No audio over it | 0–1, verify |
| GPU | Mali-G72 MP3 (Bifrost) | Panfrost built in (`mediatek,mt8183b-mali`) | **In the boot 5 image (Dec 6):** the kukui port's Mesa 25.3 Panfrost GLES driver in `/vendor/lib64/egl`, chosen per boot by `gbos-gpu` through `persist.graphics.egl`, with an automatic fallback to ANGLE on SwiftShader (`gpu.txt`, `gpu-failed`, `gbos.cfg` on `GBOS-LOGS`; FINDINGS, "GPU: Mesa Panfrost"). Since boot 6 always Mesa (no fallback). **No Vulkan on the Duet since the boot 9 image:** SwiftShader Vulkan made Chrome's GPU process crash (boot 8); PanVK only does Vulkan 1.0 on Bifrost v6, forced. Overlay planes later (needs the 1×1 minimum framebuffer patch) |
| CPU power, thermal | Big.LITTLE A73/A53, MT8183 thermal zones | cpufreq and thermal built in (+`GENERIC_ADC_THERMAL` for the board thermistors). **Missing:** `MTK_SVS` (voltage scaling), which fails to start unless CCI devfreq and Panfrost follow OPP changes: the kukui port's `mtk-cci-devfreq-opp-disable.patch` and `panfrost-devfreq-opp-notifier.patch` | Thermal and power HALs. mica's Pixel ones have hundreds of unguarded v8.1+ instructions. Use Cuttlefish's or AOSP's, with Duet settings (the kukui port uses Lineage's libperfmgr HAL with a `powerhint.json`) | 2, medium |
| Suspend | PSCI system suspend | `SUSPEND=y` | Off on purpose on the live USB (wakelock in `gbos.rc`): the kukui port confirmed deep suspend cuts USB power, and the stick with it. Enable once on eMMC; check the wake sources: power key, EC, keyboard. Their other issues: Panfrost refusing suspend (-EBUSY), ath10k WoWLAN timing out | 2, medium |
| eMMC | MSDC0 | Built in | Installer from the live USB writes the same layout to `mmcblk0`; dev mode stays on. The kukui port has one (an app plus `kukui-installd.sh`) to learn from | 2, medium |
| Hardware video | VCODEC (H.264/VP8/VP9 decode, stateless; H.264 encode), MDP3, all through the SCP coprocessor | **Missing:** `MTK_SCP`, `RPMSG_MTK_SCP`, `CROS_EC_RPMSG`, `VIDEO_MEDIATEK_VCODEC`, `VIDEO_MEDIATEK_MDP3`, plus `mediatek/mt8183/scp.img` from linux-firmware. The kukui port also needed `mtk-vcodec-enc-data-offset.patch` and `mtk-mdp3-mt8183-scp-abi.patch` | A V4L2 Codec2 HAL. The kukui port runs `v4l2_codec2` with H.264 decode and encode (VP8/VP9 turned off) and patches for it: the binaries are a graft candidate. Software codecs meanwhile | 3, large |
| Cameras: 2 MP front, 8 MP rear | MIPI CSI sensors (OV02A10, OV8856), MT8183 ISP | **Nothing upstream.** The DTS has no sensor or ISP nodes. Tinnci/mt8183-isp50-port has the ISP 5.0 + SENINF drivers for 6.18+, and the kukui port uses them, with sensor DT nodes, on krane | libcamera with its software ISP and libcamera's Android HAL: **working on the kukui port** (both cameras). For us: backport their drivers to 6.12, then graft their libcamera build | 3, large |
| USB webcams | UVC | `USB_VIDEO_CLASS=y` (from GKI) | mica's `camera.provider-usb-service.android-desktop` has no unguarded instructions in its own binary (check its Rust libraries), or Cuttlefish's V4L2 provider | 3, small |
| USB-C | MTU3/xHCI, EC PD, `cros-ec-typec` | Built in, host role | Host works: hub, stick, Ethernet. **adb over a cable:** the DTS sets `&ssusb { dr_mode = "host"; }`, so probably not possible. Try `otg` after the eMMC install | 2, investigate |
| Security chip | cr50 (`google,cr50`) | Not enabled (`TCG_TIS_I2C_CR50`) | Keys stay in software (keymint nonsecure), so no hardware attestation: Play Integrity's strong checks fail. cr50 runs ChromeOS-only firmware, so nothing to do | – |

## What was checked (Dec 5 2026)

### mica's desktop HALs: `unguarded.sh` counts
These are LSE or RCpc instructions not behind an outline-atomics guard: any one of them can SIGILL on the Duet.
The count is for the HAL's own binary; its libraries need the same check.

| mica HAL | Unguarded | Notes |
| --- | --- | --- |
| `health-service.android-desktop` | 75 (`ldaprb`) | Not usable. Also needs `libpower.so`, ec-executor AIDL |
| `lights-service.android-desktop` | 4 (`ldadd`) | Not usable. It knows `/sys/class/backlight/backlight-lcd0` and `/sys/class/chromeos/cros_ec/lightbar` |
| `thermal-service.pixel` | 131 | Not usable |
| `power-service.pixel-libperfmgr` | 241 | Not usable |
| `boot-service.android-desktop` | 29 in `isa_scan` (unguarded not run) | Not needed so far |
| `camera.provider-usb-service.android-desktop` | 0 | About 30 Rust dylibs, unchecked |
| `power.stats-service.desktop`, `keyboard_proxy_service`, `touchpad-inhibitor`, `ec_battery_limits` | 0 | Candidates; libraries unchecked |

### The emulator's vendor HALs (`build/stage/vendor/bin/hw`), from their strings
- **Bluetooth** (`bluetooth-service.default`, Rust): has both `/dev/hvc5` and the mgmt-socket path ("hci interface %d added/found").
- **Health** (`health-service.example`): reads `/sys/class/power_supply`, with a `ro.boot.fake_battery` switch.
- **Audio** (`android.hardware.audio@7.1-impl.ranchu.so`): tinyalsa underneath ("talsa": `pcm_open`, mixer).
- **Lights** (`lights-service.example`): no sysfs paths, a stub. Brightness doesn't depend on it, because drm\_hwcomposer
  handles it ("Associated backlight %s with display %d").
- **Sensors:** `hals.conf` lists only `android.hardware.sensors@2.1-impl.ranchu.so`.
- **USB** (`usb-service.example`): reads `/sys/class/typec`.

### Device tree (upstream 6.12.97: `mt8183-kukui.dtsi`, `-krane.dtsi`, `-krane-sku*.dts`)
- **Panels:** sku176 uses `boe,tv101wum-nl6`, sku0 `auo,kd101n80-45na`. Both are in `panel-boe-tv101wum-nl6.c`'s match table.
- **USB:** `&ssusb { dr_mode = "host"; }`.
- **External display:** `IT6505_HPD_L` and `DPI_D*` appear only as GPIO line names, with no bridge node. Fixed by
  patch 0001 (see FINDINGS).
- **Cameras:** no sensor, seninf or ISP nodes.
- **SCP:** `&scp { firmware-name = "mediatek/mt8183/scp.img"; }`, `mediatek,mt8183-vcodec-dec`, and the
  `mt8183-mdp3-*` nodes are present.
- **EC sensors:** not in the DT. `cros_ec_sensorhub` enumerates them at runtime.

### Kernel config compared with the emulator's kernel (6.12.69)
Every `=y`/`=m` option in the emulator kernel's ikconfig that ours lacks was checked. Nothing on that list matters
for this userspace. They're all toolchain or debug extras (kCFI, AutoFDO, DWARF5/BTF, sched\_ext, MODVERSIONS,
TRIM\_UNUSED\_KSYMS, MODULE\_SIG\_PROTECT, dynamic SCS), KVM, or symbols that no longer exist in 6.12.97
(`PARTITION_PERCPU`, `HAVE_FUNCTION_GRAPH_RETVAL`). Ashmem was the one real gap, already fixed.

One tuning difference: `BLK_WBT_MQ` (writeback throttling on by default) is off in `gki_defconfig` on purpose but
on in the emulator's kernel. It only sets the default, and it can be turned on per disk through
`/sys/block/*/queue/wbt_lat_usec`. Worth trying if writes to a slow USB stick stall reads.

The emulator's ikconfig dump didn't survive the host reboot. To compare again: `zcat dl/emu/arm64-v8a/kernel-ranchu`,
then `kernel/ack/scripts/extract-ikconfig` on the result.

## Order of work

1. **Phase 0, on hardware:** first boot (`docs/duet-usb.md`), then fix whatever breaks. Get adb over Ethernet:
   every later item needs it.
2. **Without hardware, any time:**
   - the missing kernel options (`MTK_SVS` with its two devfreq patches; the SCP/VCODEC/MDP3 set);
   - the Bluetooth modprobe (firmware done);
   - ~~the keyboard `.kl`~~ (done Dec 5);
   - the speaker/mic mixer route at boot (values above);
   - unpack the kukui port's release and check its HAL binaries' dependencies (Mesa, sensors, codec2, camera);
     only then decide between grafting and a build setup for vendor code.
3. **Phase 1:** Wi-Fi → battery → Bluetooth → keyboard → audio → sensors.
4. **Phase 2:** GPU → thermal/power/SVS → eMMC installer → suspend.
5. **Phase 3:** hardware video, then USB webcams, then the built-in cameras (a 6.12 backport of the ISP/SENINF
   drivers the kukui port uses).
